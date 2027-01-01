import AppKit
import SceneKit

/// Official Sugar Pop Run vinyl hair & neon LED flavor palettes extracted from
/// Poupou DJ v02.blend, Pop 11.blend, Palette-v01.blend, and Casting Poupou Pop.blend.
/// Applied live via GPU shader uniforms with 0% extra CPU/GPU/VRAM cost.
struct SugarPopFlavor: Identifiable, Equatable {
    let id: String
    let name: String
    let swatchRGB: (Double, Double, Double)       // UI sRGB swatch dot
    // 5-stop linear RGB vinyl hair ramp (deep root shadow -> rich base -> main lacquer -> highlight -> luminous tip)
    let c0: SCNVector3
    let c1: SCNVector3
    let c2: SCNVector3
    let c3: SCNVector3
    let c4: SCNVector3
    let rim: SCNVector3                           // Linear RGB studio Fresnel rim on glossy hair
    // Visor LED colors (sRGB 0..1)
    let ledBody: (Double, Double, Double)
    let ledHot: (Double, Double, Double)
    let ledCore: (Double, Double, Double)
    let ledRefl: (Double, Double, Double)
    // HDR Linear ear ring & 3D shockwave glow
    let earBase: SCNVector3
    let earHot: SCNVector3
    let shockCol: SCNVector3

    static func == (lhs: SugarPopFlavor, rhs: SugarPopFlavor) -> Bool { lhs.id == rhs.id }

