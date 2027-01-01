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

/// A single, non-accumulating pitch accent on a confirmed low-frequency attack.
struct BassNod {
    static let defaultAmount = 0.5

    // Both preferences and saved looks used a single switch in 1.3.2.
    static func restoredAmount(_ amount: Double?, legacyEnabled: Bool?) -> Double {
        guard let amount, amount.isFinite else { return legacyEnabled == false ? 0 : defaultAmount }
        return min(1, max(0, amount))
    }

    private var age = 0.0
    private var duration = 0.0
    private var amplitude = 0.0
    var active: Bool { age < duration }

    private var haloArmed = true

    mutating func hear(halo: Double, kick: Double, beat: Double, enabled: Bool) {
        // A rising ear halo can also come from a rounded bass note without a sharp kick.
        // Wait for a real valley before allowing another such note. A held bass never loops.
        if halo < 0.22 { haloArmed = true }
        let rising = haloArmed && halo >= 0.52
        if rising || kick > 0 { haloArmed = false }
        guard enabled, !active, rising || kick > 0.32 else { return }
        let strength = max(kick, rising ? min(0.70, halo) : 0)
        age = 0
        duration = min(0.355, max(0.275, beat * 0.73))
        let impact = min(1, (strength - 0.32) / 0.68)
        amplitude = (8.0 * .pi / 180) * impact
    }

    mutating func advance(dt: Double, amount: Double) -> Double {
        guard active else { return 0 }
        guard amount > 0 else {
            age = duration
            return 0
        }
        age += dt
        guard active else { return 0 }
        // Ease in, then ease out more slowly. Zero slope at each join.
        let attack = duration * 0.28
        let t = age < attack ? age / attack : (duration - age) / (duration - attack)
        return amplitude * min(1, amount) * t * t * (3 - 2 * t)
    }
}
