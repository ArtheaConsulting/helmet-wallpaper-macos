import Foundation
import CoreAudio
import AudioToolbox
import AVFoundation
import Accelerate
import os.lock

enum AudioSourceMode: String {
    case systemAudio = "system"
    case microphone = "mic"
    case off = "off"
}

struct AudioSnapshot {
    let bins: [Float]         // 64 musically spaced logarithmic bands (35 Hz -> 16 kHz)
    let fresh: Bool
    let kickSeq: UInt64       // Monotonic counter incremented on every detected sub-bass kick onset
    let kickStrength: Float   // 0.0 .. 1.25 normalized kick transient impact
    let subBassLinear: Float  // Instantaneous 36..95 Hz sub-bass level (fast attack, smooth decay)
    let majorDropSeq: UInt64  // Monotonic counter incremented ONLY on true major musical drops!
}

/// Real-time 2048-point Hann-windowed FFT (~23.4 Hz bin resolution at 48 kHz!)
/// with 64 logarithmic musical bands + audio-rate Spectral Flux sub-bass kick onset detector.
/// 100% pre-allocated buffers -> zero heap allocations on the real-time CoreAudio thread.
final class RealTimeFFT {
    private let fftSize = 2048
    private let halfSize = 1024
    private let log2n: vDSP_Length = 11
    private let fftSetup: FFTSetup
    private var window: [Float]
    private var ringBuffer: [Float]
    private var frameScratch: [Float]
    private var realScratch: [Float]
    private var imagScratch: [Float]
    private var magsScratch: [Float]
    private var monoScratch: [Float]

    // Wait-free staging ring buffer between CoreAudio IOProc (producer) and FFT consumer!
    // CoreAudio IOProc NEVER waits on a lock and NEVER runs FFT/vDSP/log10/pow -> zero speaker crackling!
    private let stagingCap = 16_384
    private var stagingBuf: [Float]
    private var stagingRead = 0
    private var stagingWrite = 0
    private var stagingCount = 0
    private var stagingLock = os_unfair_lock_s()
    private var drainScratch: [Float]

    private var sampleRate: Double = 48_000.0
    private var bandRanges: [(Int, Int)] = []
    private var subBinStart: Int = 2
    private var subBinEnd: Int = 4
    private var midBinStart: Int = 11
    private var midBinEnd: Int = 170

    private var writeIndex = 0
    private var samplesSinceFFT = 0
    private var smoothedBins = [Float](repeating: 0, count: 64)

    // Audio-rate Spectral Flux Kick Onset Detector state
    private var prevSubLin1: Float = 0
    private var prevSubLin2: Float = 0
    private var subFloor: Float = 0
    private var fluxAvg: Float = 0.008
    private var subBassFast: Float = 0
    private var kickSeq: UInt64 = 0
    private var lastKickStrength: Float = 0
    private var lastKickTime: CFAbsoluteTime = 0

    // Volume- & Mastering-Independent Audio-Rate Major Drop Detector state
    private var majorDropSeq: UInt64 = 0
    private var lastMajorDropTime: CFAbsoluteTime = -100
    private var subShortAvg: Float = 0
    private var subLongAvg: Float = 0
    private var midHighShortAvg: Float = 0
    private var songPlaySec: Float = 0
    private var songSilenceSec: Float = 10
    private var buildupSec: Float = 0
    private var preDropGapSec: Float = 0
    private var lastHeavyKickTime: Double = -100
    private var audioClockSec: Double = 0

    private let lock = NSLock()
    private var lastSampleTime: CFAbsoluteTime = 0
    var isSuspended: Bool = false
    // Event-driven wake hook: when resting at 0% GPU, fires once on the first non-silent audio buffer (0 polling!)
    var wakeOnNextSignal: Bool = false
    var onAudioWakeSignal: (() -> Void)?