    static let all: [SugarPopFlavor] = [
        // 1) Glacier — Poupou DJ signature (exact Poupou DJ v02.blend 5-stop ramp)
        SugarPopFlavor(
            id: "glacier", name: "Glacier",
            swatchRGB: (0.04, 0.78, 1.00),
            c0: SCNVector3(0.001, 0.018, 0.115),
            c1: SCNVector3(0.001, 0.085, 0.530),
            c2: SCNVector3(0.001, 0.520, 0.780),
            c3: SCNVector3(0.001, 0.750, 0.900),
            c4: SCNVector3(0.016, 0.910, 1.000),
            rim: SCNVector3(0.18, 0.78, 1.00),
            ledBody: (0.03, 0.38, 1.00),
            ledHot:  (0.36, 0.84, 1.00),
            ledCore: (0.72, 0.94, 1.00),
            ledRefl: (0.015, 0.08, 0.24),
            earBase: SCNVector3(0.00, 1.15, 2.25),
            earHot:  SCNVector3(0.06, 2.35, 3.60),
            shockCol: SCNVector3(0.05, 1.78, 3.35)
        ),
        // 2) Framboise — Pop 11 signature (exact Pop 11.blend raspberry/cherry/cassis palette)
        SugarPopFlavor(
            id: "framboise", name: "Framboise",
            swatchRGB: (0.94, 0.14, 0.46),
            c0: SCNVector3(0.180, 0.002, 0.036),
            c1: SCNVector3(0.360, 0.004, 0.072),
            c2: SCNVector3(0.560, 0.006, 0.105),
            c3: SCNVector3(0.820, 0.008, 0.135),
            c4: SCNVector3(1.000, 0.050, 0.240),
            rim: SCNVector3(1.00, 0.18, 0.46),
            ledBody: (1.00, 0.11, 0.55),
            ledHot:  (1.00, 0.62, 0.88),
            ledCore: (1.00, 0.76, 0.92),
            ledRefl: (0.18, 0.03, 0.11),
            earBase: SCNVector3(2.25, 0.00, 0.92),
            earHot:  SCNVector3(3.60, 0.06, 1.65),
            shockCol: SCNVector3(3.15, 0.06, 1.42)
        ),
        // 3) Bleu électrique — Official Palette-v01.blend mascot (#0052ff / #118bff / #1525bb)
        SugarPopFlavor(
            id: "bleu", name: "Bleu électrique",
            swatchRGB: (0.08, 0.42, 1.00),
            c0: SCNVector3(0.004, 0.010, 0.220),
            c1: SCNVector3(0.007, 0.019, 0.497),
            c2: SCNVector3(0.000, 0.084, 1.000),
            c3: SCNVector3(0.005, 0.258, 1.000),
            c4: SCNVector3(0.045, 0.520, 1.000),
            rim: SCNVector3(0.14, 0.52, 1.00),
            ledBody: (0.04, 0.50, 1.00),
            ledHot:  (0.38, 0.82, 1.00),
            ledCore: (0.76, 0.94, 1.00),
            ledRefl: (0.02, 0.10, 0.24),
            earBase: SCNVector3(0.02, 0.92, 2.55),
            earHot:  SCNVector3(0.12, 1.95, 3.80),
            shockCol: SCNVector3(0.08, 1.35, 3.55)
        ),
        // 4) Bubble-gum — Official Palette-v01.blend mascot (#ff0d8c / #ff58af / #bf0056)
        SugarPopFlavor(
            id: "bubblegum", name: "Bubble-gum",
            swatchRGB: (1.00, 0.24, 0.65),
            c0: SCNVector3(0.240, 0.000, 0.050),
            c1: SCNVector3(0.521, 0.000, 0.093),
            c2: SCNVector3(1.000, 0.008, 0.262),
            c3: SCNVector3(1.000, 0.098, 0.429),
            c4: SCNVector3(1.000, 0.260, 0.620),
            rim: SCNVector3(1.00, 0.30, 0.72),
            ledBody: (1.00, 0.20, 0.68),
            ledHot:  (1.00, 0.64, 0.90),
            ledCore: (1.00, 0.82, 0.95),
            ledRefl: (0.20, 0.04, 0.14),
            earBase: SCNVector3(2.40, 0.08, 1.20),
            earHot:  SCNVector3(3.75, 0.35, 2.15),
            shockCol: SCNVector3(3.30, 0.22, 1.75)
        ),
        // 5) Cerise — Official Palette-v01.blend hero mascot (glossy cherry red + vivid magenta LEDs!)
        SugarPopFlavor(
            id: "cerise", name: "Cerise",
            swatchRGB: (0.90, 0.09, 0.14),
            c0: SCNVector3(0.220, 0.001, 0.006),
            c1: SCNVector3(0.468, 0.002, 0.012),
            c2: SCNVector3(0.761, 0.004, 0.014),
            c3: SCNVector3(0.913, 0.010, 0.013),
            c4: SCNVector3(1.000, 0.045, 0.032),
            rim: SCNVector3(1.00, 0.14, 0.22),
            ledBody: (1.00, 0.12, 0.48),
            ledHot:  (1.00, 0.56, 0.80),
            ledCore: (1.00, 0.78, 0.88),
            ledRefl: (0.20, 0.025, 0.09),
            earBase: SCNVector3(2.45, 0.02, 0.72),
            earHot:  SCNVector3(3.80, 0.18, 1.40),
            shockCol: SCNVector3(3.35, 0.10, 1.15)
        ),
        // 6) Menthe — Official Palette-v01.blend & C04 Casting (#00cf91 / #05f5ae / #008675)
        SugarPopFlavor(
            id: "menthe", name: "Menthe",
            swatchRGB: (0.04, 0.86, 0.62),
            c0: SCNVector3(0.000, 0.120, 0.090),
            c1: SCNVector3(0.000, 0.260, 0.195),
            c2: SCNVector3(0.002, 0.624, 0.340),
            c3: SCNVector3(0.004, 0.840, 0.480),
            c4: SCNVector3(0.080, 0.980, 0.680),
            rim: SCNVector3(0.06, 1.00, 0.70),
            ledBody: (0.04, 0.96, 0.66),
            ledHot:  (0.45, 1.00, 0.86),
            ledCore: (0.78, 1.00, 0.94),
            ledRefl: (0.015, 0.20, 0.13),
            earBase: SCNVector3(0.01, 2.05, 1.32),
            earHot:  SCNVector3(0.18, 3.45, 2.35),
            shockCol: SCNVector3(0.06, 2.95, 1.95)
        ),
        // 7) Citron — Official Palette-v01.blend mascot (#ffdc00 / #fff132 / #ee9800)
        SugarPopFlavor(
            id: "citron", name: "Citron",
            swatchRGB: (1.00, 0.86, 0.08),
            c0: SCNVector3(0.460, 0.135, 0.000),
            c1: SCNVector3(0.855, 0.314, 0.000),
            c2: SCNVector3(1.000, 0.716, 0.000),
            c3: SCNVector3(1.000, 0.880, 0.032),
            c4: SCNVector3(1.000, 0.960, 0.240),
            rim: SCNVector3(1.00, 0.88, 0.16),
            ledBody: (1.00, 0.84, 0.06),
            ledHot:  (1.00, 0.94, 0.50),
            ledCore: (1.00, 0.98, 0.80),
            ledRefl: (0.20, 0.16, 0.015),
            earBase: SCNVector3(2.15, 1.62, 0.02),
            earHot:  SCNVector3(3.45, 2.85, 0.25),
            shockCol: SCNVector3(3.05, 2.35, 0.08)
        ),
        // 8) Mandarine — Official C03 Casting Poupou Pop.blend (0.960, 0.168, 0.006)
        SugarPopFlavor(
            id: "mandarine", name: "Mandarine",
            swatchRGB: (1.00, 0.45, 0.10),
            c0: SCNVector3(0.380, 0.055, 0.002),
            c1: SCNVector3(0.768, 0.134, 0.005),
            c2: SCNVector3(0.960, 0.168, 0.006),
            c3: SCNVector3(1.000, 0.245, 0.022),
            c4: SCNVector3(1.000, 0.440, 0.085),
            rim: SCNVector3(1.00, 0.36, 0.06),
            ledBody: (1.00, 0.44, 0.08),
            ledHot:  (1.00, 0.74, 0.40),
            ledCore: (1.00, 0.88, 0.72),
            ledRefl: (0.20, 0.08, 0.015),
            earBase: SCNVector3(2.35, 0.58, 0.02),
            earHot:  SCNVector3(3.65, 1.35, 0.18),
            shockCol: SCNVector3(3.25, 0.88, 0.06)
        ),
        // 9) Violette — Official C07 Casting Poupou Pop.blend (0.252, 0.043, 0.735)
        SugarPopFlavor(
            id: "violette", name: "Violette",
            swatchRGB: (0.58, 0.26, 1.00),
            c0: SCNVector3(0.085, 0.012, 0.290),
            c1: SCNVector3(0.185, 0.030, 0.560),
            c2: SCNVector3(0.252, 0.043, 0.735),
            c3: SCNVector3(0.360, 0.075, 0.900),
            c4: SCNVector3(0.560, 0.200, 1.000),
            rim: SCNVector3(0.62, 0.22, 1.00),
            ledBody: (0.72, 0.32, 1.00),
            ledHot:  (0.88, 0.65, 1.00),
            ledCore: (0.94, 0.84, 1.00),
            ledRefl: (0.14, 0.05, 0.22),
            earBase: SCNVector3(1.18, 0.22, 2.50),
            earHot:  SCNVector3(2.25, 0.75, 3.85),
            shockCol: SCNVector3(1.75, 0.38, 3.45)
        ),
        // 10) Grenadine — Official C09 Casting Poupou Pop.blend (0.755, 0.011, 0.024)
        SugarPopFlavor(
            id: "grenadine", name: "Grenadine",
            swatchRGB: (0.95, 0.16, 0.28),
            c0: SCNVector3(0.280, 0.004, 0.010),
            c1: SCNVector3(0.604, 0.009, 0.019),
            c2: SCNVector3(0.755, 0.011, 0.024),
            c3: SCNVector3(0.866, 0.018, 0.033),
            c4: SCNVector3(1.000, 0.080, 0.100),
            rim: SCNVector3(1.00, 0.16, 0.22),
            ledBody: (1.00, 0.16, 0.26),
            ledHot:  (1.00, 0.56, 0.62),
            ledCore: (1.00, 0.80, 0.84),
            ledRefl: (0.20, 0.03, 0.05),
            earBase: SCNVector3(2.45, 0.06, 0.26),
            earHot:  SCNVector3(3.75, 0.35, 0.65),
            shockCol: SCNVector3(3.35, 0.14, 0.42)
        ),
    ]

