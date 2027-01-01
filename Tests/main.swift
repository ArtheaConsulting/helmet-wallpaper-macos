import Foundation

// Offline probes, fed through the same staging ring, Hann window and FFT as live audio.
// All tones and transient envelopes are synthetic. No microphone or system tap.
struct Probe {
    let name: String
    let seconds: Double
    let expected: [Double]
    var major: Bool = true
    let sample: (Double) -> Double
}

func tone(_ t: Double, _ hz: Double) -> Double { sin(2 * .pi * hz * t) }
func mids(_ t: Double) -> Double { 0.13 * tone(t, 730) + 0.09 * tone(t, 1350) + 0.06 * tone(t, 2230) }
func groove(_ t: Double) -> Double {
    let phase = t.truncatingRemainder(dividingBy: 0.5)
    return mids(t) + 0.56 * exp(-phase * 11) * tone(t, 61)
}
func intro(_ t: Double) -> Double { t < 4 ? groove(t) : mids(t) }

let probes: [Probe] = [
    Probe(name: "steady kicks", seconds: 14, expected: []) { groove($0) },
    Probe(name: "soft bass after breakdown", seconds: 10, expected: []) { t in
        intro(t) + (t >= 8 ? 0.08 * tone(t, 60) : 0)
    },
    Probe(name: "short isolated impact", seconds: 10, expected: []) { t in
        intro(t) + ((8..<8.03).contains(t) ? 0.52 * tone(t, 65) : 0)
    },
    Probe(name: "pause and restart", seconds: 12, expected: []) { t in
        t < 7 ? intro(t) : (t < 10 ? 0 : groove(t))
    },
    Probe(name: "volume step", seconds: 10, expected: []) { t in
        groove(t) * (t < 8 ? 0.08 : 1)
    },
    Probe(name: "clap", seconds: 10, expected: []) { t in
        intro(t) + ((8..<8.15).contains(t) ? 0.5 * tone(t, 340) : 0)
    },
    Probe(name: "short break, expression only", seconds: 10, expected: [8], major: false) { t in
        (6.6..<8).contains(t) ? mids(t) : groove(t)
    },
    Probe(name: "very slow fade in", seconds: 12, expected: []) { t in
        intro(t) + 0.48 * min(1, max(0, (t - 8) / 3)) * tone(t, 53)
    },
    Probe(name: "full mix, constant level", seconds: 10, expected: [8]) { t in
        t < 8 ? mids(t) * 2.4 : (0.36 * tone(t, 58) + mids(t))
    },
    Probe(name: "click before drop", seconds: 10, expected: [8]) { t in
        if t >= 8 { return groove(t) }
        return intro(t) + ((7.7..<7.72).contains(t) ? 0.48 * tone(t, 60) : 0)
    },
    // 118 Hz alone used to count as a drop. Only the deeper return should qualify.
    Probe(name: "upper kick alone", seconds: 10, expected: []) { t in
        intro(t) + (t >= 8 ? 0.5 * tone(t, 118) : 0)
    },
    Probe(name: "upper kick with a deep fundamental", seconds: 10, expected: [8]) { t in
        intro(t) + (t >= 8 ? 0.22 * tone(t, 118) + 0.55 * tone(t, 52) : 0)
    },
    Probe(name: "brief bass fill under the mix", seconds: 10, expected: []) { t in
        intro(t) + ((8..<8.13).contains(t) ? 0.15 * tone(t, 65) : 0)
    },
    Probe(name: "deep return during continuous bass", seconds: 11, expected: [8]) { t in
        let frequency: Double = (6.2..<8).contains(t) ? 85 : 48
        return mids(t) + 0.39 * tone(t, frequency)
    },
    Probe(name: "steady deep bass with accents", seconds: 14, expected: []) { t in
        let pulse = t.truncatingRemainder(dividingBy: 0.4)
        return mids(t) + (0.25 + 0.28 * exp(-pulse * 22)) * tone(t, 48)
    },
    Probe(name: "two returns", seconds: 20, expected: [8, 17]) { t in
        t < 8 ? intro(t) : ((13..<17).contains(t) ? mids(t) : groove(t))
    },
    Probe(name: "filtered build", seconds: 11, expected: [8]) { t in
        t < 4 ? groove(t) : (t < 8 ? mids(t) + 0.044 * tone(t, 68) : groove(t))
    },
    Probe(name: "pause before return", seconds: 11, expected: [8]) { t in
        t < 5.85 ? groove(t) : (t < 7.72 ? mids(t) : (t < 8 ? 0 : groove(t)))
    },
    Probe(name: "slow bass attack", seconds: 10, expected: [8]) { t in
        intro(t) + 0.50 * min(1, max(0, (t - 8) / 0.105)) * tone(t, 54)
    },
    Probe(name: "first bass entry", seconds: 9, expected: [6]) { t in
        t < 6 ? mids(t) : groove(t)
    }
]

func stream(_ samples: [Float], rate: Int, block: Int = 512) -> [(Double, Bool)] {
    let fft = RealTimeFFT()
    fft.updateSampleRate(Double(rate))
    var events = [(Double, Bool)]()
    var last: UInt64 = 0
    samples.withUnsafeBufferPointer { buf in
        for offset in stride(from: 0, to: buf.count, by: block) {
            let count = min(block, buf.count - offset)
            fft.ingestMonoSamples(buf.baseAddress! + offset, count: count)
            let snap = fft.snapshot()
            if let drop = snap.drop, drop.id != last {
                events.append((Double(offset + count) / Double(rate), drop.kind != .expression))
                last = drop.id
            }
        }
    }
    return events
}

if CommandLine.arguments.contains("--bench") {
    let samples = (0..<480000).map { Float(groove(Double($0) / 48000)) }
    var runs = [Double]()
    for _ in 0..<11 {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<10 { _ = stream(samples, rate: 48000, block: 1536) }
        runs.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 100_000)
    }
    print("Median µs per second of audio:", runs.sorted()[5])
    exit(0)
}

var failed = 0, total = 0
for rate in [44100, 48000, 96000] {
    for probe in probes {
        let base = (0..<Int(probe.seconds * Double(rate))).map { Float(probe.sample(Double($0) / Double(rate))) }
        for gain: Float in [1, 0.05] {
            let events = stream(base.map { $0 * gain }, rate: rate)
            let ok = events.count == probe.expected.count && zip(events, probe.expected).allSatisfy {
                (0...0.20).contains($0.0 - $1) && $0.1 == probe.major
            }
            if !ok || (rate == 48000 && gain == 1) {
                print(ok ? "PASS" : "FAIL", rate, gain, probe.name, events.map { String(format: "%.3f", $0.0) + ($0.1 ? " major" : " expression") })
            }
            if !ok { failed += 1 }
            total += 1
        }
    }
}
print("\(total - failed)/\(total) cases passed")
let earFailures = checkEars()
checkReactions()
exit(failed == 0 && earFailures == 0 ? 0 : 1)
