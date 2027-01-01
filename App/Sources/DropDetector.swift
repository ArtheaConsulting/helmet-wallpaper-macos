// One analysis per FFT hop shared by all displays. All times are in audio seconds.
struct DropEvent {
    let id: UInt64
    enum Kind { case expression, major, exceptional }
    let kind: Kind
}

/// Contrast the deepest bass with both the full mix and the preceding groove.
/// All levels are linear power before the visual EQ, gain or compression.
struct DropDetector {
    // Cumulative deep bass, whole bass, mix power and bass-dominant time.
    // Window differences cost the same at every sample rate.
    private typealias Power = SIMD4<Double>
    private var history: [Power]
    private var sum = Power.zero
    private var index = 0
    private var count = 0
    private let attack: Int
    private let lead: Int
    private let short: Int
    private let recent: Int
    private let dt: Double
    private var silence = 0.0
    private var cooldown = 0.0
    private var exceptionalCooldown = 0.0
    private(set) var preparing = false
    private var expressionCooldown = 0.0

    init(sampleRate: Double = 48000) {
        let step = 512 / sampleRate
        dt = step
        attack = max(1, Int((0.105 / step).rounded()))
        short = Int((1.28 / step).rounded())
        lead = Int((0.19 / step).rounded())
        recent = Int((1.88 / step).rounded())
        history = Array(repeating: .zero, count: Int((3.3 / step).rounded()) + 1)
    }

    private func past(_ frames: Int) -> Power {
        guard frames < count else { return .zero }
        let offset = index - frames
        return history[offset < 0 ? offset + history.count : offset]
    }

    private func priorBassIsQuiet() -> Bool {
        let prior = past(lead) - past(recent)
        return prior.bassPower < prior.mixPower * 0.18
    }

    mutating func process(deep: Float, bass: Float, total: Float, focused: Bool) -> DropEvent.Kind? {
        preparing = false
        cooldown = max(0, cooldown - dt)
        exceptionalCooldown = max(0, exceptionalCooldown - dt)
        expressionCooldown = max(0, expressionCooldown - dt)
        silence = total < 0.00065 * 0.00065 ? silence + dt : 0
        if silence > 0.95 {
            sum = .zero
            count = 0
            return nil
        }

        sum += Power(Double(deep), Double(bass), Double(total), focused ? 1 : 0)
        index = index + 1 == history.count ? 0 : index + 1
        history[index] = sum
        count = min(count + 1, history.count)
        guard cooldown == 0, Double(count) * dt >= 2.5 else { return nil }

        // About 100 ms of evidence. A narrow, loud spike or the upper part of
        // a kick alone cannot qualify. Ratios compare powers, not amplitudes.
        let hit = (sum - past(attack)) / Double(attack)
        // An early, reversible squint during the onset. Never emit an event here.
        preparing = hit.support >= 0.25 && hit.bassPower > hit.mixPower * 0.38
            && hit.bassPower > 0.0016 * 0.0016 && hit.bassPower < hit.mixPower * 0.58
            && priorBassIsQuiet()
        guard hit.support >= 0.48, hit.bassPower > 0.0016 * 0.0016,
              hit.bassPower > hit.mixPower * 0.58, hit.deepPower > hit.mixPower * 0.135 else { return nil }
        // Exclude the current attack from both references.
        let prior = past(lead)
        let groove = (prior - past(recent)) / Double(recent - lead)
        let length = min(count, history.count - 1)
        let build = (prior - past(length)) / Double(length - lead)
        guard groove.mixPower > 0.00065 * 0.00065 else { return nil }

        // A breakdown followed by an attack strong enough to dominate the mix.
        let clearBreak = groove.bassPower < groove.mixPower * 0.025
        let returnOfBass = (clearBreak || build.deepPower < build.mixPower * 0.06)
            && groove.bassPower < groove.mixPower * 0.40 && hit.bassPower > groove.mixPower * 0.88
        let compressedReturn = clearBreak && hit.bassPower > groove.mixPower * 0.50
            && hit.bassPower > hit.mixPower * 0.76
        // During a loud build, overall volume may fall on the drop. Listen for
        // the fundamental returning after the energy shifted to higher bass.
        let deeperNote = groove.bassPower > groove.mixPower * 0.55 && groove.deepPower < groove.mixPower * 0.10
            && groove.deepPower < build.deepPower * 0.67 && hit.deepPower > groove.deepPower * 4
            && hit.deepPower > hit.mixPower * 0.36 && hit.deepPower > groove.mixPower * 0.31
        if returnOfBass || deeperNote || compressedReturn {
            cooldown = 8
            // Promote only an already confirmed drop. Require both a large
            // contrast and a bass-dominant mix, independent of listening volume.
            if exceptionalCooldown == 0 && hit.bassPower >= groove.mixPower * 3
                && hit.bassPower >= hit.mixPower * 0.70 {
                exceptionalCooldown = 45
                return .exceptional
            }
            return .major
        }
        // Reserve expressions for shorter breaks. Keep their cooldown separate
        // so an expression cannot suppress a stronger musical transition.
        let pause = prior - past(short)
        if expressionCooldown == 0 && pause.bassPower < pause.mixPower * 0.025
            && hit.bassPower > groove.mixPower * 1.2 && hit.bassPower > hit.mixPower * 0.73 {
            expressionCooldown = 2
            return .expression
        }
        return nil
    }
}

private extension SIMD4 where Scalar == Double {
    var deepPower: Double { x }
    var bassPower: Double { y }
    var mixPower: Double { z }
    var support: Double { w }
}