    static func defaultID(for model: String) -> String {
        model == "pop" ? "framboise" : "glacier"
    }

    static func find(_ id: String?, forModel model: String) -> SugarPopFlavor {
        let target = (id != nil && !id!.isEmpty) ? id! : defaultID(for: model)
        return all.first(where: { $0.id == target }) ?? all[model == "pop" ? 1 : 0]
    }

    /// Vibrant emerald charging palette used when MagSafe / AC power is plugged in!
    static let chargeGreen = SugarPopFlavor(
        id: "charge_green", name: "Charge",
        swatchRGB: (0.06, 0.96, 0.44),
        c0: SCNVector3(0.000, 0.140, 0.045),
        c1: SCNVector3(0.000, 0.340, 0.110),
        c2: SCNVector3(0.004, 0.720, 0.240),
        c3: SCNVector3(0.025, 0.920, 0.360),
        c4: SCNVector3(0.180, 1.000, 0.560),
        rim: SCNVector3(0.12, 1.00, 0.48),
        ledBody: (0.04, 0.98, 0.44),
        ledHot:  (0.45, 1.00, 0.72),
        ledCore: (0.82, 1.00, 0.90),
        ledRefl: (0.015, 0.22, 0.09),
        earBase: SCNVector3(0.02, 2.25, 0.85),
        earHot:  SCNVector3(0.28, 3.60, 1.65),
        shockCol: SCNVector3(0.08, 3.20, 1.35)
    )