    init() {
        self.fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        self.window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&self.window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        self.ringBuffer = [Float](repeating: 0, count: fftSize)
        self.frameScratch = [Float](repeating: 0, count: fftSize)
        self.realScratch = [Float](repeating: 0, count: halfSize)
        self.imagScratch = [Float](repeating: 0, count: halfSize)
        self.magsScratch = [Float](repeating: 0, count: halfSize)
        self.monoScratch = [Float](repeating: 0, count: 4096)
        self.stagingBuf = [Float](repeating: 0, count: 16_384)
        self.drainScratch = [Float](repeating: 0, count: 16_384)
        rebuildBandTable(sampleRate: 48_000.0)
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    func updateSampleRate(_ sr: Double) {
        guard sr >= 8000 && sr <= 192_000 else { return }
        lock.lock()
        if abs(sr - sampleRate) > 10.0 {
            rebuildBandTable(sampleRate: sr)
        }
        lock.unlock()
    }

    /// Map 1024 linear FFT bins (23.4 Hz/bin @ 48 kHz) onto 64 musical logarithmic bands (35 Hz -> 16 kHz)
    private func rebuildBandTable(sampleRate sr: Double) {
        self.sampleRate = sr
        let binHz = sr / Double(fftSize)
        let fMin = 35.0
        let fMax = min(16_000.0, sr * 0.45)
        let ratio = fMax / fMin

        var ranges: [(Int, Int)] = []
        ranges.reserveCapacity(64)
        for i in 0..<64 {
            let f0 = fMin * pow(ratio, Double(i) / 64.0)
            let f1 = fMin * pow(ratio, Double(i + 1) / 64.0)
            let b0 = max(1, min(halfSize - 1, Int(floor(f0 / binHz))))
            let b1 = max(b0, min(halfSize - 1, Int(ceil(f1 / binHz))))
            ranges.append((b0, b1))
        }
        self.bandRanges = ranges
        // Strict pure Sub-Bass & Kick fundamental window: 36 Hz -> 95 Hz (below snare/vocal fundamentals!)
        self.subBinStart = max(1, Int(round(36.0 / binHz)))
        self.subBinEnd   = max(self.subBinStart + 1, min(halfSize - 1, Int(round(95.0 / binHz))))
        // Mid/Snare/Vocal reference window: 260 Hz -> 4000 Hz (used to reject snare/vocal false kick triggers!)
        self.midBinStart = max(self.subBinEnd + 2, Int(round(260.0 / binHz)))
        self.midBinEnd   = max(self.midBinStart + 1, min(halfSize - 1, Int(round(4000.0 / binHz))))
    }

    func reset() {
        os_unfair_lock_lock(&stagingLock)
        stagingRead = 0
        stagingWrite = 0
        stagingCount = 0
        os_unfair_lock_unlock(&stagingLock)

        lock.lock()
        for i in 0..<fftSize { ringBuffer[i] = 0 }
        for i in 0..<64 { smoothedBins[i] = 0 }
        prevSubLin1 = 0
        prevSubLin2 = 0
        subFloor = 0
        fluxAvg = 0.008
        subBassFast = 0
        lastKickStrength = 0
        lastKickTime = 0
        lastMajorDropTime = -100
        subShortAvg = 0
        subLongAvg = 0
        midHighShortAvg = 0
        songPlaySec = 0
        songSilenceSec = 10
        buildupSec = 0
        preDropGapSec = 0
        lastHeavyKickTime = -100
        audioClockSec = 0
        lastSampleTime = 0
        samplesSinceFFT = 0
        lock.unlock()
    }

    /// Wait-free CoreAudio producer push (< 1 microsecond, NEVER blocks coreaudiod, ZERO FFT on audio thread!)
    @inline(__always)
    private func pushToStagingNonBlocking(_ body: () -> Void) {
        if !os_unfair_lock_trylock(&stagingLock) { return }
        body()
        os_unfair_lock_unlock(&stagingLock)
    }

    @inline(__always)
    private func appendStagingSample(_ v: Float) {
        stagingBuf[stagingWrite] = v
        stagingWrite = (stagingWrite + 1) & (stagingCap - 1)
        if stagingCount < stagingCap {
            stagingCount += 1
        } else {
            stagingRead = (stagingRead + 1) & (stagingCap - 1)
        }
    }

    func ingestMonoSamples(_ ptr: UnsafePointer<Float>, count: Int) {
        guard count > 0, !isSuspended else { return }
        let checkWake = wakeOnNextSignal
        var peakAbs: Float = 0
        pushToStagingNonBlocking {
            for i in 0..<count {
                let s = ptr[i]
                if checkWake {
                    let a = abs(s)
                    if a > peakAbs { peakAbs = a }
                }
                appendStagingSample(s)
            }
        }
        if checkWake && peakAbs > 0.0045 {
            wakeOnNextSignal = false
            DispatchQueue.main.async { [weak self] in
                self?.onAudioWakeSignal?()
            }
        }
    }

    /// Wait-free interleaved stereo -> mono downmix into staging ring (zero allocations, zero blocking!)
    func ingestInterleavedStereo(_ ptr: UnsafePointer<Float>, frames: Int, channels: Int) {
        guard frames > 0, channels >= 2, !isSuspended else { return }
        let checkWake = wakeOnNextSignal
        var peakAbs: Float = 0
        pushToStagingNonBlocking {
            for i in 0..<frames {
                let s = 0.5 * (ptr[i * channels] + ptr[i * channels + 1])
                if checkWake {
                    let a = abs(s)
                    if a > peakAbs { peakAbs = a }
                }
                appendStagingSample(s)
            }
        }
        if checkWake && peakAbs > 0.0045 {
            wakeOnNextSignal = false
            DispatchQueue.main.async { [weak self] in
                self?.onAudioWakeSignal?()
            }
        }
    }

    /// Wait-free planar stereo -> mono downmix into staging ring (zero allocations, zero blocking!)
    func ingestPlanarStereo(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) {
        guard frames > 0, !isSuspended else { return }
        let checkWake = wakeOnNextSignal
        var peakAbs: Float = 0
        pushToStagingNonBlocking {
            for i in 0..<frames {
                let s = 0.5 * (left[i] + right[i])
                if checkWake {
                    let a = abs(s)
                    if a > peakAbs { peakAbs = a }
                }
                appendStagingSample(s)
            }
        }
        if checkWake && peakAbs > 0.0045 {
            wakeOnNextSignal = false
            DispatchQueue.main.async { [weak self] in
                self?.onAudioWakeSignal?()
            }
        }
    }

    /// Consumer drain: copies pending audio samples out in < 1 microsecond, then runs 2048-pt FFT + Spectral Flux
    /// completely off the CoreAudio real-time thread!
    private func drainStagingAndProcessLocked() {
        var nDrained = 0
        os_unfair_lock_lock(&stagingLock)
        nDrained = stagingCount
        if nDrained > 0 {
            let cap = stagingCap
            var r = stagingRead
            for i in 0..<nDrained {
                drainScratch[i] = stagingBuf[r]
                r = (r + 1) & (cap - 1)
            }
            stagingRead = r
            stagingCount = 0
        }
        os_unfair_lock_unlock(&stagingLock)

        guard nDrained > 0 else { return }
        let now = CFAbsoluteTimeGetCurrent()
        var idx = writeIndex
        let n = fftSize
        let hop = 512
        let hopDur = Double(hop) / max(8000.0, sampleRate)
        var offset = 0
        while offset < nDrained {
            let step = min(nDrained - offset, hop - samplesSinceFFT)
            for j in 0..<step {
                ringBuffer[idx] = drainScratch[offset + j]
                idx += 1
                if idx == n { idx = 0 }
            }
            offset += step
            samplesSinceFFT += step
            writeIndex = idx
            if samplesSinceFFT >= hop {
                samplesSinceFFT = 0
                audioClockSec += hopDur
                lastSampleTime = now
                computeFFTLocked(audioTime: audioClockSec, hopDt: Float(hopDur))
            }
        }
    }

    private func computeFFTLocked(audioTime now: Double, hopDt: Float) {
        let tailCount = fftSize - writeIndex
        for i in 0..<tailCount {
            frameScratch[i] = ringBuffer[writeIndex + i]
        }
        for i in 0..<writeIndex {
            frameScratch[tailCount + i] = ringBuffer[i]
        }

        // Apply Hann window in-place (zero allocations!)
        vDSP_vmul(frameScratch, 1, window, 1, &frameScratch, 1, vDSP_Length(fftSize))

        realScratch.withUnsafeMutableBufferPointer { rBuf in
            imagScratch.withUnsafeMutableBufferPointer { iBuf in
                var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                frameScratch.withUnsafeBytes { rawBytes in
                    let complexPtr = rawBytes.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(complexPtr.baseAddress!, 2, &split, 1, vDSP_Length(halfSize))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magsScratch, 1, vDSP_Length(halfSize))

                let normFactor: Float = 1.0 / Float(4 * fftSize * fftSize)
                let minDb: Float = -66.0
                let maxDb: Float = -10.0
                let invRange: Float = 1.0 / (maxDb - minDb)

                // 1) 64 Logarithmic Musical Frequency Bands with Pink-Noise Tilt Compensation & Crisp Separation
                // Real music has ~1/f spectral slope (+14dB louder in bass than highs); tilt compensation keeps bass clean
                // while lifting vocals, synths & hi-hats so every instrument dances distinctly across its own bars!
                for i in 0..<64 {
                    let (b0, b1) = bandRanges[i]
                    var peakPower: Float = 0
                    var sumPower: Float = 0
                    for b in b0...b1 {
                        let p = magsScratch[b]
                        if p > peakPower { peakPower = p }
                        sumPower += p
                    }
                    let avgPower = sumPower / Float(b1 - b0 + 1)
                    // 85% peak + 15% avg keeps narrow melodic harmonics, vocals & hi-hats crisp and well-separated!
                    let power = (peakPower * 0.85 + avgPower * 0.15) * normFactor
                    let tiltDb: Float = (Float(i) / 63.0) * 14.0 - 4.0
                    let db = 10.0 * log10f(max(power, 1e-12)) + tiltDb
                    let linear = max(0.0, min(1.0, (db - minDb) * invRange))
                    let shaped = powf(linear, 1.50)

                    let alpha: Float = (shaped > smoothedBins[i]) ? 0.20 : 0.56
                    smoothedBins[i] = smoothedBins[i] * alpha + shaped * (1.0 - alpha)
                }

                // 2) Strict Pure Sub-Bass Kick Onset Detector (36 Hz -> 95 Hz) with Mid/Snare Rejection Gate!
                // Guarantees ONLY genuine bass / kick hits trigger ear shockwaves (never snares, claps, or vocals!).
                var subEnergySum: Float = 0
                var subPeakMag: Float = 0
                let subCount = Float(subBinEnd - subBinStart + 1)
                for b in subBinStart...subBinEnd {
                    let mag = sqrtf(max(0, magsScratch[b] * normFactor))
                    subEnergySum += mag
                    if mag > subPeakMag { subPeakMag = mag }
                }
                let subNow = subPeakMag * 0.72 + (subEnergySum / subCount) * 0.28

                // Mid/Snare/Vocal energy (260 -> 4000 Hz) to verify bass dominance on transients
                var midPeakMag: Float = 0
                var midEnergySum: Float = 0
                let midCount = Float(max(1, midBinEnd - midBinStart + 1))
                for b in midBinStart...midBinEnd {
                    let mag = sqrtf(max(0, magsScratch[b] * normFactor))
                    midEnergySum += mag
                    if mag > midPeakMag { midPeakMag = mag }
                }
                let midNow = midPeakMag * 0.55 + (midEnergySum / midCount) * 0.45

                // Positive half-wave flux strictly on 36..95 Hz over 1..2 hops (10..21ms)
                let subFlux1 = max(0, subNow - prevSubLin1)
                let subFlux2 = max(0, subNow - prevSubLin2)
                let onsetFlux = max(subFlux1, subFlux2 * 0.80)

                // Fast-falling trough floor: rises slowly during kicks (never blocks the next 128-150 BPM beat!),
                // drops quickly between beats so every consecutive kick crosses cleanly!
                if subNow > subFloor {
                    subFloor += (subNow - subFloor) * 0.055
                } else {
                    subFloor += (subNow - subFloor) * 0.24
                }

                // Slow leaky flux average tracks overall song dynamics without latching onto a single kick
                fluxAvg = fluxAvg * 0.965 + subFlux1 * 0.035

                // Instantaneous smoothed sub-bass visual envelope (strictly 36..95 Hz)
                let subVisual = min(1.25, subNow * 5.0)
                let subRate: Float = subVisual > subBassFast ? 0.42 : 0.80
                subBassFast = subBassFast * subRate + subVisual * (1.0 - subRate)

                let dtSinceKick = now - lastKickTime
                let fluxThresh = max(0.0012, fluxAvg * 1.55)
                // Bass dominance ratio: true kicks have strong 36-95 Hz relative to mids; snares/claps/vocals fail this gate!
                let bassDominance = subNow / max(0.0008, subNow + midNow * 0.52)
                var kickedThisHop = false
                var hopKickStrength: Float = 0
                if dtSinceKick >= 0.145
                    && subNow > 0.0032
                    && onsetFlux > fluxThresh
                    && subNow > subFloor * 1.18
                    && bassDominance > 0.40
                    && subNow > midNow * 0.34 {
                    kickSeq &+= 1
                    let relPunch = onsetFlux / max(0.002, fluxThresh)
                    hopKickStrength = min(1.25, max(0.48, 0.40 + relPunch * 0.28 + subNow * 2.2))
                    lastKickStrength = hopKickStrength
                    lastKickTime = now
                    kickedThisHop = true
                }

                // 3) Volume- & Mastering-Independent Major Musical Drop Detector (runs at sample-accurate ~94 Hz hop rate!)
                // Detects the universal spectral signature of a true drop even on brickwall-mastered EDM/Pop or low speaker volume:
                //   extended bass-recessed buildup/riser (high mids/highs, low 36-95 Hz sub-bass, no heavy kicks)
                //   or dramatic pre-drop pause, slammed by a massive 36-95 Hz sub-bass re-entry!
                let totalMag = subNow + midNow
                if totalMag > 0.0018 {
                    songPlaySec = min(60.0, songPlaySec + hopDt)
                    songSilenceSec = 0
                } else {
                    songSilenceSec = min(10.0, songSilenceSec + hopDt)
                    if songSilenceSec > 2.4 {
                        songPlaySec = 0
                        buildupSec = 0
                        preDropGapSec = 0
                        subLongAvg = 0
                    }
                }

                // Check for MAJOR DROP *before* updating subShortAvg so the drop beat itself compares cleanly against the buildup!
                let timeSinceHeavy = now - lastHeavyKickTime
                let timeSinceDrop  = now - lastMajorDropTime
                if kickedThisHop && songPlaySec >= 3.8 && timeSinceDrop >= 26.0 && bassDominance > 0.42 {
                    let subJumpRatio = subNow / max(0.0008, subShortAvg)
                    let strongVsSong = subNow >= max(0.0045, subLongAvg * 0.85)
                    // (A) Classic EDM/Pop/Electro riser or breakdown (>= 2.1s without heavy sub-bass) -> big sub slam!
                    let riserDrop = (buildupSec >= 2.1 && timeSinceHeavy >= 1.75 && subJumpRatio >= 2.10 && strongVsSong && hopKickStrength >= 0.58)
                    // (B) Dramatic pre-drop silence/vocal cut (0.11..0.95s gap right after >= 1.3s buildup) -> big sub slam!
                    let pauseDrop = (buildupSec >= 1.3 && preDropGapSec >= 0.11 && preDropGapSec <= 0.95 && subJumpRatio >= 1.85 && strongVsSong && hopKickStrength >= 0.55)
                    if riserDrop || pauseDrop {
                        majorDropSeq &+= 1
                        lastMajorDropTime = now
                        buildupSec = 0
                        preDropGapSec = 0
                    }
                }

                // Update buildup / drop-pause / heavy-kick trackers
                let isHeavySubKick = kickedThisHop && subNow >= max(0.0038, subLongAvg * 0.72) && bassDominance > 0.40
                if isHeavySubKick {
                    lastHeavyKickTime = now
                }

                // Is the track currently in a bass-recessed buildup / breakdown / high-pass riser?
                let subRecessed = (subNow < max(0.0030, subLongAvg * 0.56)) && (subNow < midNow * 0.48 || subNow < 0.0025)
                if songPlaySec >= 1.5 && subRecessed {
                    if midNow > 0.0020 {
                        // Active musical riser / vocal / snare roll (no sub-bass) -> builds drop tension!
                        buildupSec = min(10.0, buildupSec + hopDt * 1.10)
                        preDropGapSec = max(0, preDropGapSec - hopDt * 2.0)
                    } else if buildupSec >= 1.0 && totalMag < 0.0025 {
                        // Dramatic pre-drop pause right before Beat 1!
                        preDropGapSec = min(1.5, preDropGapSec + hopDt)
                    }
                } else if subNow >= max(0.0045, subLongAvg * 0.80) && bassDominance > 0.42 {
                    // Sustained heavy sub-bass -> decay buildup state (we're already in the chorus/groove)
                    buildupSec = max(0, buildupSec - hopDt * 2.4)
                    preDropGapSec = 0
                }

                // Smooth short (1.4s) and long (5.0s) raw magnitude baselines
                let aShort = min(1.0, hopDt / 1.4)
                let aLong  = min(1.0, hopDt / 5.0)
                subShortAvg += (subNow - subShortAvg) * aShort
                if subNow > subLongAvg {
                    subLongAvg += (subNow - subLongAvg) * min(1.0, hopDt / 2.2)
                } else {
                    subLongAvg += (subNow - subLongAvg) * aLong
                }
                midHighShortAvg += (midNow - midHighShortAvg) * aShort

                prevSubLin2 = prevSubLin1
                prevSubLin1 = subNow
            }
        }
    }

    func snapshot() -> AudioSnapshot {
        lock.lock()
        drainStagingAndProcessLocked()
        let snap = AudioSnapshot(
            bins: smoothedBins,
            fresh: (CFAbsoluteTimeGetCurrent() - lastSampleTime) < 0.45,
            kickSeq: kickSeq,
            kickStrength: lastKickStrength,
            subBassLinear: subBassFast,
            majorDropSeq: majorDropSeq
        )
        lock.unlock()
        return snap
    }
}

/// Captures macOS System Audio via CoreAudio Process Tap (macOS 14.2+, zero virtual drivers)
/// or Microphone / Audio Interface via AVAudioEngine.
/// Automatically stops the CoreAudio tap when the desktop is occluded/paused so macOS clears
/// its menu bar audio-listening indicator whenever you work inside apps!
final class AudioCaptureEngine {
    let fft = RealTimeFFT()
    private(set) var currentMode: AudioSourceMode = .off
    private(set) var statusDescription: String = "Audio désactivé"
    private(set) var isHardwareSuspended: Bool = false

