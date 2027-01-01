import Foundation

private func checkBassNod() {
    for fps in [30, 60] {
        let dt = 1.0 / Double(fps)
        var nod = BassNod()
        nod.hear(halo: 0.85, kick: 1, beat: 0.46, enabled: false, alternating: false)
        precondition(!nod.active)
        nod.hear(halo: 0.85, kick: 0, beat: 0.46, enabled: true, alternating: false)
        precondition(!nod.active) // No delayed onset after a drop.
        nod.hear(halo: 0.05, kick: 0, beat: 0.46, enabled: true, alternating: false)
        nod.hear(halo: 0.60, kick: 0, beat: 0.46, enabled: true, alternating: false)
        precondition(nod.active)
        var peaks = 0, previous = 0.0
        for _ in 0..<fps {
            let pitch = nod.advance(dt: dt, amount: 0.44).pitch
            if pitch > 0 && previous == 0 { peaks += 1 }
            previous = pitch
            nod.hear(halo: 0.68, kick: 0, beat: 0.46, enabled: true, alternating: false)
        }
        precondition(peaks == 1 && !nod.active && previous == 0)
        nod.hear(halo: 0.68, kick: 1, beat: 0.46, enabled: true, alternating: false)
        var maxPitch = 0.0
        for i in 1...fps {
            let pitch = nod.advance(dt: dt, amount: 1.0).pitch
            if i == 2 { nod.hear(halo: 1, kick: 1, beat: 0.46, enabled: true, alternating: false) }
            precondition(pitch >= 0 && pitch <= 8.0 * .pi / 180 + 1e-10)
            maxPitch = max(maxPitch, pitch)
            if Double(i) * dt > 0.34 { precondition(pitch == 0 && !nod.active) }
        }
        precondition(maxPitch > 0.135)
        nod.hear(halo: 1, kick: 1, beat: 0.5, enabled: true, alternating: false)
        precondition(nod.advance(dt: dt, amount: 0).pitch == 0 && !nod.active)
        precondition(nod.advance(dt: dt, amount: 1).pitch == 0)
        for level in [0.01, 0.25, 0.5, 0.75, 1.0, 1.2] {
            var pulse = BassNod()
            pulse.hear(halo: 1, kick: 1, beat: 0.46, enabled: true, alternating: false)
            var peak = 0.0
            for _ in 0..<fps { peak = max(peak, pulse.advance(dt: dt, amount: level).pitch) }
            precondition(abs(peak - maxPitch * min(level, 1)) < 1e-10)
        }
    }
    precondition(BassNod.restoredAmount(nil, legacyEnabled: nil) == 0.5)
    precondition(BassNod.restoredAmount(nil, legacyEnabled: true) == 0.5)
    precondition(BassNod.restoredAmount(nil, legacyEnabled: false) == 0)
    precondition(BassNod.restoredAmount(0.73, legacyEnabled: false) == 0.73)
    precondition(BassNod.restoredAmount(0, legacyEnabled: true) == 0)
    print("PASS nod amplitude, full stop and legacy settings")
    print("PASS ear halo, sustained bass, overlapping attacks, motion off and drop suppression")
}

