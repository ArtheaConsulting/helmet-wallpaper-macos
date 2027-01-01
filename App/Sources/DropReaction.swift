import Foundation

/// A display owns its choreography. All displays consume the same audio event.
struct DropReaction {
    enum Persona: String, CaseIterable {
        case dj, singer, poupou, pop

        var messages: [String] {
            switch self {
            case .dj:     return ["BASS", "BOOM", "MAX"]
            case .singer: return ["YEAH", "OH!", "HEY!"]
            case .poupou: return ["POP!", "WOW", "YAY!"]
            case .pop:    return ["HYPE", "KICK", "OMG"]
            }
        }
    }

    private(set) var persona = Persona.dj
    private(set) var kind: DropEvent.Kind?
    private(set) var beat = 0.468
    private(set) var age = 0.0
    private(set) var pulse = 0.0
    private(set) var word: String?
    private(set) var wordAge = 0.0
    private(set) var wordFade = 1.0
    private(set) var preview = false
    private var nextMessage = 0
    private var lastBeat = 0.0
    private var phraseStep = 0

    var active: Bool { kind != nil }
    var phase: Double { age / beat }
    var duration: Double { (kind == .expression ? 2 : 4) * beat }
    var envelope: Double {
        min(1, age / 0.065, max(0, duration - age) / 0.15)
    }

    static func automatic(_ kind: DropEvent.Kind, expressions: Bool, text: Bool) -> DropEvent.Kind? {
        if kind == .exceptional && text { return .exceptional }
        guard expressions else { return nil }
        return kind == .expression ? .expression : .major
    }

    mutating func start(_ kind: DropEvent.Kind, model: String, beat: Double, preview: Bool) {
        let selected = Persona(rawValue: model) ?? .dj
        if selected != persona { nextMessage = 0 }
        persona = selected
        self.kind = kind
        self.beat = min(0.65, max(0.32, beat))
        self.preview = preview
        age = 0
        lastBeat = 0
        pulse = 1
        phraseStep = 0
        word = kind == .exceptional ? "DROP" : nil
        wordAge = 0
        wordFade = 1
    }

    mutating func stop() {
        kind = nil
        word = nil
        pulse = 0
        preview = false
    }

    mutating func advance(dt: Double, kick: Bool) {
        guard let kind else { return }
        age += dt
        if age >= duration { stop(); return }
        let sinceBeat = age - lastBeat
        // Accept a nearby real attack. Fall back to the estimated beat on a rest.
        let accent = (kick && sinceBeat >= beat * 0.76) || sinceBeat >= beat * 1.06
        pulse = accent ? 1 : pulse * exp(-dt * 9)
        if accent { lastBeat = age }
        wordAge += dt

        switch kind {
        case .expression:
            break
        case .major:
            // Eyes, one signature word, then a final animated expression.
            if accent && phraseStep == 0 {
                let messages = persona.messages
                word = messages[nextMessage % messages.count]
                nextMessage = (nextMessage + 1) % messages.count
                phraseStep = 1
                wordAge = 0
            }
            wordFade = min(1, max(0, (2.65 - phase) * 6))
            if phase >= 2.65 { word = nil }
        case .exceptional:
            if accent && phraseStep < 2 {
                phraseStep += 1
                wordAge = 0
                word = phraseStep == 1 ? "THE" : "BASS"
            }
            wordFade = envelope
        }
    }

    /// Pitch and roll in radians. Fade both back to the live pose before resting.
    func headOffset() -> (pitch: Double, roll: Double) {
        guard active else { return (0, 0) }
        let scale = envelope * (kind == .expression ? 0.5 : 1)
        let swing = sin(.pi * phase)
        switch persona {
        case .dj:     return (scale * 0.07 * pulse, 0)
        case .singer: return (-scale * 0.036, scale * 0.055 * swing)
        case .poupou: return (scale * 0.075 * cos(2 * .pi * phase), -scale * 0.035 * swing)
        case .pop:    return (-scale * 0.026 * pulse, scale * 0.105 * cos(.pi * phase * 0.5))
        }
    }
}

/// Bass gestures share the ear detector. Only accepted attacks advance the sequence.
struct BassNod {
    static let defaultAmount = 0.5

    // Both preferences and saved looks used a single switch in 1.3.2.
    static func restoredAmount(_ amount: Double?, legacyEnabled: Bool?) -> Double {
        guard let amount, amount.isFinite else { return legacyEnabled == false ? 0 : defaultAmount }
        return min(1, max(0, amount))
    }