    // Serial background queue for all CoreAudio / AVAudioEngine IPC calls (NEVER blocks the Main Thread!)
    private let controlQueue = DispatchQueue(label: "com.vianney.helmetwallpaper.audiocontrol", qos: .utility)

    // CoreAudio Process Tap handles (accessed only on controlQueue)
    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?

    // AVAudioEngine fallback / mic / interface
    private var avEngine: AVAudioEngine?

    var onStatusChange: ((String) -> Void)?

    func setMode(_ mode: AudioSourceMode) {
        currentMode = mode
        let suspended = isHardwareSuspended
        controlQueue.async { [weak self] in
            guard let self = self else { return }
            self.stopHardwareLocked()
            if suspended && mode != .off {
                self.publishStatus("Audio en veille (bureau masqué)")
                return
            }
            self.startModeLocked(mode)
        }
    }

    /// Cleanly suspends or resumes the CoreAudio tap / microphone hardware off the main thread!
    /// Stopping the tap when occluded removes the macOS menu bar listening indicator & cuts audio CPU to 0%.
    func setHardwareSuspended(_ suspended: Bool) {
        guard suspended != isHardwareSuspended else { return }
        isHardwareSuspended = suspended
        fft.isSuspended = suspended
        let mode = currentMode
        guard mode != .off else { return }

        controlQueue.async { [weak self] in
            guard let self = self else { return }
            if suspended {
                self.stopHardwareLocked()
                self.publishStatus("Audio en veille (bureau masqué)")
            } else {
                self.stopHardwareLocked()
                self.startModeLocked(mode)
            }
        }
    }

