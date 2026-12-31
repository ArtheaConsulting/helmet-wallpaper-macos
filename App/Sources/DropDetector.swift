// One analysis per FFT hop shared by all displays. All times are in audio seconds.
struct DropEvent {
    let id: UInt64
    enum Kind { case expression, major }
    let kind: Kind
}

struct DropDetector {
    private var active: Float = 0
    private var gap: Float = 0
    private var recessed: Float = 0
    private var bassMean: Float = 0
    private var bodyMean: Float = 0
    private var bassPeak: Float = 0
    private var cooldown: Float = 0
    private var candidate: Candidate?

    // Freeze the pre-impact references while the attack develops. A single FFT
    // window can contain either just the leading edge or a misleading spike.
    private struct Candidate {
        let target: Float
        let buildup: Float
        var age: Float = 0
        var support: Float = 0
        var peak: Float = 0

        mutating func measure(bass: Float, body: Float, dt: Float) {
            age += dt
            peak = max(peak, bass)
            if bass >= max(target * 0.53, body * 0.57) { support += dt }
        }
    }

    // The decision uses only linear band
    // magnitudes, independent of display sensitivity and rendering frame rate.
    mutating func process(bass: Float, body: Float, dt: Float) -> DropEvent.Kind? {
        cooldown = max(0, cooldown - dt)
        if max(bass, body) < 0.00065 {
            gap += dt
            candidate = nil
            if gap > 0.95 {
                recessed = 0
                if gap > 2.4 && active > 0 { self = DropDetector() }
            }
            return nil
        }
        active = min(5, active + dt)
        gap = 0

        // Require an active breakdown. A muted player cannot arm the detector.
        // The slow peak holds the scale of the previous groove through a build.
        let quietLimit = max(bodyMean * 0.58, bassPeak * 0.30)
        let quiet = bass < quietLimit && bass < body * 1.05
        // Compressed transitions may trade midrange for bass at constant power.
        // Keep a floor from the build even if the mids vanish at the cut.
        let bodyReference = max(bodyMean * 0.80, min(bodyMean, body) * 1.12)
        let target = max(0.0016, max(bassPeak * 0.76, max(bodyReference, bassMean * 2.5)))
        if candidate == nil && cooldown == 0 && active >= 2.5 && recessed >= 1.15
            && bass > target * 0.56 && bass > body * 0.62 {
            candidate = Candidate(target: target, buildup: recessed)
        }

        var event: DropEvent.Kind?
        if var c = candidate {
            c.measure(bass: bass, body: body, dt: dt)
            if c.support >= 0.060 && c.peak >= c.target * 0.83 {
                let major = c.buildup >= 1.65 && c.peak >= c.target
                event = major ? .major : .expression
                cooldown = major ? 5 : 2
                recessed = 0
                candidate = nil
            } else if c.age >= 0.145 {
                // A short fill can precede the real return. Preserve the context.
                candidate = nil
                recessed = c.support >= 0.060 ? 0 : max(0, recessed - 0.25)
            } else {
                candidate = c
            }
        } else if quiet && body > 0.00065 {
            recessed = min(4, recessed + dt)
        } else {
            // Prevent the spaces between ordinary kicks from accumulating.
            recessed = bass > target * 0.8 ? 0 : max(0, recessed - dt * 3)
        }

        bassPeak = max(bass, bassPeak * (1 - dt / 18))
        bassMean += (bass - bassMean) * (dt / 0.65)
        bodyMean += (body - bodyMean) * (dt / 0.85)
        return event
    }
}