private func checkAlternatingNods() {
    for fps in [30, 60] {
        let dt = 1.0 / Double(fps)
        var nod = BassNod()
        func strike(_ alternating: Bool = true, enabled: Bool = true) {
            nod.hear(halo: 1, kick: 1, beat: 0.4, enabled: enabled, alternating: alternating)
        }
        // Isolate each gesture. Rejected attacks and rests must not consume steps.
        for i in 0..<33 {
            strike()
            var peak = 0.0, trough = 0.0, roll = 0.0
            for frame in 0..<fps {
                if frame == 1 { strike() }
                if frame == fps / 2 { strike(enabled: false) }
                let pose = nod.advance(dt: dt, amount: 1)
                peak = max(peak, pose.pitch)
                trough = min(trough, pose.pitch)
                if abs(pose.roll) > abs(roll) { roll = pose.roll }
                nod.hear(halo: 0.8, kick: 0, beat: 0.4, enabled: true, alternating: true)
            }
            precondition(!nod.active && trough < -0.02)
            if i % 16 < 8 {
                precondition(peak > 0.095 && abs(roll) < 0.043)
                precondition((roll > 0) == i.isMultiple(of: 2))
            } else {
                precondition(abs(roll) > 0.065 && (roll > 0) == (i / 2).isMultiple(of: 2))
                precondition(i.isMultiple(of: 2) ? peak > 0.12 : peak < 0.055)
            }
        }

        // At a fast cadence the previous swing keeps moving through the change.
        nod = BassNod()
        for i in 0..<17 {
            strike()
            for j in 0..<(fps / 3) {
                let pose = nod.advance(dt: dt, amount: 0.82)
                if i == 16 && j == 0 { precondition(pose.roll < -0.01) }
                precondition(abs(pose.pitch) <= 8 * .pi / 180 * 0.82)
                precondition(abs(pose.roll) <= 4.4 * .pi / 180 * 0.82)
            }
        }
        precondition(nod.advance(dt: dt, amount: 0) == (0, 0) && !nod.active)
        precondition(nod.advance(dt: dt, amount: 1) == (0, 0))
        strike(false)
        let simple = nod.advance(dt: dt, amount: 1)
        precondition(simple.pitch > 0 && simple.roll == 0)
    }
    print("PASS 8 rebounds / 8 sways, recovery, suppression and full stop at 30 and 60 fps")
}

func checkReactions() {
    checkAlternatingNods()
    checkBassNod()
    typealias Kind = DropEvent.Kind
    for model in DropReaction.Persona.allCases {
        for fps in [30, 60] {
            var state = DropReaction()
            func play(_ kind: Kind, beat: Double, withKicks: Bool) -> [String] {
                state.start(kind, model: model.rawValue, beat: beat, preview: false)
                var words = [String]()
                let frames = Int((state.duration * Double(fps)).rounded(.up)) + 1
                for frame in 0..<frames {
                    if let word = state.word, words.last != word { words.append(word) }
                    let pose = state.headOffset()
                    precondition(pose.pitch.isFinite && pose.roll.isFinite)
                    state.advance(dt: 1 / Double(fps), kick: withKicks && frame % 12 == 0)
                }
                precondition(!state.active && state.word == nil && state.headOffset() == (0, 0))
                return words
            }
            precondition(play(.expression, beat: 0.4, withKicks: false).isEmpty)
            for message in model.messages {
                precondition(play(.major, beat: 0.47, withKicks: true) == [message])
            }
            precondition(play(.major, beat: 0.32, withKicks: false) == [model.messages[0]])
            for beat in [0.32, 0.5, 0.65] {
                for kicks in [false, true] {
                    precondition(play(.exceptional, beat: beat, withKicks: kicks) == ["DROP", "THE", "BASS"])
                }
            }
            state.start(.major, model: model.rawValue, beat: 0.47, preview: true)
            state.stop()
            precondition(!state.active && !state.preview)
        }
    }

    precondition(DropReaction.automatic(.expression, expressions: false, text: true) == nil)
    precondition(DropReaction.automatic(.major, expressions: false, text: true) == nil)
    precondition(DropReaction.automatic(.exceptional, expressions: false, text: false) == nil)
    precondition(DropReaction.automatic(.exceptional, expressions: true, text: false) == .major)
    precondition(DropReaction.automatic(.exceptional, expressions: false, text: true) == .exceptional)

    // The exceptional cooldown demotes a second large impact, never loses it.
    for rate in [44100.0, 48000.0, 96000.0] {
        for gain: Float in [0.01, 0.0001] {
            var detector = DropDetector(sampleRate: rate)
            var found = [Kind]()
            for i in 0..<Int(62 * rate / 512) {
                let t = Double(i) * 512 / rate
                let strong = (5..<7).contains(t) || (16..<18).contains(t) || (58..<60).contains(t)
                let regular = (29..<31).contains(t)
                let bass: Float = strong ? 7 : (regular ? 1.8 : 0)
                if let kind = detector.process(deep: gain * bass * 0.45, bass: gain * bass,
                                               total: gain * (1 + bass), focused: bass > 0) {
                    found.append(kind)
                }
            }
            precondition(found == [.exceptional, .major, .major, .exceptional], "Unexpected sequence: \(found)")
        }
    }
    print("PASS reaction timing, all characters, preferences and exceptional cooldown")
}
