import Foundation

// Repeated bursts at different frequencies, with silence around every attack.
func checkEars() -> Int {
    var failures = 0
    for rate in [44100, 48000, 96000] {
        let bursts: [(String, Bool, (Double) -> Double)] = [
            ("treble", false, { sin($0 * 2 * .pi * 7500) }),
            ("snare", false, { sin($0 * 2 * .pi * 320) }),
            ("low mid", false, { sin($0 * 2 * .pi * 175) }),
            ("click", false, { $0 < 0.00015 ? 1 : 0 }),
            ("bright + weak low", false, { sin($0 * 2 * .pi * 6600) + 0.06 * sin($0 * 2 * .pi * 64) }),
            ("bass", true, { sin($0 * 2 * .pi * 56) }),
            ("bass + hats", true, { 0.8 * sin($0 * 2 * .pi * 65) + 0.36 * sin($0 * 2 * .pi * 8100) }),
            ("kick under mids", true, { 0.48 * sin($0 * 2 * .pi * 72) * exp(-$0 * 12) + 0.29 * sin($0 * 2 * .pi * 920) }),
            ("pitch sweep", true, { sin(2 * .pi * (55 * $0 + 1.8 * (1 - exp(-$0 * 75)))) * exp(-$0 * 9) }),
            ("kick with weak echo", true, { t in
                let beat = t < 0.16 ? t : t - 0.16
                return sin(beat * 2 * .pi * 56) * exp(-beat * 24) * (t < 0.16 ? 1 : 0.38)
            }),
            ("deep kick", true, { sin($0 * 2 * .pi * 42) * exp(-$0 * 9) })
        ]
        for (name, positive, signal) in bursts {
            let fft = RealTimeFFT()
            fft.updateSampleRate(Double(rate))
            let block = 512
            var buffer = [Float](repeating: 0, count: block)
            var peak: Float = 0
            var hits: UInt64 = 0
            let duration = name == "kick with weak echo" ? 0.24 : 0.12
            for start in stride(from: 0, to: rate * 4, by: block) {
                for j in 0..<block {
                    let t = Double((start + j) % (rate / 2)) / Double(rate) - 0.25
                    buffer[j] = (0..<duration).contains(t) ? Float(signal(t) * 0.75) : 0
                }
                fft.ingestMonoSamples(buffer, count: block)
                let snap = fft.snapshot()
                hits = snap.kickSeq
                peak = max(peak, snap.subBassLinear)
            }
            let ok = positive ? (hits == 8 && peak > 0.25) : (hits == 0 && peak < 0.01)
            print(ok ? "PASS" : "FAIL", rate, name, hits, peak)
            if !ok { failures += 1 }
        }
    }
    return failures
}