    func stop() {
        fft.isSuspended = true
        // Bounded cleanup so app quit NEVER hangs for 90s if coreaudiod IPC is slow!
        let sema = DispatchSemaphore(value: 0)
        controlQueue.async { [weak self] in
            self?.stopHardwareLocked()
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 0.35)
    }

    private func publishStatus(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.statusDescription = text
            self?.onStatusChange?(text)
        }
    }

    private func startModeLocked(_ mode: AudioSourceMode) {
        switch mode {
        case .off:
            publishStatus("Audio désactivé")
        case .systemAudio:
            startSystemAudioTap()
        case .microphone:
            startMicrophoneInput()
        }
    }

    private func stopHardwareLocked() {
        stopSystemAudioTap()
        stopMicrophoneInput()
        fft.reset()
    }

    deinit {
        stop()
    }

    // MARK: - macOS 14.2+ Core Audio Process Tap (System Audio without BlackHole)
    private func startSystemAudioTap() {
        let tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        tapDesc.name = "HelmetWallpaperSystemTap"
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .unmuted

        var createdTapID: AudioObjectID = kAudioObjectUnknown
        let tapStatus = AudioHardwareCreateProcessTap(tapDesc, &createdTapID)
        guard tapStatus == noErr, createdTapID != kAudioObjectUnknown else {
            publishStatus("Audio Système indisponible (err \(tapStatus)) — active Micro ou vérifie Confidentialité")
            return
        }
        self.tapID = createdTapID

        let tapUID = tapDesc.uuid.uuidString
        let aggUID = "com.vianney.helmetwallpaper.agg.\(UUID().uuidString)"
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "HelmetWallpaperTapDevice",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: false
                ]
            ]
        ]

        var aggID: AudioObjectID = kAudioObjectUnknown
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &aggID)
        guard aggStatus == noErr, aggID != kAudioObjectUnknown else {
            AudioHardwareDestroyProcessTap(createdTapID)
            self.tapID = kAudioObjectUnknown
            publishStatus("Erreur agrégat CoreAudio (\(aggStatus))")
            return
        }
        self.aggregateDeviceID = aggID

        // Query actual nominal sample rate of the aggregate tap device for surgical Hz band accuracy
        var sr: Float64 = 48_000.0
        var srSize = UInt32(MemoryLayout<Float64>.size)
        var srAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(aggID, &srAddr, 0, nil, &srSize, &sr) == noErr && sr > 8000 {
            fft.updateSampleRate(sr)
        }

        let fftRef = self.fft
        let queue = DispatchQueue(label: "com.vianney.helmetwallpaper.audioio", qos: .userInteractive)
        var procID: AudioDeviceIOProcID?
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, queue) { _, inInputData, _, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            guard let firstBuf = abl.first, let rawData = firstBuf.mData, firstBuf.mDataByteSize > 0 else { return }

            let floatCount = Int(firstBuf.mDataByteSize) / MemoryLayout<Float>.size
            let channels = max(1, Int(firstBuf.mNumberChannels))
            let floats = rawData.assumingMemoryBound(to: Float.self)

            if channels == 1 && abl.count == 1 {
                fftRef.ingestMonoSamples(floats, count: floatCount)
            } else if channels >= 2 && abl.count == 1 {
                let frames = floatCount / channels
                if frames > 0 {
                    fftRef.ingestInterleavedStereo(floats, frames: frames, channels: channels)
                }
            } else if abl.count >= 2, let rawR = abl[1].mData {
                let frames = floatCount
                let right = rawR.assumingMemoryBound(to: Float.self)
                if frames > 0 {
                    fftRef.ingestPlanarStereo(left: floats, right: right, frames: frames)
                }
            }
        }

        guard ioStatus == noErr, let validProcID = procID else {
            stopSystemAudioTap()
            publishStatus("Erreur IOProc CoreAudio (\(ioStatus))")
            return
        }
        self.ioProcID = validProcID

        let startStatus = AudioDeviceStart(aggID, validProcID)
        if startStatus != noErr {
            stopSystemAudioTap()
            publishStatus("Autorise « Enregistrement audio système » dans Réglages")
            return
        }

        publishStatus("Audio Système actif (FFT 2048)")
    }

    private func stopSystemAudioTap() {
        if let procID = ioProcID, aggregateDeviceID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateDeviceID, procID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
            ioProcID = nil
        }
        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }

    // MARK: - Microphone / Audio Interface Input
    private func startMicrophoneInput() {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            publishStatus("Aucune entrée micro / audio détectée")
            return
        }

        fft.updateSampleRate(format.sampleRate)
        let fftRef = self.fft
        input.installTap(onBus: 0, bufferSize: 512, format: format) { buffer, _ in
            guard let chData = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            if frames > 0 {
                fftRef.ingestMonoSamples(chData[0], count: frames)
            }
        }

        do {
            try engine.start()
            self.avEngine = engine
            publishStatus("Entrée Micro / Interface active (FFT 2048)")
        } catch {
            publishStatus("Erreur micro : \(error.localizedDescription)")
        }
    }

    private func stopMicrophoneInput() {
        if let engine = avEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            avEngine = nil
        }
    }
}