    static func lerp(_ a: SugarPopFlavor, _ b: SugarPopFlavor, t rawT: Double) -> SugarPopFlavor {
        let t = max(0.0, min(1.0, rawT))
        let f = CGFloat(t)
        let inv = 1.0 - t
        @inline(__always) func lv(_ v0: SCNVector3, _ v1: SCNVector3) -> SCNVector3 {
            SCNVector3(v0.x + (v1.x - v0.x) * f, v0.y + (v1.y - v0.y) * f, v0.z + (v1.z - v0.z) * f)
        }
        @inline(__always) func lt(_ x0: (Double, Double, Double), _ x1: (Double, Double, Double)) -> (Double, Double, Double) {
            (x0.0 * inv + x1.0 * t, x0.1 * inv + x1.1 * t, x0.2 * inv + x1.2 * t)
        }
        return SugarPopFlavor(
            id: t >= 0.5 ? b.id : a.id,
            name: t >= 0.5 ? b.name : a.name,
            swatchRGB: lt(a.swatchRGB, b.swatchRGB),
            c0: lv(a.c0, b.c0), c1: lv(a.c1, b.c1), c2: lv(a.c2, b.c2), c3: lv(a.c3, b.c3), c4: lv(a.c4, b.c4),
            rim: lv(a.rim, b.rim),
            ledBody: lt(a.ledBody, b.ledBody),
            ledHot:  lt(a.ledHot,  b.ledHot),
            ledCore: lt(a.ledCore, b.ledCore),
            ledRefl: lt(a.ledRefl, b.ledRefl),
            earBase: lv(a.earBase, b.earBase),
            earHot:  lv(a.earHot,  b.earHot),
            shockCol: lv(a.shockCol, b.shockCol)
        )
    }

    /// Studio ambient background halo RGB (linear) for any halo color choice ("auto", "white", or any flavor id)
    static func haloLinearRGB(choice: String, model: String, activeFlavor: SugarPopFlavor, isRed: Bool, chargeThemeMix: Double) -> SCNVector3 {
        var base: SCNVector3
        if choice == "white" {
            base = SCNVector3(0.42, 0.46, 0.54)
        } else if choice != "auto", let explicit = all.first(where: { $0.id == choice }) {
            base = explicit.rim
        } else {
            if isRed {
                base = SCNVector3(0.95, 0.08, 0.05)
            } else if model == "poupou" || model == "pop" {
                base = activeFlavor.rim
            } else if model == "singer" {
                base = SCNVector3(0.95, 0.14, 0.50)
            } else {
                base = SCNVector3(0.08, 0.54, 1.00)
            }
        }
        if choice == "auto" && chargeThemeMix > 0.01 {
            let f = CGFloat(chargeThemeMix)
            let g = chargeGreen.rim
            base = SCNVector3(base.x + (g.x - base.x) * f, base.y + (g.y - base.y) * f, base.z + (g.z - base.z) * f)
        }
        return base
    }
}

/// User-saved custom ambiance preset persisted in UserDefaults (JSON)
struct CustomWallpaperPreset: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var helmetModel: String
    var perScreenModels: [String: String]
    var poupouFlavor: String
    var popFlavor: String
    var perScreenFlavors: [String: String]
    var eqStyle: String
    var perScreenEqStyles: [String: String]
    var colorMode: String
    var gazeMode: String
    var gazeAmplitude: Double
    var headMotion: Double
    var helmetScale: Double
    var ledBrightness: Double
    var bloomStrength: Double
    var crownLight: Double
    var ambientHaloIntensity: Double
    var ambientHaloColor: String
    var shockwaveIntensity: Double
    var shockwaveSoftness: Double
    var audioSensitivity: Double
    var bassNodEnabled: Bool? = nil  // Read legacy 1.3.2 presets.
    var bassNodAmount: Double? = nil
    var alternateBassNods: Bool? = nil
    var livingExpressions: Bool
    var dropExpressions: Bool
    var dropTextEnabled: Bool?  // Optional for presets saved with 1.0
    var duoMode: Bool
}