    private static let limit = 8.0 * Double.pi / 180
    private enum Style { case simple, rebound, sway }
    private struct Gesture {
        var age = 1.0
        var period = 0.0
        var gain = 0.0
        var style = Style.simple
        var side = 0.0
        var accent = 1.0

        var active: Bool {
            switch style {
            case .simple: return age < period
            case .rebound: return age < period * 1.13
            case .sway: return age < period * 1.68
            }
        }

        func pose() -> (pitch: Double, roll: Double) {
            guard active else { return (0, 0) }
            if style == .simple {
                let attack = period * 0.28
                let t = age < attack ? age / attack : (period - age) / (period - attack)
                return (gain * t * t * (3 - 2 * t), 0)
            }

            // Asymmetric cosine curves meet at zero velocity.
            let phase = age / period
            func curve(_ start: Double, _ peak: Double, _ end: Double) -> Double {
                guard phase > start && phase < end else { return 0 }
                let u = (phase - peak) / (phase < peak ? peak - start : end - peak)
                return 0.5 + 0.5 * cos(.pi * u)
            }
            if style == .sway {
                let pitch = 0.92 * curve(0, 0.285, 0.67) - 0.42 * curve(0.60, 0.91, 1.36)
                return (gain * accent * pitch, gain * side * 0.50 * curve(0, 0.72, 1.68))
            }
            let pitch = 0.735 * curve(0, 0.245, 0.535) - 0.37 * curve(0.48, 0.78, 1.13)
            return (gain * pitch, gain * side * 0.30 * curve(0, 0.46, 1.03))
        }
    }

    // Keep recovery separate from the onset lockout. An earlier sway can finish
    // even when the next impact starts a rebound. No per-frame buffer allocation.
    private var current = Gesture(), previous = Gesture(), oldest = Gesture()
    private var lockout = 0.0
    private var interval = 0.43
    private var nextImpact = 0
    private var haloArmed = true
    var active: Bool { current.active || previous.active || oldest.active }

    mutating func hear(halo: Double, kick: Double, beat: Double, enabled: Bool, alternating: Bool) {
        // Require a valley before a sustained note can trigger again.
        if halo < 0.22 { haloArmed = true }
        let rising = haloArmed && halo >= 0.52
        if rising || kick > 0 { haloArmed = false }
        guard enabled, current.age >= lockout, rising || kick > 0.32 else { return }
        let strength = max(kick, rising ? min(0.70, halo) : 0)
        let gain = Self.limit * min(1, (strength - 0.32) / 0.68)
        lockout = min(0.355, max(0.275, beat * 0.73))
        let gap = current.age
        oldest = previous
        previous = current
        guard alternating else {
            nextImpact = 0
            current = Gesture(age: 0, period: lockout, gain: gain)
            return
        }

        if gap > 0.80 || previous.style == .simple { interval = beat }
        else if gap >= 0.255 && gap < 0.69 { interval += 0.45 * (gap - interval) }
        let sway = nextImpact >= 8
        let side = (sway ? nextImpact / 2 : nextImpact).isMultiple(of: 2) ? 1.0 : -1.0
        let accent = sway && !nextImpact.isMultiple(of: 2) ? 0.39 : 1.0
        current = Gesture(age: 0, period: min(0.55, max(0.28, interval)), gain: gain,
                          style: sway ? .sway : .rebound, side: side, accent: accent)
        nextImpact = (nextImpact + 1) % 16
    }

    mutating func advance(dt: Double, amount: Double) -> (pitch: Double, roll: Double) {
        guard amount > 0 else {
            if active || nextImpact != 0 || current.age < lockout {
                let armed = haloArmed
                self = BassNod()
                haloArmed = armed
            }
            return (0, 0)
        }
        // Keep measuring the last gap after the visible gesture has finished.
        if current.age <= 0.80 || current.active { current.age += dt }
        if previous.active { previous.age += dt }
        if oldest.active { oldest.age += dt }
        guard active else { return (0, 0) }
        let a = current.pose(), b = previous.pose(), c = oldest.pose()
        let level = min(1, amount)
        let rollLimit = Self.limit * 0.55
        return (max(-Self.limit, min(Self.limit, a.pitch + b.pitch + c.pitch)) * level,
                max(-rollLimit, min(rollLimit, a.roll + b.roll + c.roll)) * level)
    }
}
