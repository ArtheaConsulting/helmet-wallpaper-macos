import AppKit
import SceneKit
import Metal
import CoreGraphics

struct WallpaperConfig {
    var helmetModel: String = "dj"        // "dj" | "singer" | "poupou" | "pop" (default / single-screen)
    var perScreenModels: [String: String] = [:] // displayID -> "dj" | "singer" | "poupou" | "pop"
    var poupouFlavor: String = "glacier"  // Default Sugar Pop Run flavor for Poupou DJ
    var popFlavor: String = "framboise"   // Default Sugar Pop Run flavor for Pop / Framboise
    var perScreenFlavors: [String: String] = [:] // displayID -> SugarPopFlavor.id
    var activeFlavorOverride: String = "" // Transient per-screen flavor set by WallpaperWindowManager
    var eqStyle: String = "horizon"       // "horizon" | "sculpted" | "temples" (default / single-screen)
    var perScreenEqStyles: [String: String] = [:] // displayID -> "horizon" | "sculpted" | "temples"
    var colorMode: String = "blue"        // "blue" (Signal: Blue DJ / Rose Singer / Flavor) | "red" (Sanction)
    var gazeMode: String = "living"       // "living" | "auto" | "fixed"
    var gazeAmplitude: Double = 1.0       // 0.0 .. 2.0
    var headMotion: Double = 0.85         // 0.0 .. 1.5 (3D helmet follow amplitude)
    var helmetScale: Double = 0.90        // 0.60 .. 1.05
    var ledBrightness: Double = 1.0       // 0.25 .. 1.50 (dedicated visor LED diode brightness)
    var bloomStrength: Double = 1.0       // 0.40 .. 1.50
    var crownLight: Double = 0.80         // 0.00 .. 1.00 (0.80 = reference calibrated rim)
    var ambientHaloIntensity: Double = 0.0 // 0.00 (pure OLED black) .. 1.00 (studio radial glow)
    var ambientHaloColor: String = "auto"  // "auto" | "white" | any SugarPopFlavor.id
    var shockwaveIntensity: Double = 1.0  // 0.00 .. 1.50 (ear bass shockwave opacity/power)
    var shockwaveSoftness: Double = 0.0   // 0.00 (Net) .. 1.00 (Diffus / Voluptueux)
    var audioSensitivity: Double = 0.70   // 0.10 .. 2.00
    var livingExpressions: Bool = true    // Rare natural winks in idle
    var dropExpressions: Bool = true      // Joyful LED hearts / energy chevrons on big musical drops
    var dropTextEnabled: Bool = true      // Beat-synced "DROP" -> "THE" -> "BASS" LED typography on major festival drops
    var duoMode: Bool = true              // Multi-screen characters glance at each other in idle
    var autoBatteryEco: Bool = true       // Auto 30fps + MSAA 2x on MacBook battery / Low Power Mode
    var autoNightMode: Bool = false       // Gently softens LEDs & bloom in late evening (21:30 - 07:00)
    var batteryReactions: Bool = true     // <=20% red alert + green charging animation on plug-in
    var chargeAnimStyle: String = "eyes"  // "eyes" (green filling eyes only) | "theme" (full emerald theme)
    var flavorRotationMode: String = "off" // "off" | "unlock" | "hourly"
    var globalHotkeysEnabled: Bool = false // Optional ⌥⌘P / ⌥⌘C / ⌥⌘R global shortcuts
    var autoPauseBackground: Bool = true  // Pause GPU when windows cover the desktop
    var preferredFPS: Int = 30            // 30 (Éco VSync) | 60 (Fluide VSync) — exact divisors of 120Hz ProMotion & 180Hz!
    var allScreens: Bool = true
    var paused: Bool = false
    // Transient runtime modifiers set by WallpaperWindowManager (not persisted)
    var nightDimFactor: Double = 1.0      // 1.0 daytime -> ~0.62 nighttime when autoNightMode is ON
    var lowBatteryAlert: Bool = false     // true when on battery <= 20% and batteryReactions is ON

    func model(forDisplayID id: String) -> String {
        perScreenModels[id] ?? helmetModel
    }

    func flavorID(forDisplayID id: String, model: String) -> String {
        if let custom = perScreenFlavors[id], !custom.isEmpty {
            return custom
        }
        return model == "pop" ? popFlavor : poupouFlavor
    }

    func eqStyle(forDisplayID id: String, model: String) -> String {
        let raw = perScreenEqStyles[id] ?? eqStyle
        if model != "pop" && raw == "temples" {
            return "horizon"
        }
        return raw
    }

    func resolvedFlavor(forModel model: String) -> SugarPopFlavor {
        if !activeFlavorOverride.isEmpty {
            return SugarPopFlavor.find(activeFlavorOverride, forModel: model)
        }
        let fid = (model == "pop") ? popFlavor : poupouFlavor
        return SugarPopFlavor.find(fid, forModel: model)
    }
}

/// Pure-native SceneKit + Metal 3D helmet engine with:
/// - Tactile procedural PBR normal + roughness + micro-flake maps (obsidian piano lacquer, woven carbon, brushed titanium)
/// - True dual-layer physical visor: recessed LED matrix + unlit dark micro-mesh 2 mm BEHIND curved Fresnel smoked glass
///   that physically reflects and scatters the active LEDs across the glass layer with real 3D parallax depth!
/// - Decoupled eye-leads-head 3D motion & bass-reactive HDR ear rings.
final class HelmetSceneRenderer {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    let helmetNode = SCNNode()

    private var visorLedMaterial: SCNMaterial?
    private var visorGlassMaterial: SCNMaterial?
    private var earRingMaterial: SCNMaterial?
    private var hairMaterials: [SCNMaterial] = []
    private var crownMaterials: [SCNMaterial] = []
    private var poupouHairMaterials: [SCNMaterial] = []
    private var popHairMaterials: [SCNMaterial] = []
    private var haloNode: SCNNode?
    private var haloMaterial: SCNMaterial?
    private var flavorMorphStart: SugarPopFlavor?
    private var flavorMorphTarget: SugarPopFlavor?
    private var flavorMorphCurrent: SugarPopFlavor?
    private var flavorMorphProgress: Double = 1.0
    private var lastRequestedFlavorID: String = ""
    private var lastUniformThemeMix: Double = -1.0
    // Plug-in green charging animation state (eyes fill smoothly along their exact shape!)
    private var chargeActive: Bool = false
    private var chargeTime: Double = 0.0
    private let chargeDuration: Double = 2.40
    private var chargeStyleIsTheme: Bool = false
    private var chargeWaveFired: Bool = false
    private var chargeEyeMix: Double = 0.0
    private var chargeFillProgress: Double = 0.0
    private var chargePulseBoost: Double = 0.0
    private var chargeThemeMix: Double = 0.0
    private var hairNode: SCNNode?
    private var loadedModel: String = ""

    // 3D Acoustic Ear Shockwave Pool (3 pooled wave slots x 2 ears = 12 tris total, 0% GPU when idle!)
    private struct EarShockwaveSlot {
        let leftNode: SCNNode
        let rightNode: SCNNode
        let material: SCNMaterial
        var active: Bool = false
        var age: Double = 0
        var duration: Double = 0.56
        var power: Double = 1.0
    }
    private var earShockwaves: [EarShockwaveSlot] = []
    private var earShockCooldown: Double = 0
    private var earShockNextIdx: Int = 0
    private var earPosX: Float = 1.135
    private var earPosY: Float = 0.080
    private var earPosZ: Float = -0.094
    private var earRingRadius: Float = 0.335
    private var earTiltY: Float = 0.19
    private var cyanRimLight: SCNLight?
    private var magentaRimLight: SCNLight?
    private var visorBounceLight: SCNLight?

    // Zero-allocation high-res GPU MTLTexture buffers (512x256 crisp diodes + 128x64 silky glass reflection)
    private let texW = 512
    private let texH = 256
    private let reflW = 128
    private let reflH = 64
    private let ledColorSpace = CGColorSpaceCreateDeviceRGB()
    private var ledTexture: MTLTexture?
    private var reflTexture: MTLTexture?
    private var ledPixels: [UInt8] = []
    private var ledBaseBlue: [UInt8] = []
    private var ledBasePink: [UInt8] = []
    private var ledBaseRed: [UInt8] = []
    private var reflPixels: [UInt8] = []

    // Real 2-link damped spring-pendulum physics for Singer ponytail (drives Metal GPU vertex bending!)
    private var hairSwayYaw: Double = 0
    private var hairSwayPitch: Double = 0
    private var hairSwayYawVel: Double = 0
    private var hairSwayPitchVel: Double = 0
    private var hairBendX: Double = 0
    private var hairBendY: Double = 0
    private var hairBendVelX: Double = 0
    private var hairBendVelY: Double = 0
    private var hairWhipX: Double = 0
    private var hairWhipY: Double = 0
    private var hairWhipVelX: Double = 0
    private var hairWhipVelY: Double = 0
    private var hairBassSmooth: Double = 0
    private var hairWavePhase: Double = 0

    // Animation state
    private var time: Double = 0
    private var bootActive = true
    private var bootTime: Double = 0
    private let bootDuration: Double = 2.65

    // Organic Eye Gaze
    private var pointerX: Double = 0
    private var pointerY: Double = 0
    private var lastPointerMove: Double = -10
    private var autoGazeX: Double = 0
    private var autoGazeY: Double = 0
    private var nextAutoGlance: Double = 4.2
    private var gazeX: Double = 0
    private var gazeY: Double = 0
    private var gazeVelX: Double = 0
    private var gazeVelY: Double = 0

    // Coupled 3D Head Motion
    private var headYaw: Double = 0
    private var headPitch: Double = 0
    private var headRoll: Double = 0
    private var headYawVel: Double = 0
    private var headPitchVel: Double = 0

    // Blink, Focus & Living Micro-Expressions (Wink, Hearts/Energy, Duo Partner Glances!)
    private var isBlinking = false
    private var blinkTimer: Double = 0
    private var blinkDuration: Double = 0.23
    private var blinkAmount: Double = 0
    private var nextBlink: Double = 3.6
    private var doubleBlinkQueued = false
    private var focusAmount: Double = 0
    private var focusTarget: Double = 0
    private var focusReleaseTimer: Double = 0

    // Wink (asymmetric single-eye playful wink)
    private var isWinking = false
    private var winkSide: Int = 1           // 0 = left eye, 1 = right eye
    private var winkTimer: Double = 0
    private var winkDuration: Double = 0.42
    private var winkAmount: Double = 0
    private var nextAutoWink: Double = 24.0

    // Shared static GPU asset caches across all monitors (~45-55 MB RAM/VRAM saved on dual-screen setups!)
    private struct CachedH3D3Part {
        let matID: Int
        let r: CGFloat; let g: CGFloat; let b: CGFloat
        let metal: CGFloat; let rough: CGFloat
        let sources: [SCNGeometrySource]
        let element: SCNGeometryElement
    }
    private static var sharedFlakeMaps: (albedo: CGImage?, rough: CGImage?, normal: CGImage?)?
    private static var sharedCarbonMaps: (albedo: CGImage?, rough: CGImage?, normal: CGImage?)?
    private static var sharedMetalMaps: (rough: CGImage?, normal: CGImage?)?
    private static var sharedHairMaps: (albedo: CGImage?, rough: CGImage?, normal: CGImage?)?
    private static var sharedAORamp: CGImage?
    private static var sharedStudioHDR: NSImage?
    private static var sharedMeshCache: [String: [CachedH3D3Part]] = [:]

    // Special Expressive Eyes (Hearts ♥ ♥ on Singer/Pop, Energy Chevrons on DJ/Poupou)
    private var specialExprTimer: Double = 0
    private var specialExprDuration: Double = 1.85
    private var specialExprMix: Double = 0
    private var dropExprCooldown: Double = 10.0
    private var recentEnergyQuiet: Double = 0
    private var preDropEnergyAvg: Double = 0.35

    // Major-Drop Beat-Synced LED Text Sequence: "DROP" -> "THE" -> "BASS"
    private var dropTextActive: Bool = false
    private var dropTextStep: Int = 0           // 0 = "DROP", 1 = "THE", 2 = "BASS"
    private var dropTextStepAge: Double = 0.0
    private var dropTextPulse: Double = 0.0
    private var dropTextFadeOut: Double = 0.0   // 0..1 smooth exit after final "BASS" hold
    private var lastConsumedMajorDropSeq: UInt64 = 0
    private var lastKickStamp: Double = -10.0
    private var beatIntervalEst: Double = 0.468 // ~128 BPM default; adapts live to song kick tempo (92..171 BPM)!

    // Multi-screen Duo Partner Glance override
    private var duoGlanceActive: Bool = false
    private var duoGlanceX: Double = 0
    private var duoGlanceY: Double = 0

    // Audio FFT state
    private let eyeCols = 22
    private let baseRows = 5
    private var colEnergy = [Double](repeating: 0, count: 22)
    private var colPeak = [Double](repeating: 0, count: 22)
    private var colPeakHold = [Double](repeating: 0, count: 22)
    private var rowEnergy = [Double](repeating: 0, count: 5)
    private var rowPeak = [Double](repeating: 0, count: 5)
    private var rowPeakHold = [Double](repeating: 0, count: 5)

    private var eqActivity: Double = 0
    private var silenceTimer: Double = 99
    private var bassSmooth: Double = 0
    private var bassAvg: Double = 0
    private var kickEnergy: Double = 0
    private var earBassPulse: Double = 0
    private var lastConsumedKickSeq: UInt64 = 0

    private(set) var isHighActivity = true
    private(set) var isResting = false

    // Cached scalar state to skip redundant SceneKit material/camera dirtying & LED texture uploads when idle
    private var lastCamZ: Double = -1
    private var lastBloomInt: Double = -1
    private var lastBloomRad: Double = -1
    private var lastCrownGain: Double = -1
    private var lastEnvInt: Double = -1
    private var lastRingGain: Double = -1
    private var lastRingTemp: Double = -1
    private var lastRingRed: Float = -1
    private var lastLedGain: Double = -1
    private var lastGlassReflGain: Double = -1
    private var lastLedUploadTime: Double = -10
    private var lastLedGazeX: Double = -99
    private var lastLedGazeY: Double = -99
    private var lastLedBlink: Double = -1
    private var lastLedWink: Double = -1
    private var lastLedFocus: Double = -1
    private var lastLedBri: Double = -1
    private var lastLedBloom: Double = -1
    private var lastLedRed: Bool = false
    private var lastLedFlavorID: String = ""
    private var lastLedModel: String = ""

    init(initialModel: String = "dj") {
        setupLedContexts()
        setupScene()
        loadHelmetMesh(model: initialModel)
        triggerBoot()
    }

    private func setupLedContexts() {
        ledPixels   = [UInt8](repeating: 0, count: texW * texH * 4)
        ledBaseBlue = [UInt8](repeating: 0, count: texW * texH * 4)
        ledBasePink = [UInt8](repeating: 0, count: texW * texH * 4)
        ledBaseRed  = [UInt8](repeating: 0, count: texW * texH * 4)
        reflPixels  = [UInt8](repeating: 0, count: reflW * reflH * 4)

        // Pre-bake whisper-subtle unlit micro-LED substrate once (copied via single memcpy per frame!)
        for y in 0..<texH {
            for x in 0..<texW {
                let idx = (y * texW + x) * 4
                ledBaseBlue[idx + 3] = 255
                ledBasePink[idx + 3] = 255
                ledBaseRed[idx + 3]  = 255
                if x >= 24 && x < texW - 24 && y >= 20 && y < texH - 20 && (x % 9 == 0) && (y % 9 == 0) {
                    ledBaseBlue[idx + 0] = 0; ledBaseBlue[idx + 1] = 1; ledBaseBlue[idx + 2] = 3
                    ledBasePink[idx + 0] = 3; ledBasePink[idx + 1] = 0; ledBasePink[idx + 2] = 2
                    ledBaseRed[idx + 0]  = 2; ledBaseRed[idx + 1]  = 0; ledBaseRed[idx + 2]  = 0
                }
            }
        }

        if let device = MTLCreateSystemDefaultDevice() {
            let desc1 = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: texW, height: texH, mipmapped: false
            )
            desc1.usage = [.shaderRead]
            ledTexture = device.makeTexture(descriptor: desc1)

            let desc2 = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: reflW, height: reflH, mipmapped: false
            )
            desc2.usage = [.shaderRead]
            reflTexture = device.makeTexture(descriptor: desc2)
        }
    }

    // MARK: - Cycles-Matched Obsidian Photography Studio (100% Real Baked 360° Softbox IBL — Zero Pin-Dots!)
    private func setupScene() {
        scene.background.contents = NSColor.black

        if let hdrImg = Self.sharedStudioHDR {
            scene.lightingEnvironment.contents = hdrImg
            scene.lightingEnvironment.intensity = 1.45
        } else if let hdrURL = Bundle.main.url(forResource: "Studio", withExtension: "hdr") {
            if let img = NSImage(contentsOf: hdrURL) {
                Self.sharedStudioHDR = img
                scene.lightingEnvironment.contents = img
            } else {
                scene.lightingEnvironment.contents = hdrURL
            }
            scene.lightingEnvironment.intensity = 1.45
        }

        // Studio portrait telephoto lens + high bloomThreshold (1.85) so ONLY LEDs & ear rings bloom,
        // keeping mirror lacquer & chrome bevels razor-sharp with ZERO foggy haze around the helmet!
        let cam = SCNCamera()
        cam.zNear = 0.1
        cam.zFar = 40.0
        cam.fieldOfView = 24.5
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.exposureOffset = 0.0
        cam.contrast = 0.22
        cam.saturation = 1.10
        cam.bloomThreshold = 1.85
        cam.bloomIntensity = 1.35
        cam.bloomBlurRadius = 11.0
        cameraNode.camera = cam
        cameraNode.position = SCNVector3(0, 0.08, 7.6)
        cameraNode.look(at: SCNVector3(0, 0.05, 0))
        scene.rootNode.addChildNode(cameraNode)

        helmetNode.name = "HelmetRoot"
        scene.rootNode.addChildNode(helmetNode)

        // Studio Ambient Background Halo (2-triangle analytical radial softbox behind helmet — hidden & 0% GPU when intensity == 0!)
        // Extra-wide (42.0 x 14.0 at z=-10.5) so 16:10, 16:9, 21:9 ultrawide, and 32:9 super-ultrawide NEVER see plane edges!
        let haloPlane = SCNPlane(width: 42.0, height: 14.0)
        let hm = SCNMaterial()
        hm.lightingModel = .constant
        hm.diffuse.contents = NSColor.black
        hm.writesToDepthBuffer = false
        hm.readsFromDepthBuffer = true
        hm.isDoubleSided = false
        hm.shaderModifiers = [
            .fragment: """
            uniform vec3 u_haloCol;
            uniform float u_haloAlpha;
            #pragma body
            float2 uv = _surface.diffuseTexcoord * 2.0 - 1.0;
            // Aspect-independent physical spotlight coordinates (42m x 14m -> 3:1 aspect)
            // Gently stretched horizontally (0.78) for a lush cinematic widescreen/ultrawide studio pool of light
            float2 p = float2(uv.x * 3.15 * 0.78, uv.y * 1.05);
            float r2 = dot(p, p);
            float core = exp(-r2 * 3.4) * 0.36;
            float spread = exp(-r2 * 1.05) * 0.14;
            float edgeFade = smoothstep(1.85, 0.25, length(p));
            float glow = (core + spread) * edgeFade * clamp(u_haloAlpha, 0.0, 1.5);
            // Gate dither strictly to active glow so outer areas remain pure #000000 OLED black with ZERO visible boundary!
            float dither = (fract(sin(dot(_surface.diffuseTexcoord * 1024.0, float2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
            float ditherMask = smoothstep(0.001, 0.012, glow);
            _output.color.rgb = max(u_haloCol * glow + float3(dither * ditherMask), float3(0.0));
            _output.color.a = 1.0;
            """
        ]
        hm.setValue(NSValue(scnVector3: SCNVector3(0.08, 0.54, 1.0)), forKey: "u_haloCol")
        hm.setValue(NSNumber(value: Float(0.0)), forKey: "u_haloAlpha")
        haloPlane.materials = [hm]
        let hNode = SCNNode(geometry: haloPlane)
        hNode.name = "StudioHalo"
        hNode.position = SCNVector3(0, 0.05, -10.5)
        hNode.renderingOrder = -10
        hNode.isHidden = true
        scene.rootNode.addChildNode(hNode)
        haloNode = hNode
        haloMaterial = hm
    }

    // MARK: - High-End Procedural PBR Texture Generators (Runs once at launch in ~45ms!)
    private func makeBitmapContext(_ s: Int) -> CGContext {
        CGContext(
            data: nil, width: s, height: s,
            bitsPerComponent: 8, bytesPerRow: s * 4,
            space: ledColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }

    /// Automotive Obsidian Starry Metallic Flake PBR set (Albedo + Roughness + Micro-Flake Normal)
    private func makeObsidianFlakeMaps() -> (albedo: CGImage?, rough: CGImage?, normal: CGImage?) {
        let s = 512
        var albedoBytes = [UInt8](repeating: 0, count: s * s * 4)
        var roughBytes  = [UInt8](repeating: 0, count: s * s * 4)
        var normalBytes = [UInt8](repeating: 0, count: s * s * 4)

        var seed: UInt64 = 0x51A7_D191_7A10_BEEF
        @inline(__always) func rand() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }

        // Base jet-black obsidian + subtle automotive metallic clearcoat micro-flake sparkle
        for y in 0..<s {
            for x in 0..<s {
                let idx = (y * s + x) * 4
                let r1 = rand()
                let r2 = rand()
                let r3 = rand()

                // Very subtle metallic micro-flake variation (breaks up flat Toy-Story shading!)
                let isMicroFlake = r1 > 0.965
                let isStar = r1 > 0.9985

                if isStar {
                    let bright = UInt8(min(255, 110 + Int(r2 * 130)))
                    albedoBytes[idx + 0] = UInt8(Double(bright) * 0.62)
                    albedoBytes[idx + 1] = UInt8(Double(bright) * 0.80)
                    albedoBytes[idx + 2] = bright
                    albedoBytes[idx + 3] = 255
                } else if isMicroFlake {
                    let fl = UInt8(10 + Int(r2 * 18))
                    albedoBytes[idx + 0] = fl / 2
                    albedoBytes[idx + 1] = UInt8(Double(fl) * 0.7)
                    albedoBytes[idx + 2] = fl
                    albedoBytes[idx + 3] = 255
                } else {
                    albedoBytes[idx + 0] = 2
                    albedoBytes[idx + 1] = 3
                    albedoBytes[idx + 2] = 6
                    albedoBytes[idx + 3] = 255
                }

                // Organic subtle clearcoat roughness variation (0.08 .. 0.16)
                let wave = 0.5 + 0.5 * sin(Double(x) * 0.045) * cos(Double(y) * 0.045)
                let rVal = UInt8(max(16, min(48, Int((0.085 + wave * 0.032 + (isMicroFlake ? -0.03 : r3 * 0.025)) * 255.0))))
                roughBytes[idx + 0] = rVal
                roughBytes[idx + 1] = rVal
                roughBytes[idx + 2] = rVal
                roughBytes[idx + 3] = 255

                // Subtle metallic flake normal perturbation (gives real car-paint sparkle when turning!)
                let nx = isMicroFlake ? (r2 - 0.5) * 0.45 : (r2 - 0.5) * 0.06
                let ny = isMicroFlake ? (r3 - 0.5) * 0.45 : (r3 - 0.5) * 0.06
                normalBytes[idx + 0] = UInt8(max(0, min(255, Int((nx * 0.5 + 0.5) * 255.0))))
                normalBytes[idx + 1] = UInt8(max(0, min(255, Int((ny * 0.5 + 0.5) * 255.0))))
                normalBytes[idx + 2] = 250
                normalBytes[idx + 3] = 255
            }
        }

        func makeImg(_ bytes: inout [UInt8]) -> CGImage? {
            let provider = CGDataProvider(data: Data(bytes) as CFData)!
            return CGImage(
                width: s, height: s, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s * 4,
                space: ledColorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
            )
        }
        return (makeImg(&albedoBytes), makeImg(&roughBytes), makeImg(&normalBytes))
    }

    /// Tactile Satin Carbon-Fiber / Anodized Micro-Weave PBR set for Jaw Armor, Stealth Cheeks & Ear Drums
    private func makeCarbonAnodizedMaps() -> (albedo: CGImage?, rough: CGImage?, normal: CGImage?) {
        let s = 256
        var albedoBytes = [UInt8](repeating: 0, count: s * s * 4)
        var roughBytes  = [UInt8](repeating: 0, count: s * s * 4)
        var normalBytes = [UInt8](repeating: 0, count: s * s * 4)

        var seed: UInt64 = 0xCA4B_04F1_BE22_1107
        @inline(__always) func rand() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }

        // Crisp 2x2 diagonal twill carbon micro-weave + fine anodized grain
        let cell = 8
        for y in 0..<s {
            for x in 0..<s {
                let idx = (y * s + x) * 4
                let gx = (x / cell)
                let gy = (y / cell)
                let lx = Double(x % cell) / Double(cell)
                let ly = Double(y % cell) / Double(cell)
                let twill = ((gx + gy) % 4) < 2 // 2x2 twill pattern
                let fiber = twill ? sin(lx * .pi) : sin(ly * .pi)
                let grain = (rand() - 0.5) * 0.08

                let baseLum = 0.012 + (twill ? 0.010 : 0.002) * fiber + grain * 0.02
                albedoBytes[idx + 0] = UInt8(max(2, min(40, Int(baseLum * 255.0 * 0.72))))
                albedoBytes[idx + 1] = UInt8(max(3, min(48, Int(baseLum * 255.0 * 0.88))))
                albedoBytes[idx + 2] = UInt8(max(4, min(60, Int(baseLum * 255.0 * 1.15))))
                albedoBytes[idx + 3] = 255

                // Anisotropic-feel alternating roughness between warp & weft threads!
                let rough = (twill ? 0.18 : 0.30) + (1.0 - fiber) * 0.09 + grain
                let rU8 = UInt8(max(28, min(145, Int(rough * 255.0))))
                roughBytes[idx + 0] = rU8
                roughBytes[idx + 1] = rU8
                roughBytes[idx + 2] = rU8
                roughBytes[idx + 3] = 255

                // Crisp micro-weave normal slope
                let slopeX = twill ? cos(lx * .pi) * 0.32 : grain * 0.5
                let slopeY = twill ? grain * 0.5 : cos(ly * .pi) * 0.32
                normalBytes[idx + 0] = UInt8(max(0, min(255, Int((slopeX * 0.5 + 0.5) * 255.0))))
                normalBytes[idx + 1] = UInt8(max(0, min(255, Int((slopeY * 0.5 + 0.5) * 255.0))))
                normalBytes[idx + 2] = 242
                normalBytes[idx + 3] = 255
            }
        }

        func makeImg(_ bytes: inout [UInt8]) -> CGImage? {
            let provider = CGDataProvider(data: Data(bytes) as CFData)!
            return CGImage(
                width: s, height: s, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s * 4,
                space: ledColorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
            )
        }
        return (makeImg(&albedoBytes), makeImg(&roughBytes), makeImg(&normalBytes))
    }

    /// Fine linear brushed titanium normal + roughness map for machined bezels & ear housings
    private func makeBrushedMetalMaps() -> (rough: CGImage?, normal: CGImage?) {
        let s = 256
        var roughBytes  = [UInt8](repeating: 0, count: s * s * 4)
        var normalBytes = [UInt8](repeating: 0, count: s * s * 4)
        var seed: UInt64 = 0xB405_4ED0_1234_99AA
        @inline(__always) func rand() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }

        var rowNoise = [Double](repeating: 0, count: s)
        for y in 0..<s { rowNoise[y] = rand() }

        for y in 0..<s {
            let streak = rowNoise[y]
            let prevStreak = rowNoise[(y + s - 1) % s]
            let dy = (streak - prevStreak) * 0.45
            for x in 0..<s {
                let idx = (y * s + x) * 4
                let fine = (rand() - 0.5) * 0.06
                let r = 0.16 + streak * 0.14 + fine
                let rU8 = UInt8(max(25, min(115, Int(r * 255.0))))
                roughBytes[idx + 0] = rU8; roughBytes[idx + 1] = rU8; roughBytes[idx + 2] = rU8; roughBytes[idx + 3] = 255
                normalBytes[idx + 0] = UInt8(max(0, min(255, Int((fine * 0.5 + 0.5) * 255.0))))
                normalBytes[idx + 1] = UInt8(max(0, min(255, Int((dy * 0.5 + 0.5) * 255.0))))
                normalBytes[idx + 2] = 248
                normalBytes[idx + 3] = 255
            }
        }
        func makeImg(_ bytes: inout [UInt8]) -> CGImage? {
            let provider = CGDataProvider(data: Data(bytes) as CFData)!
            return CGImage(
                width: s, height: s, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s * 4,
                space: ledColorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
            )
        }
        return (makeImg(&roughBytes), makeImg(&normalBytes))
    }

    private func configureTiled(_ prop: SCNMaterialProperty, image: CGImage?, repeatScale: CGFloat, intensity: CGFloat = 1.0) {
        guard let img = image else { return }
        prop.contents = img
        prop.wrapS = .repeat
        prop.wrapT = .repeat
        prop.contentsTransform = SCNMatrix4MakeScale(repeatScale, repeatScale, 1.0)
        prop.intensity = intensity
    }

    /// Tiny 256x1 linear grayscale ramp used via mappingChannel=1 to feed per-vertex raytraced AO
    /// directly into SceneKit's native PBR _surface.ambientOcclusion (100% shader-safe!)
    private func makeAOLookupRamp() -> CGImage? {
        let w = 256
        var bytes = [UInt8](repeating: 0, count: w * 4)
        for x in 0..<w {
            let t = Double(x) / 255.0
            let shaped = pow(max(0.05, t), 1.45)
            let v = UInt8(max(0, min(255, Int(shaped * 255.0))))
            bytes[x * 4 + 0] = v
            bytes[x * 4 + 1] = v
            bytes[x * 4 + 2] = v
            bytes[x * 4 + 3] = 255
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(
            width: w, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: ledColorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// Silky multi-strand Chestnut-Brunette Hair PBR set (Albedo + Roughness + Fine Longitudinal Normal)
    /// UV.x = across hair ribbon width (fine strand streaks), UV.y = root (0) -> sunlit warm tips (1)
    private func makeHairStrandMaps() -> (albedo: CGImage?, rough: CGImage?, normal: CGImage?) {
        let s = 512
        var albedoBytes = [UInt8](repeating: 0, count: s * s * 4)
        var roughBytes  = [UInt8](repeating: 0, count: s * s * 4)
        var normalBytes = [UInt8](repeating: 0, count: s * s * 4)

        var seed: UInt64 = 0x4A18_C4E5_7407_8821
        @inline(__always) func rand() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }

        // Precompute fine vertical hair-fiber profiles across X (u) so each ribbon breaks into dozens of silky strands!
        var strandHue = [Double](repeating: 0, count: s)
        var strandGroove = [Double](repeating: 0, count: s)
        var strandRough = [Double](repeating: 0, count: s)
        for x in 0..<s {
            // Mix coarse lock variation + fine individual fiber grooves
            let coarse = sin(Double(x) * 0.14) * 0.5 + 0.5
            let fine   = sin(Double(x) * 1.15 + rand() * 0.35) * 0.5 + 0.5
            let micro  = rand()
            strandHue[x]    = 0.25 * coarse + 0.45 * fine + 0.30 * micro
            strandGroove[x] = sin(Double(x) * 1.35) * 0.6 + (micro - 0.5) * 0.4
            strandRough[x]  = 0.24 + 0.16 * (1.0 - fine) + (micro - 0.5) * 0.06
        }

        for y in 0..<s {
            let v = Double(y) / Double(s - 1) // 0 = dark rich root, 1 = warmer sunlit chestnut-caramel tip
            let rootToTip = 0.52 + 0.72 * pow(v, 0.85)
            for x in 0..<s {
                let idx = (y * s + x) * 4
                let sh = strandHue[x]
                // Rich chestnut-brunette palette with warm honey-auburn highlights (never flat mud!)
                let wave = 0.92 + 0.08 * sin(Double(y) * 0.06 + Double(x) * 0.04)
                let baseR = (0.12 + 0.34 * sh) * rootToTip * wave
                let baseG = (0.05 + 0.17 * sh) * rootToTip * wave
                let baseB = (0.025 + 0.085 * sh) * rootToTip * wave

                albedoBytes[idx + 0] = UInt8(max(0, min(255, Int(baseR * 255.0))))
                albedoBytes[idx + 1] = UInt8(max(0, min(255, Int(baseG * 255.0))))
                albedoBytes[idx + 2] = UInt8(max(0, min(255, Int(baseB * 255.0))))
                albedoBytes[idx + 3] = 255

                let rU8 = UInt8(max(42, min(140, Int(strandRough[x] * 255.0))))
                roughBytes[idx + 0] = rU8; roughBytes[idx + 1] = rU8; roughBytes[idx + 2] = rU8; roughBytes[idx + 3] = 255

                // Crisp longitudinal fiber normal slope across X
                let nx = (strandGroove[x] - strandGroove[(x + s - 1) % s]) * 0.55
                let ny = sin(Double(y) * 0.08) * 0.04
                normalBytes[idx + 0] = UInt8(max(0, min(255, Int((nx * 0.5 + 0.5) * 255.0))))
                normalBytes[idx + 1] = UInt8(max(0, min(255, Int((ny * 0.5 + 0.5) * 255.0))))
                normalBytes[idx + 2] = 240
                normalBytes[idx + 3] = 255
            }
        }

        func makeImg(_ bytes: inout [UInt8]) -> CGImage? {
            let provider = CGDataProvider(data: Data(bytes) as CFData)!
            return CGImage(
                width: s, height: s, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s * 4,
                space: ledColorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
            )
        }
        return (makeImg(&albedoBytes), makeImg(&roughBytes), makeImg(&normalBytes))
    }

    // MARK: - Load H3D3 Binary Mesh (DJ, Singer, Poupou DJ, or Pop, with Baked Raytraced Vertex AO!)
    private func loadHelmetMesh(model: String) {
        let targetModel: String
        let resourceName: String
        if model == "singer" {
            targetModel = "singer"
            resourceName = "SingerHelmet3D"
        } else if model == "poupou" {
            targetModel = "poupou"
            resourceName = "PoupouHelmet3D"
        } else if model == "pop" {
            targetModel = "pop"
            resourceName = "PopHelmet3D"
        } else {
            targetModel = "dj"
            resourceName = "Helmet3D"
        }
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "bin") ?? Bundle.main.url(forResource: "Helmet3D", withExtension: "bin"),
              let data = try? Data(contentsOf: url),
              data.starts(with: Data("H3D3".utf8)) else {
            return
        }

        // Clear any previously loaded helmet geometry cleanly
        for child in helmetNode.childNodes {
            child.removeFromParentNode()
        }
        visorLedMaterial = nil
        visorGlassMaterial = nil
        earRingMaterial = nil
        hairMaterials.removeAll()
        crownMaterials.removeAll()
        poupouHairMaterials.removeAll()
        popHairMaterials.removeAll()
        flavorMorphStart = nil
        flavorMorphTarget = nil
        flavorMorphCurrent = nil
        flavorMorphProgress = 1.0
        lastRequestedFlavorID = ""
        lastUniformThemeMix = -1.0
        lastCrownGain = -1.0
        lastRingGain = -1.0
        lastRingTemp = -1.0
        lastRingRed = -1.0
        lastLedGain = -1.0
        lastGlassReflGain = -1.0
        lastLedModel = ""
        isResting = false
        earShockwaves.removeAll()
        hairNode = nil
        loadedModel = targetModel
        let isPinkModel = (targetModel == "singer" || targetModel == "pop")
        if targetModel == "singer" {
            earPosX = 1.1306; earPosY = 0.0945; earPosZ = -0.0917; earRingRadius = 0.327; earTiltY = 0.27
        } else if targetModel == "poupou" {
            earPosX = 1.0795; earPosY = -0.4295; earPosZ = 0.0571; earRingRadius = 0.294; earTiltY = 0.28
        } else if targetModel == "pop" {
            earPosX = 1.0795; earPosY = -0.1449; earPosZ = 0.0571; earRingRadius = 0.294; earTiltY = 0.28
        } else {
            earPosX = 1.1373; earPosY = 0.0700; earPosZ = -0.0958; earRingRadius = 0.340; earTiltY = 0.30
        }

        if Self.sharedFlakeMaps == nil { Self.sharedFlakeMaps = makeObsidianFlakeMaps() }
        if Self.sharedCarbonMaps == nil { Self.sharedCarbonMaps = makeCarbonAnodizedMaps() }
        if Self.sharedMetalMaps == nil { Self.sharedMetalMaps = makeBrushedMetalMaps() }
        if Self.sharedAORamp == nil { Self.sharedAORamp = makeAOLookupRamp() }
        if targetModel == "singer" && Self.sharedHairMaps == nil { Self.sharedHairMaps = makeHairStrandMaps() }

        let flakeMaps  = Self.sharedFlakeMaps!
        let carbonMaps = Self.sharedCarbonMaps!
        let metalMaps  = Self.sharedMetalMaps!
        let hairMaps: (albedo: CGImage?, rough: CGImage?, normal: CGImage?) = (targetModel == "singer") ? (Self.sharedHairMaps ?? (nil, nil, nil)) : (nil, nil, nil)
        let aoRamp     = Self.sharedAORamp

        // Child hair pivot node for silky 2-link spring-pendulum sway on Singer & Pop high ponytails!
        if targetModel == "singer" {
            let hn = SCNNode()
            hn.name = "SingerHairRoot"
            hn.pivot = SCNMatrix4MakeTranslation(0, 1.150, -0.546)
            hn.position = SCNVector3(0, 1.150, -0.546)
            helmetNode.addChildNode(hn)
            hairNode = hn
        } else if targetModel == "pop" {
            let hn = SCNNode()
            hn.name = "PopHairRoot"
            // Exact Blender 'Queue haute • balancier' pivot transformed to SceneKit space!
            hn.pivot = SCNMatrix4MakeTranslation(0.1248, 0.6936, -0.6448)
            hn.position = SCNVector3(0.1248, 0.6936, -0.6448)
            helmetNode.addChildNode(hn)
            hairNode = hn
        }

        func attachVertexAO(_ m: SCNMaterial, intensity: CGFloat = 1.0) {
            guard let ramp = aoRamp else { return }
            m.ambientOcclusion.contents = ramp
            m.ambientOcclusion.mappingChannel = 1
            m.ambientOcclusion.wrapS = .clamp
            m.ambientOcclusion.wrapT = .clamp
            m.ambientOcclusion.intensity = intensity
        }

        func linearColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
            NSColor(cgColor: CGColor(colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, components: [r, g, b, 1])!)!
        }

        // Parse and cache read-only vertex/index SCNGeometrySource buffers ONCE per character (shared across monitors!)
        let cachedParts: [CachedH3D3Part]
        if let existing = Self.sharedMeshCache[targetModel] {
            cachedParts = existing
        } else {
            var parsed: [CachedH3D3Part] = []
            var i = 4
            func readU32() -> Int {
                defer { i += 4 }
                return Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i, as: UInt32.self) })
            }
            func readF32() -> CGFloat {
                CGFloat(Float(bitPattern: UInt32(readU32())))
            }
            while i + 32 <= data.count {
                let numVerts = readU32()
                let numTris  = readU32()
                let matID    = readU32()
                let r = readF32(), g = readF32(), b = readF32()
                let metal = readF32(), rough = readF32()

                let vertBytes = numVerts * 36 // pos3 + nrm3 + uv2 + ao1 = 9 floats = 36 bytes
                let idxBytes  = numTris * 12
                if i + vertBytes + idxBytes > data.count { break }

                let vData = data.subdata(in: i ..< i + vertBytes); i += vertBytes
                let iData = data.subdata(in: i ..< i + idxBytes);  i += idxBytes

                // Pack per-vertex raytraced AO into UV channel 1 (u = ao, v = 0.5) for native SceneKit PBR ambientOcclusion!
                var aoUV = [Float](repeating: 0.5, count: numVerts * 2)
                vData.withUnsafeBytes { raw in
                    let floats = raw.bindMemory(to: Float.self)
                    for v in 0..<numVerts {
                        aoUV[v * 2 + 0] = floats[v * 9 + 8]
                        aoUV[v * 2 + 1] = 0.5
                    }
                }
                let aoUVData = aoUV.withUnsafeBytes { Data($0) }

                let posSrc = SCNGeometrySource(
                    data: vData, semantic: .vertex, vectorCount: numVerts,
                    usesFloatComponents: true, componentsPerVector: 3,
                    bytesPerComponent: 4, dataOffset: 0, dataStride: 36
                )
                let nrmSrc = SCNGeometrySource(
                    data: vData, semantic: .normal, vectorCount: numVerts,
                    usesFloatComponents: true, componentsPerVector: 3,
                    bytesPerComponent: 4, dataOffset: 12, dataStride: 36
                )
                let uv0Src = SCNGeometrySource(
                    data: vData, semantic: .texcoord, vectorCount: numVerts,
                    usesFloatComponents: true, componentsPerVector: 2,
                    bytesPerComponent: 4, dataOffset: 24, dataStride: 36
                )
                let uv1Src = SCNGeometrySource(
                    data: aoUVData, semantic: .texcoord, vectorCount: numVerts,
                    usesFloatComponents: true, componentsPerVector: 2,
                    bytesPerComponent: 4, dataOffset: 0, dataStride: 8
                )
                let elem = SCNGeometryElement(
                    data: iData, primitiveType: .triangles,
                    primitiveCount: numTris, bytesPerIndex: 4
                )
                parsed.append(CachedH3D3Part(matID: matID, r: r, g: g, b: b, metal: metal, rough: rough,
                                             sources: [posSrc, nrmSrc, uv0Src, uv1Src], element: elem))
            }
            Self.sharedMeshCache[targetModel] = parsed
            cachedParts = parsed
        }

        for part in cachedParts {
            let matID = part.matID
            let r = part.r, g = part.g, b = part.b
            let metal = part.metal, rough = part.rough
            let geo = SCNGeometry(sources: part.sources, elements: [part.element])
            let m = SCNMaterial()
            // Hardware backface culling on ~95% of triangles (all outward-wound closed shells); keep double-sided only for hair ribbons & inner ear backing
            m.isDoubleSided = (matID == 18) || ((targetModel == "poupou" || targetModel == "pop") && matID == 2)
            m.lightingModel = .physicallyBased

            if matID == 99 {
                // RECESSED CURVED LED MATRIX (2.05 mm BEHIND outer smoked glass!)
                m.lightingModel = .constant
                m.diffuse.contents = ledTexture ?? NSColor.black
                m.diffuse.mipFilter = .none
                m.diffuse.minificationFilter = .linear
                m.diffuse.magnificationFilter = .linear
                m.blendMode = .add
                m.writesToDepthBuffer = false
                m.readsFromDepthBuffer = true
                m.shaderModifiers = [
                    .fragment: """
                    uniform float u_ledGain;
                    _output.color.rgb *= u_ledGain;
                    """
                ]
                m.setValue(NSNumber(value: 7.4), forKey: "u_ledGain")
                visorLedMaterial = m
                let node = SCNNode(geometry: geo)
                node.renderingOrder = 6
                geo.materials = [m]
                helmetNode.addChildNode(node)
                continue
            } else if matID == 98 {
                // OUTER CURVED FRESNEL SMOKED VISOR GLASS (2.05 mm IN FRONT of recessed LEDs!)
                m.lightingModel = .physicallyBased
                m.diffuse.contents = NSColor.black
                m.metalness.contents = 0.0
                m.roughness.contents = 0.032
                m.clearCoat.contents = 1.0
                m.clearCoatRoughness.contents = 0.024
                m.emission.contents = reflTexture ?? NSColor.black
                m.emission.mipFilter = .none
                m.emission.minificationFilter = .linear
                m.emission.magnificationFilter = .linear
                attachVertexAO(m, intensity: 1.0)
                m.blendMode = .add
                m.writesToDepthBuffer = false
                m.readsFromDepthBuffer = true
                m.shaderModifiers = [
                    .fragment: """
                    uniform float u_glassReflGain;
                    float3 N = normalize(_surface.normal);
                    float3 V = normalize(_surface.view);
                    float ndv = clamp(dot(N, V), 0.0, 1.0);
                    float fresnel = 0.025 + 0.975 * pow(1.0 - ndv, 3.6);
                    float ao = _surface.ambientOcclusion;
                    float3 studioSpec = max(_output.color.rgb - float3(0.008, 0.010, 0.014), float3(0.0)) * (0.18 + 0.85 * fresnel) * ao;
                    float3 ledGlassReflection = _surface.emission.rgb * (0.62 + 1.25 * fresnel) * u_glassReflGain;
                    _output.color.rgb = studioSpec + ledGlassReflection;
                    _output.color.a = 1.0;
                    """
                ]
                m.setValue(NSNumber(value: 1.55), forKey: "u_glassReflGain")
                visorGlassMaterial = m
                let node = SCNNode(geometry: geo)
                node.categoryBitMask = 2
                node.renderingOrder = 14
                geo.materials = [m]
                helmetNode.addChildNode(node)
                continue
            } else if matID == 15 {
                // Recessed headphone LED ear rings (branchless GPU-driven HDR: DJ/Poupou Cyan | Singer/Pop Rose-Magenta | Red Sanction!)
                m.lightingModel = .constant
                m.diffuse.contents = NSColor.black
                let defaultBaseVec = isPinkModel ? SCNVector3(2.25, 0.00, 0.92) : SCNVector3(0.00, 1.15, 2.25)
                let defaultHotVec  = isPinkModel ? SCNVector3(3.60, 0.06, 1.65) : SCNVector3(0.06, 2.35, 3.60)
                m.shaderModifiers = [
                    .fragment: """
                    uniform float u_ringGain;
                    uniform float u_ringTemp;
                    uniform float u_ringRed;
                    uniform vec3 u_sigBase;
                    uniform vec3 u_sigHot;
                    float3 redBase = float3(3.4, 0.14, 0.08);
                    float3 redHot  = float3(6.6, 2.2, 1.4);
                    float3 baseCol = mix(u_sigBase, redBase, clamp(u_ringRed, 0.0, 1.0));
                    float3 hotCol  = mix(u_sigHot,  redHot,  clamp(u_ringRed, 0.0, 1.0));
                    _output.color.rgb = mix(baseCol, hotCol, clamp(u_ringTemp, 0.0, 1.0)) * u_ringGain;
                    """
                ]
                m.setValue(NSNumber(value: Float(1.0)), forKey: "u_ringGain")
                m.setValue(NSNumber(value: Float(0.2)), forKey: "u_ringTemp")
                m.setValue(NSNumber(value: Float(0.0)), forKey: "u_ringRed")
                m.setValue(NSValue(scnVector3: defaultBaseVec), forKey: "u_sigBase")
                m.setValue(NSValue(scnVector3: defaultHotVec), forKey: "u_sigHot")
                earRingMaterial = m
            } else if matID == 18 {
                // AAA VOLUMETRIC STYLIZED PONYTAIL:
                // 1) Real GPU Vertex-Shader Cantilever Spring-Whip Physics (root locked at UV.y=0, lower waves flex & whip!)
                // 2) Real PBR Studio.hdr Clearcoat Reflections + Anisotropic Silk Sheen + 18-ray BVH AO!
                configureTiled(m.diffuse, image: hairMaps.albedo, repeatScale: 1.0)
                configureTiled(m.roughness, image: hairMaps.rough, repeatScale: 1.0)
                configureTiled(m.normal, image: hairMaps.normal, repeatScale: 1.0, intensity: 0.30)
                attachVertexAO(m, intensity: 1.0)
                m.lightingModel = .physicallyBased
                m.metalness.contents = 0.22
                m.clearCoat.contents = 0.82
                m.clearCoatRoughness.contents = 0.13
                m.isDoubleSided = false
                m.shaderModifiers = [
                    .geometry: """
                    uniform float u_hairBendX;
                    uniform float u_hairBendY;
                    uniform float u_hairWhipX;
                    uniform float u_hairWhipY;
                    uniform float u_hairTime;
                    uniform float u_hairBass;

                    // Root-to-tip UV.y (0.0 = anchored rigidly inside rose scrunchie, 1.0 = free lower curled wave!)
                    float s = clamp(_geometry.texcoords[0].y, 0.0, 1.0);
                    float w1 = s * s;           // Quadratic cantilever flex along mid-to-lower shaft
                    float w2 = s * s * s;       // Cubic secondary whip along lower wave tail

                    // Silky continuous travelling air wave + low-pass bass swell (C1-smooth, zero high-freq jitter!)
                    float waveAmp = 0.038 + u_hairBass * 0.052;
                    float rippleX = sin(u_hairTime - s * 4.2) * waveAmp * w1;
                    float rippleZ = cos(u_hairTime * 0.82 - s * 3.8) * (waveAmp * 0.62) * w1;
                    float softLift = sin(u_hairTime * 1.15 - s * 3.4) * (u_hairBass * 0.026) * w2;

                    float dx = u_hairBendX * w1 + u_hairWhipX * w2 + rippleX;
                    float dy = u_hairBendY * w1 + u_hairWhipY * w2 + softLift;
                    // Gentle arc-length conservation pull-in on Z so strong lateral swings never stretch awkwardly!
                    float dz = rippleZ - min(0.24, (dx * dx) * 0.16) * w1;

                    _geometry.position.x += dx;
                    _geometry.position.y += dy;
                    _geometry.position.z += dz;
                    """,
                    .fragment: """
                    float ao   = _surface.ambientOcclusion;
                    float vTip = clamp(_surface.diffuseTexcoord.y, 0.0, 1.0);
                    float3 N   = normalize(_surface.normal);
                    float3 V   = normalize(_surface.view);

                    // Clean analytical hair flow tangent T (ZERO dfdx/dfdy artifacts!)
                    float3 flowDir = normalize(float3(0.22, -0.94, -0.26));
                    float3 T = normalize(flowDir - N * dot(flowDir, N));

                    // Silky brushed-hair fiber streaks from procedural 512x512 map
                    float3 texCol = _surface.diffuse.rgb;
                    float streak  = clamp((texCol.r - 0.12) * 2.2, 0.0, 1.0);

                    // Real Studio.hdr PBR reflection pass (carries live cyan/magenta studio softboxes gliding across flutes!)
                    float3 pbrRefl = max(_output.color.rgb - float3(0.002), float3(0.0)) * (0.48 + 0.52 * streak);

                    // Deep moody obsidian-espresso dark-brunette base + glossy anisotropic silk highlight band!
                    float tipWarmth = 0.55 + 0.45 * pow(vTip, 1.15);
                    float3 baseCol  = mix(float3(0.008, 0.004, 0.004), float3(0.036, 0.017, 0.011), 0.25 + 0.75 * streak) * tipWarmth;

                    float3 L1 = normalize(float3(-0.78,  0.34,  0.52));
                    float3 C1 = float3(0.18, 0.62, 1.00) * 0.48;
                    float3 L2 = normalize(float3( 0.78,  0.34,  0.52));
                    float3 C2 = float3(0.95, 0.24, 0.62) * 0.52;
                    float3 L3 = normalize(float3( 0.10,  0.88,  0.46));
                    float3 C3 = float3(0.95, 0.72, 0.52) * 0.65;

                    float3 silkSpec = baseCol * 0.20;
                    float3 Ls[3] = { L1, L2, L3 };
                    float3 Cs[3] = { C1, C2, C3 };
                    for (int li = 0; li < 3; ++li) {
                        float3 L = Ls[li];
                        float3 H = normalize(L + V);
                        float diff = pow(clamp(dot(N, L) * 0.55 + 0.45, 0.0, 1.0), 1.80);
                        float3 T1 = normalize(T + N * (-0.11 + 0.10 * streak));
                        float dotTH1 = clamp(dot(T1, H), -1.0, 1.0);
                        float sinTH1 = sqrt(max(0.0, 1.0 - dotTH1 * dotTH1));
                        float angelRing = pow(sinTH1, 72.0) * (0.26 + 0.50 * streak) * smoothstep(0.04, 0.20, vTip);
                        float3 T2 = normalize(T + N * (0.14 - 0.06 * streak));
                        float dotTH2 = clamp(dot(T2, H), -1.0, 1.0);
                        float sinTH2 = sqrt(max(0.0, 1.0 - dotTH2 * dotTH2));
                        float warmSheen = pow(sinTH2, 22.0) * 0.24;

                        silkSpec += Cs[li] * (baseCol * diff * 0.85 + float3(0.20, 0.095, 0.05) * warmSheen + float3(0.86, 0.72, 0.66) * angelRing);
                    }

                    // Crisp backlit studio rim separating dark hair cleanly from black
                    float ndv = clamp(dot(N, V), 0.0, 1.0);
                    float rim = pow(1.0 - ndv, 3.0);
                    float3 rimCol = mix(float3(0.16, 0.52, 0.95), float3(0.92, 0.22, 0.56), clamp(N.x * 0.5 + 0.5, 0.0, 1.0));

                    float aoShade = 0.08 + 0.92 * pow(ao, 1.45);
                    float3 finalCol = (pbrRefl * 0.88 + silkSpec + rimCol * rim * 0.36 * (0.25 + 0.75 * ao)) * aoShade;
                    _output.color.rgb = min(finalCol, float3(1.15));
                    """
                ]
                m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairBendX")
                m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairBendY")
                m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairWhipX")
                m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairWhipY")
                m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairTime")
                m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairBass")
                hairMaterials.append(m)
            } else if matID == 19 {
                // Deep dark-chestnut interior volume core inside ponytail
                m.diffuse.contents = NSColor(srgbRed: 0.032, green: 0.014, blue: 0.008, alpha: 1.0)
                m.metalness.contents = 0.0
                m.roughness.contents = 0.82
                m.clearCoat.contents = 0.0
                attachVertexAO(m, intensity: 1.0)
                m.shaderModifiers = [.fragment: "_output.color.rgb *= (0.18 + 0.82 * _surface.ambientOcclusion);"]
            } else if matID == 20 {
                // Poupou DJ: Soft matte designer-figurine peach skin with subtle warm studio wrap & raytraced hairline AO
                m.diffuse.contents = linearColor(0.96, 0.43, 0.16)
                m.metalness.contents = 0.0
                m.roughness.contents = 0.54
                m.clearCoat.contents = 0.0
                attachVertexAO(m, intensity: 1.0)
                m.shaderModifiers = [
                    .fragment: """
                    float ao = _surface.ambientOcclusion;
                    float3 N = normalize(_surface.normal);
                    float3 V = normalize(_surface.view);
                    float ndv = clamp(dot(N, V), 0.0, 1.0);
                    float3 Lkey = normalize(float3(-0.35, 0.65, 0.72));
                    float wrap = clamp((dot(N, Lkey) + 0.55) / 1.55, 0.0, 1.0);
                    float3 warmSkin = float3(0.94, 0.43, 0.17) * (0.28 + 0.72 * wrap) * (0.85 + 0.15 * ndv);
                    _output.color.rgb = (_output.color.rgb * 0.42 + warmSkin * 0.52) * (0.24 + 0.76 * pow(ao, 1.25));
                    """
                ]
            } else if matID == 21 || matID == 22 || matID == 23 {
                // Poupou DJ: Exact 5-stop Sugar Pop Run Vinyl Hair Gradient (laque=1.00, lumière=1.20, ombre=0.60)
                // Driven live by GPU color-stop uniforms (zero extra meshes or VRAM for all 10 flavors!)
                let gainStr = (matID == 22) ? "1.20" : ((matID == 23) ? "0.60" : "1.00")
                let defFlavor = SugarPopFlavor.find("glacier", forModel: "poupou")
                m.diffuse.contents = linearColor(0.01, 0.45, 0.85)
                m.metalness.contents = 0.14
                m.roughness.contents = 0.24
                m.clearCoat.contents = 0.72
                m.clearCoatRoughness.contents = 0.13
                attachVertexAO(m, intensity: 1.0)
                m.shaderModifiers = [
                    .surface: """
                    uniform vec3 u_c0;
                    uniform vec3 u_c1;
                    uniform vec3 u_c2;
                    uniform vec3 u_c3;
                    uniform vec3 u_c4;
                    #pragma body
                    float t = clamp(_surface.diffuseTexcoord.y, 0.0, 1.0);
                    float3 gCol = (t < 0.28) ? mix(u_c0, u_c1, t / 0.28)
                                : (t < 0.59) ? mix(u_c1, u_c2, (t - 0.28) / 0.31)
                                : (t < 0.85) ? mix(u_c2, u_c3, (t - 0.59) / 0.26)
                                : mix(u_c3, u_c4, (t - 0.85) / 0.15);
                    _surface.diffuse.rgb = gCol * \(gainStr);
                    """,
                    .fragment: """
                    uniform float u_crownLight;
                    uniform vec3 u_rimCol;
                    #pragma body
                    float ao = _surface.ambientOcclusion;
                    float3 N = normalize(_surface.normal);
                    float3 V = normalize(_surface.view);
                    float ndv = clamp(dot(N, V), 0.0, 1.0);
                    float rim = pow(1.0 - ndv, 2.4);
                    float3 Ltop = normalize(float3(0.08, 0.85, 0.52));
                    float topDiff = pow(clamp(dot(N, Ltop) * 0.55 + 0.45, 0.0, 1.0), 1.4);
                    float crownGain = mix(1.0, u_crownLight, smoothstep(0.05, 0.65, N.y));
                    float3 baseTint = _surface.diffuse.rgb * (0.34 + 0.46 * topDiff);
                    float3 flavorRim = u_rimCol * rim * 0.34;
                    float aoShade = 0.18 + 0.82 * pow(ao, 1.35);
                    _output.color.rgb = min((_output.color.rgb * 0.78 + baseTint + flavorRim) * aoShade * crownGain, float3(1.55));
                    """
                ]
                m.setValue(NSNumber(value: 1.0), forKey: "u_crownLight")
                m.setValue(NSValue(scnVector3: defFlavor.c0), forKey: "u_c0")
                m.setValue(NSValue(scnVector3: defFlavor.c1), forKey: "u_c1")
                m.setValue(NSValue(scnVector3: defFlavor.c2), forKey: "u_c2")
                m.setValue(NSValue(scnVector3: defFlavor.c3), forKey: "u_c3")
                m.setValue(NSValue(scnVector3: defFlavor.c4), forKey: "u_c4")
                m.setValue(NSValue(scnVector3: defFlavor.rim), forKey: "u_rimCol")
                crownMaterials.append(m)
                poupouHairMaterials.append(m)
            } else if matID == 24 || matID == 25 {
                // Pop 11: Sculpted glossy vinyl hair with live GPU flavor recoloring (preserves subtle lock depth contrast!)
                // matID=24 = static crown + elastic bands; matID=25 = dynamic high ponytail curls with GPU spring-whip physics!
                let defFlavor = SugarPopFlavor.find("framboise", forModel: "pop")
                let origLum = 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
                let shadeTier = max(0.08, min(0.96, (origLum - 0.03) / 0.19))
                let tierStr = String(format: "%.3f", shadeTier)
                m.diffuse.contents = linearColor(r, g, b)
                m.metalness.contents = max(0.08, metal)
                m.roughness.contents = max(0.22, min(0.32, rough))
                m.clearCoat.contents = 0.72
                m.clearCoatRoughness.contents = 0.14
                attachVertexAO(m, intensity: 1.0)
                let surfMod = """
                uniform float u_useOrig;
                uniform vec3 u_c0;
                uniform vec3 u_c1;
                uniform vec3 u_c2;
                uniform vec3 u_c3;
                uniform vec3 u_c4;
                #pragma body
                if (u_useOrig < 0.5) {
                    float t = clamp(\(tierStr) + (_surface.normal.y * 0.14), 0.05, 0.98);
                    float3 gCol = (t < 0.25) ? mix(u_c0, u_c1, t / 0.25)
                                : (t < 0.55) ? mix(u_c1, u_c2, (t - 0.25) / 0.30)
                                : (t < 0.82) ? mix(u_c2, u_c3, (t - 0.55) / 0.27)
                                : mix(u_c3, u_c4, (t - 0.82) / 0.18);
                    _surface.diffuse.rgb = gCol;
                }
                """
                let fragMod = """
                uniform float u_crownLight;
                uniform vec3 u_rimCol;
                #pragma body
                float ao = _surface.ambientOcclusion;
                float3 N = normalize(_surface.normal);
                float3 V = normalize(_surface.view);
                float ndv = clamp(dot(N, V), 0.0, 1.0);
                float rim = pow(1.0 - ndv, 2.4);
                float3 Ltop = normalize(float3(0.10, 0.85, 0.52));
                float topDiff = pow(clamp(dot(N, Ltop) * 0.55 + 0.45, 0.0, 1.0), 1.35);
                float crownGain = mix(1.0, u_crownLight, smoothstep(0.05, 0.65, N.y));
                float3 baseTint = _surface.diffuse.rgb * (0.36 + 0.48 * topDiff);
                float3 flavorRim = u_rimCol * rim * 0.34;
                float aoShade = 0.18 + 0.82 * pow(ao, 1.35);
                _output.color.rgb = min((_output.color.rgb * 0.78 + baseTint + flavorRim) * aoShade * crownGain, float3(1.55));
                """
                if matID == 25 {
                    let geomMod = """
                    uniform float u_hairBendX;
                    uniform float u_hairBendY;
                    uniform float u_hairWhipX;
                    uniform float u_hairWhipY;
                    uniform float u_hairTime;
                    uniform float u_hairBass;

                    float s = clamp(_geometry.texcoords[0].y, 0.0, 1.0);
                    float w1 = s * s;
                    float w2 = s * s * s;

                    float waveAmp = 0.026 + u_hairBass * 0.036;
                    float rippleX = sin(u_hairTime - s * 3.8) * waveAmp * w1;
                    float rippleZ = cos(u_hairTime * 0.82 - s * 3.4) * (waveAmp * 0.60) * w1;
                    float softLift = sin(u_hairTime * 1.15 - s * 3.0) * (u_hairBass * 0.018) * w2;

                    float dx = u_hairBendX * 0.58 * w1 + u_hairWhipX * 0.48 * w2 + rippleX;
                    float dy = u_hairBendY * 0.52 * w1 + u_hairWhipY * 0.42 * w2 + softLift;
                    float dz = rippleZ - min(0.16, (dx * dx) * 0.14) * w1;

                    _geometry.position.x += dx;
                    _geometry.position.y += dy;
                    _geometry.position.z += dz;
                    """
                    m.shaderModifiers = [.geometry: geomMod, .surface: surfMod, .fragment: fragMod]
                    m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairBendX")
                    m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairBendY")
                    m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairWhipX")
                    m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairWhipY")
                    m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairTime")
                    m.setValue(NSNumber(value: Float(0.0)), forKey: "u_hairBass")
                    hairMaterials.append(m)
                } else {
                    m.shaderModifiers = [.surface: surfMod, .fragment: fragMod]
                }
                m.setValue(NSNumber(value: 1.0), forKey: "u_crownLight")
                m.setValue(NSNumber(value: Float(1.0)), forKey: "u_useOrig")
                m.setValue(NSValue(scnVector3: defFlavor.c0), forKey: "u_c0")
                m.setValue(NSValue(scnVector3: defFlavor.c1), forKey: "u_c1")
                m.setValue(NSValue(scnVector3: defFlavor.c2), forKey: "u_c2")
                m.setValue(NSValue(scnVector3: defFlavor.c3), forKey: "u_c3")
                m.setValue(NSValue(scnVector3: defFlavor.c4), forKey: "u_c4")
                m.setValue(NSValue(scnVector3: defFlavor.rim), forKey: "u_rimCol")
                crownMaterials.append(m)
                popHairMaterials.append(m)
            } else if matID == 11 {
                // Iconic satin rose-magenta ribbed hair-tie scrunchie perched on top of the obsidian dome!
                m.diffuse.contents = NSColor(srgbRed: 0.72, green: 0.06, blue: 0.34, alpha: 1.0)
                m.metalness.contents = 0.08
                m.roughness.contents = 0.44
                m.clearCoat.contents = 0.0
                attachVertexAO(m, intensity: 1.0)
                m.shaderModifiers = [
                    .fragment: """
                    float ao = _surface.ambientOcclusion;
                    float3 N = normalize(_surface.normal);
                    float3 V = normalize(_surface.view);
                    float ndv = clamp(dot(N, V), 0.0, 1.0);
                    float rim = pow(1.0 - ndv, 2.2);
                    float3 base = float3(0.44, 0.03, 0.21) * (0.35 + 0.65 * ndv);
                    _output.color.rgb = (_output.color.rgb * 0.42 + base + float3(0.88, 0.14, 0.50) * rim * 0.45) * (0.22 + 0.78 * ao);
                    """
                ]
            } else if matID == 1 {
                // DOME SHELL: Automotive Jet-Black Metallic Paint (deep obsidian + metallic micro-flake + raytraced AO!)
                configureTiled(m.diffuse, image: flakeMaps.albedo, repeatScale: 4.0)
                configureTiled(m.roughness, image: flakeMaps.rough, repeatScale: 4.0)
                configureTiled(m.normal, image: flakeMaps.normal, repeatScale: 5.5, intensity: 0.08)
                attachVertexAO(m, intensity: 1.0)
                m.metalness.contents = 0.52
                m.clearCoat.contents = 0.90
                m.clearCoatRoughness.contents = 0.038
                m.shaderModifiers = [
                    .fragment: """
                    uniform float u_crownLight;
                    float ao = _surface.ambientOcclusion;
                    float3 N = normalize(_surface.normal);
                    float3 V = normalize(_surface.view);
                    float3 R = reflect(-V, N);
                    float f = pow(1.0 - clamp(dot(N, V), 0.0, 1.0), 2.0);
                    float crownMask = smoothstep(-0.28, -0.76, R.z) * smoothstep(0.16, 0.58, N.y);
                    float crownGain = mix(1.0, u_crownLight, crownMask);
                    _output.color.rgb = max(_output.color.rgb - float3(0.0015, 0.002, 0.004), float3(0.0)) * (0.20 + 0.80 * ao) * (0.72 + 0.58 * f) * crownGain;
                    """
                ]
                m.setValue(NSNumber(value: 1.0), forKey: "u_crownLight")
                crownMaterials.append(m)
            } else if matID == 2 {
                // Deep pitch-black smoked backing recessed behind the visor
                m.diffuse.contents = NSColor(srgbRed: 0.0012, green: 0.0018, blue: 0.0035, alpha: 1.0)
                m.metalness.contents = 0.08
                m.roughness.contents = 0.55
                m.clearCoat.contents = 0.0
                attachVertexAO(m, intensity: 1.0)
                m.shaderModifiers = [.fragment: "_output.color.rgb = max(_output.color.rgb * 0.22 - float3(0.002, 0.002, 0.004), float3(0.0));"]
            } else if matID == 4 {
                // CNC-MACHINED SATIN ANODIZED BLACK TITANIUM (Visor Frame, Chin Prow, Ear Housing — ZERO plastic clearcoat!)
                m.diffuse.contents = linearColor(0.022, 0.027, 0.038)
                configureTiled(m.roughness, image: metalMaps.rough, repeatScale: 7.0)
                configureTiled(m.normal, image: metalMaps.normal, repeatScale: 7.0, intensity: 0.22)
                attachVertexAO(m, intensity: 1.0)
                m.metalness.contents = 0.96
                m.clearCoat.contents = 0.0
                m.shaderModifiers = [
                    .fragment: """
                    uniform float u_crownLight;
                    float3 N = normalize(_surface.normal);
                    float3 V = normalize(_surface.view);
                    float3 R = reflect(-V, N);
                    float crownMask = smoothstep(-0.28, -0.76, R.z) * smoothstep(0.16, 0.58, N.y);
                    float crownGain = mix(1.0, u_crownLight, crownMask);
                    _output.color.rgb *= (0.16 + 0.84 * _surface.ambientOcclusion) * crownGain;
                    """
                ]
                m.setValue(NSNumber(value: 1.0), forKey: "u_crownLight")
                crownMaterials.append(m)
            } else if matID == 5 {
                // RAW DRY MATTE-SATIN CARBON FIBER WEAVE (Cheeks, Side Panels, Ear Outer Drum — ZERO plastic clearcoat!)
                configureTiled(m.diffuse, image: carbonMaps.albedo, repeatScale: 13.0)
                configureTiled(m.roughness, image: carbonMaps.rough, repeatScale: 13.0)
                configureTiled(m.normal, image: carbonMaps.normal, repeatScale: 13.0, intensity: 0.36)
                attachVertexAO(m, intensity: 1.0)
                m.metalness.contents = 0.26
                m.clearCoat.contents = 0.0
                m.shaderModifiers = [
                    .surface: """
                    _surface.roughness = clamp(_surface.roughness * 1.45, 0.32, 0.68);
                    """,
                    .fragment: """
                    _output.color.rgb *= (0.14 + 0.86 * _surface.ambientOcclusion);
                    """
                ]
            } else if matID == 6 || matID == 7 {
                // RAW BRUSHED DARK GUNMETAL CHAMFERS & ACCENT EDGES (Cold milled steel/titanium — ZERO plastic clearcoat!)
                m.diffuse.contents = linearColor(r * 0.85, g * 0.88, b * 0.94)
                configureTiled(m.roughness, image: metalMaps.rough, repeatScale: 8.0)
                configureTiled(m.normal, image: metalMaps.normal, repeatScale: 8.0, intensity: 0.26)
                attachVertexAO(m, intensity: 1.0)
                m.metalness.contents = 0.98
                m.clearCoat.contents = 0.0
                m.shaderModifiers = [
                    .fragment: """
                    uniform float u_crownLight;
                    float3 N = normalize(_surface.normal);
                    float3 V = normalize(_surface.view);
                    float3 R = reflect(-V, N);
                    float crownMask = smoothstep(-0.28, -0.76, R.z) * smoothstep(0.16, 0.58, N.y);
                    float crownGain = mix(1.0, u_crownLight, crownMask);
                    _output.color.rgb *= (0.18 + 0.82 * _surface.ambientOcclusion) * crownGain;
                    """
                ]
                m.setValue(NSNumber(value: 1.0), forKey: "u_crownLight")
                crownMaterials.append(m)
            } else if matID == 8 {
                // DEAD-MATTE ELASTOMER RUBBER SEALS & GASKETS
                m.diffuse.contents = NSColor(srgbRed: 0.012, green: 0.014, blue: 0.018, alpha: 1.0)
                m.metalness.contents = 0.0
                m.roughness.contents = 0.86
                m.clearCoat.contents = 0.0
                attachVertexAO(m, intensity: 1.0)
                m.shaderModifiers = [
                    .fragment: """
                    _output.color.rgb *= (0.12 + 0.88 * _surface.ambientOcclusion);
                    """
                ]
            } else if matID == 9 {
                // Recessed velvety dead-matte acoustic center cap & vents
                m.diffuse.contents = NSColor(srgbRed: 0.002, green: 0.003, blue: 0.005, alpha: 1.0)
                m.metalness.contents = 0.0
                m.roughness.contents = 0.94
                m.clearCoat.contents = 0.0
            } else {
                m.diffuse.contents = linearColor(r * 0.5, g * 0.5, b * 0.5)
                m.metalness.contents = metal * 0.5
                m.roughness.contents = max(0.35, rough)
            }

            geo.materials = [m]
            let meshNode = SCNNode(geometry: geo)
            meshNode.categoryBitMask = 1
            if (matID == 18 || matID == 19 || matID == 25), let hn = hairNode {
                hn.addChildNode(meshNode)
            } else {
                helmetNode.addChildNode(meshNode)
            }
        }

        // Build 4-slot 3D Acoustic Ear Shockwave Pool anchored to helmetNode (auto-aligned to active helmet's ear rings!)
        // 4 slots let slow voluptuous waves overlap seamlessly even at 140 BPM!
        // Ring base sits at r=0.56 in UV space so wide voluptuous halos (softness -> 1.0) NEVER clip against plane edges!
        let shockSigVec = isPinkModel ? SCNVector3(3.15, 0.06, 1.42) : SCNVector3(0.05, 1.78, 3.35)
        let basePlaneSide = CGFloat((earRingRadius * 2.0) / 0.56)
        for _ in 0..<4 {
            let sm = SCNMaterial()
            sm.lightingModel = .constant
            sm.diffuse.contents = NSColor.black
            sm.isDoubleSided = true
            sm.blendMode = .add
            sm.writesToDepthBuffer = false
            sm.readsFromDepthBuffer = true
            sm.shaderModifiers = [
                .geometry: """
                uniform float u_waveSoft;
                uniform float u_waveProgress;
                float2 uv = _geometry.texcoords[0] * 2.0 - 1.0;
                float r2 = clamp(dot(uv, uv), 0.0, 1.0);
                // Smoothly morphs from flat laser ring (soft=0) -> billowing 3D acoustic pressure dome (soft=1)!
                float dome = (1.0 - r2) * clamp(u_waveSoft, 0.0, 1.0) * (0.22 + 0.42 * clamp(u_waveProgress, 0.0, 1.0));
                _geometry.position.z += dome;
                """,
                .fragment: """
                uniform float u_waveAlpha;
                uniform float u_waveProgress;
                uniform float u_waveRed;
                uniform float u_waveSoft;
                uniform vec3 u_waveSigCol;
                float2 uv = _surface.diffuseTexcoord * 2.0 - 1.0;
                float r = length(uv);
                float ang = atan2(uv.y, uv.x);
                float soft = clamp(u_waveSoft, 0.0, 1.0);
                float prog = clamp(u_waveProgress, 0.0, 1.0);

                // Crisp laser ring (soft=0) -> lush, velvety, voluptuous expanding 3D acoustic mist (soft=1)!
                float baseThick = mix(0.048, 0.022, prog);
                float d1 = abs(r - 0.56);

                // Crisp mode core + secondary harmonic echo ring
                float coreCrisp = exp(-(d1 * d1) / (baseThick * baseThick * 0.42));
                float haloCrisp = exp(-(d1 * d1) / (baseThick * baseThick * 4.5)) * 0.44;
                float d2 = abs(r - 0.46);
                float echoCrisp = exp(-(d2 * d2) / (baseThick * baseThick * 1.45)) * 0.30 * (1.0 - prog * 0.55);
                float crispMask = coreCrisp + haloCrisp + echoCrisp;

                // Voluptuous / diffuse mode: airy, gossamer, translucent billowing 3D acoustic silk (zero center pinch!)
                float dSoft = abs(r - (0.46 + 0.14 * prog));
                float hollowCenter = smoothstep(0.06, 0.42, r);
                float silkVeil  = exp(-(dSoft * dSoft) / (0.19 * 0.19)) * 0.56;
                float outerMist = exp(-(dSoft * dSoft) / (0.34 * 0.34)) * 0.24 * hollowCenter;
                float wisp      = 0.86 + 0.14 * hollowCenter * sin(ang * 3.0 + prog * 3.2 + r * 3.5) * cos(ang * 2.0 - prog * 2.0);
                float softMask  = (silkVeil + outerMist) * wisp;

                float edgeCut = 1.0 - smoothstep(0.68, 0.98, r);
                float mask = mix(crispMask, softMask, soft) * edgeCut;
                float3 redCol = float3(3.55, 0.16, 0.10);
                float3 col = mix(u_waveSigCol, redCol, clamp(u_waveRed, 0.0, 1.0));
                // Keep voluptuous haze airy, silky & velvety rich
                float3 richCol = mix(col, col * 0.58, soft);
                _output.color.rgb = richCol * mask * u_waveAlpha;
                _output.color.a = 1.0;
                """
            ]
            sm.setValue(NSNumber(value: Float(0.0)), forKey: "u_waveAlpha")
            sm.setValue(NSNumber(value: Float(0.0)), forKey: "u_waveProgress")
            sm.setValue(NSNumber(value: Float(0.0)), forKey: "u_waveRed")
            sm.setValue(NSNumber(value: Float(0.0)), forKey: "u_waveSoft")
            sm.setValue(NSValue(scnVector3: shockSigVec), forKey: "u_waveSigCol")

            let leftPlane = SCNPlane(width: basePlaneSide, height: basePlaneSide)
            leftPlane.widthSegmentCount = 10
            leftPlane.heightSegmentCount = 10
            leftPlane.materials = [sm]
            let leftNode = SCNNode(geometry: leftPlane)
            leftNode.position = SCNVector3(CGFloat(-earPosX), CGFloat(earPosY), CGFloat(earPosZ))
            leftNode.eulerAngles = SCNVector3(0, CGFloat(-Double.pi * 0.5 + Double(earTiltY)), 0)
            leftNode.renderingOrder = 18
            leftNode.isHidden = true

            let rightPlane = SCNPlane(width: basePlaneSide, height: basePlaneSide)
            rightPlane.widthSegmentCount = 10
            rightPlane.heightSegmentCount = 10
            rightPlane.materials = [sm]
            let rightNode = SCNNode(geometry: rightPlane)
            rightNode.position = SCNVector3(CGFloat(earPosX), CGFloat(earPosY), CGFloat(earPosZ))
            rightNode.eulerAngles = SCNVector3(0, CGFloat(Double.pi * 0.5 - Double(earTiltY)), 0)
            rightNode.renderingOrder = 18
            rightNode.isHidden = true

            helmetNode.addChildNode(leftNode)
            helmetNode.addChildNode(rightNode)
            earShockwaves.append(EarShockwaveSlot(leftNode: leftNode, rightNode: rightNode, material: sm))
        }
    }

    private func spawnEarShockwave(power: Double, softness: Double = 0.0) {
        guard !earShockwaves.isEmpty else { return }
        let idx = earShockNextIdx % earShockwaves.count
        earShockNextIdx = (idx + 1) % earShockwaves.count
        earShockwaves[idx].active = true
        earShockwaves[idx].age = 0
        earShockwaves[idx].duration = 0.56 + max(0.0, min(1.0, softness)) * 0.34
        earShockwaves[idx].power = min(1.25, max(0.35, power))
        earShockwaves[idx].leftNode.isHidden = false
        earShockwaves[idx].rightNode.isHidden = false
    }

    /// Hypercar tachometer / gauge-sweep boot response for a column normalized u in [0 = center nose .. 1 = outer edge]
    @inline(__always)
    private func bootTachometerResponse(u: Double) -> (alpha: Double, hot: Double) {
        guard bootActive else { return (1.0, 0.0) }
        let bt = bootTime
        if bt < 0.52 { return (0.0, 0.0) }

        @inline(__always) func easeInOutQuad(_ t: Double) -> Double {
            let x = max(0.0, min(1.0, t))
            return x < 0.5 ? 2.0 * x * x : 1.0 - pow(-2.0 * x + 2.0, 2.0) * 0.5
        }

        // Phase 1 (0.52 -> 1.24s): ALLER — Centre (0) -> Extérieur (1) with bright tachometer comet head!
        if bt < 1.24 {
            let head = easeInOutQuad((bt - 0.52) / 0.72)
            let lit = min(1.0, max(0.0, (head - u + 0.075) / 0.11))
            let dist = u - head
            let flare = exp(-(dist * dist) / (0.095 * 0.095))
            let a = lit * (0.76 + 0.24 * flare)
            return (a, lit > 0.15 ? flare : 0.0)
        }

        // Peak hold at 100% max RPM (1.24 -> 1.38s)
        if bt < 1.38 {
            let p = (bt - 1.24) / 0.14
            let pulse = sin(p * .pi)
            return (1.0, pulse * 0.85)
        }

        // Phase 2 (1.38 -> 2.04s): RETOUR — Extérieur (1) -> Centre (0) like a sport car gauge returning to zero!
        if bt < 2.04 {
            let head = 1.0 - easeInOutQuad((bt - 1.38) / 0.66)
            let trail = min(1.0, max(0.0, (head - u + 0.075) / 0.11))
            let dist = u - head
            let flare = exp(-(dist * dist) / (0.095 * 0.095))
            let a = max(0.05, max(trail * 0.84, flare))
            return (a, flare * 0.95)
        }

        // Phase 3 (2.04 -> 2.65s): Crisp smooth ignition lock-in back to nominal resting eyes
        let t3 = min(1.0, (bt - 2.04) / 0.34)
        let head = easeInOutQuad(t3)
        let lit = min(1.0, max(0.0, (head - u + 0.12) / 0.16))
        let dist = u - head
        let flare = exp(-(dist * dist) / (0.11 * 0.11)) * (1.0 - t3 * 0.85)
        let a = 0.05 + 0.95 * lit
        return (a, flare * 0.65)
    }

    // MARK: - External Triggers
    func wakeFromRest() {
        isResting = false
    }

    /// Exact seconds until this resting renderer's next autonomous blink, wink, or natural gaze shift.
    /// Allows WallpaperWindowManager to schedule ONE single-shot timer (zero 10 Hz CPU polling while sleeping!).
    func secondsUntilNextIdleEvent(config: WallpaperConfig) -> Double {
        guard isResting else { return 0.05 }
        var nextSec = max(0.15, nextBlink)
        if config.livingExpressions {
            nextSec = min(nextSec, max(0.15, nextAutoWink))
        }
        if config.gazeMode != "fixed" && !duoGlanceActive {
            nextSec = min(nextSec, max(0.15, nextAutoGlance))
        }
        return nextSec
    }

    /// Lightweight idle clock tick called ONLY on exact one-shot timer expiry while GPU displayLink is asleep (0% GPU!).
    /// Returns true the instant an autonomous blink, wink, or natural gaze shift needs to wake the GPU smoothly.
    func advanceIdleTimers(dt: Double, config: WallpaperConfig) -> Bool {
        guard isResting else { return true }
        time += dt
        var shouldWake = false
        if !bootActive {
            nextBlink -= dt
            if nextBlink <= 0 && !isBlinking {
                triggerBlink(allowDouble: true)
                nextBlink = Double.random(in: 3.8...8.8)
                shouldWake = true
            }
            if config.livingExpressions {
                nextAutoWink -= dt
                if nextAutoWink <= 0 && !isBlinking && !isWinking && specialExprTimer <= 0 {
                    triggerWink()
                    nextAutoWink = Double.random(in: 22.0...44.0)
                    shouldWake = true
                }
            }
            if config.gazeMode != "fixed" && !duoGlanceActive {
                nextAutoGlance -= dt
                if nextAutoGlance <= 0 {
                    if abs(autoGazeX) > 0.15 || abs(autoGazeY) > 0.12 {
                        autoGazeX = Double.random(in: -0.04...0.04)
                        autoGazeY = Double.random(in: -0.03...0.03)
                        nextAutoGlance = Double.random(in: 3.4...7.2)
                    } else {
                        let dir = Bool.random() ? -1.0 : 1.0
                        autoGazeX = dir * Double.random(in: 0.30...0.64)
                        autoGazeY = Double.random(in: -0.14...0.14)
                        nextAutoGlance = Double.random(in: 2.2...4.4)
                        if Double.random(in: 0...1) < 0.45 && !isBlinking { triggerBlink(allowDouble: false) }
                    }
                    shouldWake = true
                }
            }
        }
        if shouldWake {
            isResting = false
        }
        return shouldWake
    }

    func setPointer(nx: Double, ny: Double, moved: Bool) {
        pointerX = max(-1.0, min(1.0, nx))
        pointerY = max(-1.0, min(1.0, ny))
        if moved {
            lastPointerMove = time
            isResting = false
        }
    }

    func triggerBoot() {
        isResting = false
        bootActive = true
        bootTime = 0
        blinkAmount = 0
        isBlinking = false
        gazeX = 0; gazeY = 0; gazeVelX = 0; gazeVelY = 0
        headYaw = 0; headPitch = 0; headRoll = 0
        headYawVel = 0; headPitchVel = 0
    }

    func triggerBlink(allowDouble: Bool = false) {
        isResting = false
        isBlinking = true
        blinkTimer = 0
        blinkDuration = 0.21 + Double.random(in: 0...0.06)
        doubleBlinkQueued = allowDouble && Double.random(in: 0...1) < 0.22
    }

    func triggerFocus() {
        isResting = false
        focusTarget = 1.0
        focusReleaseTimer = 1.8
    }

    func triggerWink(side: Int? = nil) {
        guard !bootActive else { return }
        isResting = false
        isWinking = true
        winkSide = side ?? (Bool.random() ? 0 : 1)
        winkTimer = 0
        winkDuration = 0.42
    }

    func triggerSpecialExpression(duration: Double = 1.85) {
        guard !bootActive else { return }
        isResting = false
        specialExprDuration = duration
        specialExprTimer = duration
    }

    /// Triggers the beat-synced "DROP" -> "THE" -> "BASS" panoramic LED matrix sequence!
    func triggerDropTheBass(config: WallpaperConfig) {
        guard !bootActive else { return }
        isResting = false
        dropTextActive = true
        dropTextStep = 0
        dropTextStepAge = 0.0
        dropTextPulse = 1.0
        dropTextFadeOut = 0.0
        specialExprTimer = 0.0
        specialExprMix = 0.0
        isWinking = false
        winkAmount = 0.0
        if config.shockwaveIntensity > 0.01 {
            spawnEarShockwave(power: 1.15, softness: config.shockwaveSoftness)
        }
    }

    func triggerTestShockwave(config: WallpaperConfig) {
        isResting = false
        let power = max(0.85, min(1.25, config.shockwaveIntensity > 0.01 ? 1.05 : 1.0))
        spawnEarShockwave(power: power, softness: config.shockwaveSoftness)
    }

    func setDuoGlance(x: Double, y: Double, active: Bool) {
        isResting = false
        duoGlanceActive = active
        duoGlanceX = x
        duoGlanceY = y
    }

    /// Triggers the green shape-filling charging animation (when MagSafe/AC power is plugged in or tested in Settings)
    func triggerChargeAnimation(style: String) {
        isResting = false
        chargeActive = true
        chargeTime = 0.0
        chargeStyleIsTheme = (style == "theme")
        chargeWaveFired = false
        specialExprTimer = 0.0
        specialExprMix = 0.0
        isWinking = false
        winkAmount = 0.0
    }

    // MARK: - Main Frame Step
    func step(dt rawDt: Double, config: WallpaperConfig, audioBins: [Float], audioFresh: Bool,
              kickSeq: UInt64 = 0, kickStrength: Float = 0, subBassLinear: Float = 0, majorDropSeq: UInt64 = 0) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }

        let dt = min(0.05, max(0.001, rawDt))
        time += dt

        // Hot-swap 3D helmet geometry instantaneously when user switches DJ <-> Chanteuse <-> Poupou <-> Pop in Settings!
        let desiredModel = (config.helmetModel == "singer" || config.helmetModel == "poupou" || config.helmetModel == "pop") ? config.helmetModel : "dj"
        if desiredModel != loadedModel {
            loadHelmetMesh(model: desiredModel)
            triggerBoot()
        }

        let scaleClamped = max(0.55, min(1.15, config.helmetScale))
        let targetCamZ = 6.85 / scaleClamped
        if abs(targetCamZ - lastCamZ) > 0.001 {
            lastCamZ = targetCamZ
            cameraNode.position.z = CGFloat(targetCamZ)
        }
        let targetBloomInt = 1.22 * config.bloomStrength
        let targetBloomRad = 9.5 * max(0.7, config.bloomStrength)
        if abs(targetBloomInt - lastBloomInt) > 0.002 {
            lastBloomInt = targetBloomInt
            cameraNode.camera?.bloomIntensity = CGFloat(targetBloomInt)
        }
        if abs(targetBloomRad - lastBloomRad) > 0.01 {
            lastBloomRad = targetBloomRad
            cameraNode.camera?.bloomBlurRadius = CGFloat(targetBloomRad)
        }

        // 1. Boot-up timeline (Hypercar Ignition: Center -> Outer -> Center Tachometer Sweep!)
        var helmetReveal: Double = 1.0
        var earPower: Double = 1.0
        let eyeSweep: Double = 1.6
        var bootSurge: Double = 0.0

        if bootActive {
            bootTime += dt
            let bt = bootTime
            helmetReveal = min(1.0, bt / 0.52)
            earPower = min(1.0, max(0.0, (bt - 0.14) / 0.44))
            // Peak surge right when tachometer reaches 100% outer edge + emit a clean acoustic ignition shockwave!
            if bt >= 1.24 && bt - dt < 1.24 && config.shockwaveIntensity > 0.01 {
                spawnEarShockwave(power: 0.92, softness: config.shockwaveSoftness)
            }
            if bt >= 1.22 && bt <= 1.42 {
                bootSurge = sin(((bt - 1.22) / 0.20) * .pi) * 0.42
            }
            if bt >= 2.38 && bt - dt < 2.38 { triggerBlink(allowDouble: false) }
            if bt >= bootDuration { bootActive = false }
        }

        // 2. Organic Eye Gaze + Autonomous Glances
        var targetGazeX = 0.0
        var targetGazeY = 0.0
        let idleSincePointer = time - lastPointerMove

        if !bootActive && config.gazeMode != "fixed" {
            let usePointer = (config.gazeMode == "living") && (idleSincePointer < 2.8)
            if usePointer {
                let sx = (pointerX >= 0 ? 1.0 : -1.0) * pow(abs(pointerX), 1.15)
                let sy = (pointerY >= 0 ? 1.0 : -1.0) * pow(abs(pointerY), 1.15)
                targetGazeX = sx * 0.78
                targetGazeY = sy * 0.62
            } else if duoGlanceActive && config.duoMode {
                targetGazeX = duoGlanceX
                targetGazeY = duoGlanceY
            } else {
                nextAutoGlance -= dt
                if nextAutoGlance <= 0 {
                    if abs(autoGazeX) > 0.15 || abs(autoGazeY) > 0.12 {
                        autoGazeX = Double.random(in: -0.04...0.04)
                        autoGazeY = Double.random(in: -0.03...0.03)
                        nextAutoGlance = Double.random(in: 3.4...7.2)
                    } else {
                        let dir = Bool.random() ? -1.0 : 1.0
                        autoGazeX = dir * Double.random(in: 0.30...0.64)
                        autoGazeY = Double.random(in: -0.14...0.14)
                        nextAutoGlance = Double.random(in: 2.2...4.4)
                        if Double.random(in: 0...1) < 0.45 && !isBlinking { triggerBlink(allowDouble: false) }
                    }
                }
                targetGazeX = autoGazeX
                targetGazeY = autoGazeY
            }
        }

        let eyeAx = (targetGazeX - gazeX) * 26.0 - gazeVelX * 9.4
        let eyeAy = (targetGazeY - gazeY) * 26.0 - gazeVelY * 9.4
        gazeVelX += eyeAx * dt
        gazeVelY += eyeAy * dt
        gazeX += gazeVelX * dt
        gazeY += gazeVelY * dt

        // 3. Decoupled 3D Helmet Head Motion
        let hm = config.headMotion
        let breathePitch = sin(time * 0.55) * 0.008 * min(1.0, hm + 0.15)
        let breatheYaw   = sin(time * 0.31) * 0.006 * min(1.0, hm + 0.15)

        // Symmetrical straight-on hero poise (+ subtle 2° upward chin lift on Poupou DJ & Pop to catch lower visor rim highlights!)
        let restPitchOffset = (loadedModel == "poupou" || loadedModel == "pop") ? -0.038 : 0.0
        let targetHeadYaw   = (gazeX * 0.155 * hm) + breatheYaw
        let targetHeadPitch = (-gazeY * 0.088 * hm) + breathePitch + restPitchOffset

        let headAx = (targetHeadYaw - headYaw) * 7.8 - headYawVel * 5.2
        let headAy = (targetHeadPitch - headPitch) * 7.8 - headPitchVel * 5.2
        headYawVel += headAx * dt
        headPitchVel += headAy * dt
        headYaw += headYawVel * dt
        headPitch += headPitchVel * dt
        let targetRoll = -headYaw * 0.18
        headRoll += (targetRoll - headRoll) * min(1.0, dt * 6.0)

        helmetNode.eulerAngles = SCNVector3(CGFloat(headPitch), CGFloat(headYaw), CGFloat(headRoll))

        // Real 2-link physical spring-pendulum hair simulation (C1-smooth low-pass dynamics — zero equalizer stutter!)
        if let hn = hairNode {
            // Smooth aerodynamic low-pass bass envelope (never passes raw spiky 36/s kick transients to vertices!)
            let rawBassHair = earBassPulse * eqActivity
            let bassRate = rawBassHair > hairBassSmooth ? 3.2 : 1.7
            hairBassSmooth += (rawBassHair - hairBassSmooth) * (1.0 - exp(-dt * bassRate))
            // Continuous integrated wave phase (frequency smoothly accelerates with bass without EVER jumping phase!)
            hairWavePhase += dt * (1.85 + hairBassSmooth * 0.75)

            // Sub-step spring integration when dt is large for silky stability across any frame interval
            let subSteps = dt > 0.024 ? 2 : 1
            let hDt = dt / Double(subSteps)
            for _ in 0..<subSteps {
                let breezeYaw   = sin(hairWavePhase * 0.52) * 0.024 + sin(hairWavePhase * 0.93) * 0.009
                let breezePitch = cos(hairWavePhase * 0.66) * 0.015
                let targetSwayYaw   = (-headYawVel * 0.14) + breezeYaw
                let targetSwayPitch = (-headPitchVel * 0.10) + breezePitch - (hairBassSmooth * 0.026)
                let hAx = (targetSwayYaw - hairSwayYaw) * 14.0 - hairSwayYawVel * 5.8
                let hAy = (targetSwayPitch - hairSwayPitch) * 14.0 - hairSwayPitchVel * 5.8
                hairSwayYawVel += hAx * hDt
                hairSwayPitchVel += hAy * hDt
                hairSwayYaw += hairSwayYawVel * hDt
                hairSwayPitch += hairSwayPitchVel * hDt

                // Link 1: Mid-shaft elastic cantilever bend (uses clean analytical headAx/headAy — zero dv/dt noise!)
                let driveBendX = max(-0.85, min(0.85, -headYawVel * 0.76 - headAx * 0.028 - headRoll * 1.30))
                let driveBendY = max(-0.55, min(0.55, -headPitchVel * 0.62 - headAy * 0.020 + hairBassSmooth * 0.14))
                let bAx = (driveBendX - hairBendX) * 20.0 - hairBendVelX * 5.8
                let bAy = (driveBendY - hairBendY) * 20.0 - hairBendVelY * 5.8
                hairBendVelX += bAx * hDt
                hairBendVelY += bAy * hDt
                hairBendX += hairBendVelX * hDt
                hairBendY += hairBendVelY * hDt

                // Link 2: Lower-tail secondary elastic whip (silky follow-through wave!)
                let driveWhipX = max(-0.95, min(0.95, (hairBendX * 0.52 - hairBendVelX * 0.18)))
                let driveWhipY = max(-0.65, min(0.65, (hairBendY * 0.52 - hairBendVelY * 0.16)))
                let wAx = (driveWhipX - hairWhipX) * 13.0 - hairWhipVelX * 4.4
                let wAy = (driveWhipY - hairWhipY) * 13.0 - hairWhipVelY * 4.4
                hairWhipVelX += wAx * hDt
                hairWhipVelY += wAy * hDt
                hairWhipX += hairWhipVelX * hDt
                hairWhipY += hairWhipVelY * hDt
            }
            hn.eulerAngles = SCNVector3(CGFloat(hairSwayPitch), CGFloat(hairSwayYaw), CGFloat(-hairSwayYaw * 0.42))

            for hmMat in hairMaterials {
                hmMat.setValue(NSNumber(value: Float(hairBendX)), forKey: "u_hairBendX")
                hmMat.setValue(NSNumber(value: Float(hairBendY)), forKey: "u_hairBendY")
                hmMat.setValue(NSNumber(value: Float(hairWhipX)), forKey: "u_hairWhipX")
                hmMat.setValue(NSNumber(value: Float(hairWhipY)), forKey: "u_hairWhipY")
                hmMat.setValue(NSNumber(value: Float(hairWavePhase)), forKey: "u_hairTime")
                hmMat.setValue(NSNumber(value: Float(hairBassSmooth)), forKey: "u_hairBass")
            }
        }

        // 4. Blink & Focus
        if focusReleaseTimer > 0 {
            focusReleaseTimer -= dt
            if focusReleaseTimer <= 0 { focusTarget = 0 }
        }
        let focusGoal = min(1.0, focusTarget + min(0.32, kickEnergy * 0.24))
        focusAmount += (focusGoal - focusAmount) * min(1.0, dt * 6.5)

        if !bootActive {
            nextBlink -= dt
            if nextBlink <= 0 && !isBlinking {
                triggerBlink(allowDouble: true)
                nextBlink = Double.random(in: 3.8...8.8)
            }
        }
        if isBlinking {
            blinkTimer += dt
            if blinkTimer >= blinkDuration {
                isBlinking = false
                blinkAmount = 0
                if doubleBlinkQueued {
                    doubleBlinkQueued = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
                        if let self = self, !self.bootActive { self.triggerBlink(allowDouble: false) }
                    }
                }
            } else {
                let p = blinkTimer / blinkDuration
                let raw = p < 0.38 ? p / 0.38 : 1.0 - (p - 0.38) / 0.62
                blinkAmount = sin(raw * .pi * 0.5)
            }
        } else {
            blinkAmount = 0
        }

        // Living Micro-Expressions: rare playful asymmetric wink + Hearts / Energy burst on big drops!
        if !bootActive && config.livingExpressions {
            nextAutoWink -= dt
            if nextAutoWink <= 0 && !isBlinking && !isWinking && specialExprTimer <= 0 && eqActivity < 0.25 {
                triggerWink()
                nextAutoWink = Double.random(in: 22.0...44.0)
            }
        }
        if isWinking {
            winkTimer += dt
            if winkTimer >= winkDuration {
                isWinking = false
                winkAmount = 0
            } else {
                let p = winkTimer / winkDuration
                // Quick crisp wink close (0..0.28), brief playful hold (0.28..0.62), smooth open (0.62..1.0)
                if p < 0.28 {
                    winkAmount = sin((p / 0.28) * .pi * 0.5)
                } else if p < 0.62 {
                    winkAmount = 1.0
                } else {
                    winkAmount = sin(((1.0 - p) / 0.38) * .pi * 0.5)
                }
            }
        } else {
            winkAmount = 0
        }

        dropExprCooldown = max(0.0, dropExprCooldown - dt)
        if specialExprTimer > 0 {
            specialExprTimer = max(0.0, specialExprTimer - dt)
            let p = specialExprTimer / max(0.1, specialExprDuration)
            let fadeIn  = min(1.0, (1.0 - p) / 0.14)
            let fadeOut = min(1.0, p / 0.22)
            specialExprMix = min(fadeIn, fadeOut)
        } else {
            specialExprMix = 0
        }

        // 5. Audio FFT Processing (64 Logarithmic Musical Bands: 35 Hz -> 16 kHz + Audio-Rate Spectral Flux Kicks!)
        var hasAudio = false
        var rawSubBass = 0.0, rawBass = 0.0, rawMid = 0.0, rawHigh = 0.0
        let sens = config.audioSensitivity

        if audioFresh && audioBins.count >= 64 {
            // Sub-bass & Kick (bands 0..7 = 35..120 Hz)
            var subPeak = 0.0
            for i in 0...7 {
                let v = Double(audioBins[i])
                rawSubBass += v
                if v > subPeak { subPeak = v }
            }
            rawSubBass = min(1.25, ((rawSubBass / 8.0) * 0.45 + subPeak * 0.55) * 1.02 * sens)

            // Bassline & Warmth (bands 0..14 = 35..260 Hz)
            for i in 0...14 { rawBass += Double(audioBins[i]) }
            rawBass = min(1.25, (rawBass / 15.0) * 1.02 * sens)

            // Vocals & Mids (bands 15..41 = 260..2800 Hz)
            for i in 15...41 { rawMid += Double(audioBins[i]) }
            rawMid = min(1.25, (rawMid / 27.0) * 1.08 * sens)

            // Highs, Hats & Air (bands 42..63 = 2800..16000 Hz)
            for i in 42...63 { rawHigh += Double(audioBins[i]) }
            rawHigh = min(1.25, (rawHigh / 22.0) * 1.25 * sens)

            if rawBass + rawMid + rawHigh > 0.042 {
                hasAudio = true
                silenceTimer = 0
            } else {
                silenceTimer += dt
            }

            // Compute subtle whole-spectrum floor so individual instruments (kick, vocals, synths, hi-hats)
            // pop with crisp valleys between them instead of merging into a flat wall of bars!
            var specSum = 0.0
            for i in 0..<64 { specSum += Double(audioBins[i]) }
            let specFloor = (specSum / 64.0) * 0.22

            // Bins are already logarithmically spaced 35 Hz -> 16 kHz with pink-tilt compensation!
            for c in 0..<eyeCols {
                let u = Double(c) / Double(eyeCols - 1)
                let fBin = u * 61.0
                let b0 = min(62, Int(fBin))
                let frac = fBin - Double(b0)
                let rawV = Double(audioBins[b0]) * (1.0 - frac) + Double(audioBins[b0 + 1]) * frac
                let contrasted = max(0.0, rawV - specFloor) * 1.18
                let v = contrasted * (0.94 + u * 0.14) * sens
                let clamped = min(1.15, v)
                if clamped > colEnergy[c] {
                    colEnergy[c] += (clamped - colEnergy[c]) * min(1.0, dt * 36.0)
                } else {
                    colEnergy[c] += (clamped - colEnergy[c]) * min(1.0, dt * 12.5)
                }
                if colEnergy[c] >= colPeak[c] {
                    colPeak[c] = colEnergy[c]
                    colPeakHold[c] = 0.13
                } else {
                    colPeakHold[c] -= dt
                    if colPeakHold[c] <= 0 {
                        colPeak[c] = max(colEnergy[c], colPeak[c] - dt * 1.65)
                    }
                }
            }

            let bands: [(Int, Int, Double)] = [
                (44, 63, 1.18), // Row 0: Air & Hi-Hats (3.2 - 16 kHz)
                (30, 43, 1.08), // Row 1: Upper Vocals & Presence (1.1 - 3.2 kHz)
                (18, 29, 1.04), // Row 2: Vocals & Snare Mids (360 Hz - 1.1 kHz)
                ( 8, 17, 0.98), // Row 3: Bassline & Punch (120 - 360 Hz)
                ( 0,  7, 0.95), // Row 4: Pure Sub-Bass & Kick (35 - 120 Hz)
            ]
            for r in 0..<baseRows {
                let (b0, b1, gain) = bands[r]
                var sum = 0.0
                var pkBand = 0.0
                for i in b0...b1 {
                    let v = Double(audioBins[i])
                    sum += v
                    if v > pkBand { pkBand = v }
                }
                let avg = sum / Double(b1 - b0 + 1)
                let rawRow = max(0.0, (avg * 0.42 + pkBand * 0.58) - specFloor * 0.75) * 1.14
                let val = min(1.08, rawRow * gain * sens)
                if val > rowEnergy[r] {
                    rowEnergy[r] += (val - rowEnergy[r]) * min(1.0, dt * 36.0)
                } else {
                    rowEnergy[r] += (val - rowEnergy[r]) * min(1.0, dt * 12.0)
                }
                if rowEnergy[r] >= rowPeak[r] {
                    rowPeak[r] = rowEnergy[r]
                    rowPeakHold[r] = 0.15
                } else {
                    rowPeakHold[r] -= dt
                    if rowPeakHold[r] <= 0 {
                        rowPeak[r] = max(rowEnergy[r], rowPeak[r] - dt * 1.40)
                    }
                }
            }
        } else {
            silenceTimer += dt
            let decay = exp(-dt * 7.0)
            for c in 0..<eyeCols { colEnergy[c] *= decay; colPeak[c] *= decay }
            for r in 0..<baseRows { rowEnergy[r] *= decay; rowPeak[r] *= decay }
        }

        // Fast-falling sub-bass baseline so consecutive kicks at 120-160 BPM NEVER suppress the next beat!
        let avgRate = rawSubBass > bassAvg ? 1.4 : 6.5
        bassAvg += (rawSubBass - bassAvg) * min(1.0, dt * avgRate)
        earShockCooldown = max(0.0, earShockCooldown - dt)

        // Primary trigger: Audio-rate Spectral Flux onset detector (catches EVERY single kick with ~10ms precision!)
        var firedKick = false
        var kickPower = 0.0
        if audioFresh && kickSeq != lastConsumedKickSeq {
            let hadPrior = (lastConsumedKickSeq != 0)
            lastConsumedKickSeq = kickSeq
            if hadPrior || kickStrength > 0.1 {
                let scaled = min(1.25, Double(kickStrength) * max(0.45, sens))
                if scaled > 0.24 {
                    firedKick = true
                    kickPower = scaled
                }
            }
        } else if audioFresh && kickSeq == 0 {
            // Fallback for synthetic/offline bin testing when audio-rate detector isn't feeding kickSeq
            let kickDelta = rawSubBass - max(bassSmooth * 0.88, bassAvg * 1.02)
            if kickDelta > 0.05 && rawSubBass > 0.16 {
                firedKick = true
                kickPower = min(1.15, 0.56 + kickDelta * 2.4)
            }
        }

        let subLinScaled = min(1.25, Double(subBassLinear) * sens)
        let fullEnergy = rawSubBass * 0.45 + rawMid * 0.35 + rawHigh * 0.20
        preDropEnergyAvg += (fullEnergy - preDropEnergyAvg) * min(1.0, dt * 0.35)

        // Track live beat interval from consecutive real kicks (clamped to 92..171 BPM) so DROP -> THE -> BASS locks to song tempo!
        if firedKick {
            let kickDt = time - lastKickStamp
            if kickDt >= 0.33 && kickDt <= 0.68 {
                beatIntervalEst = beatIntervalEst * 0.72 + kickDt * 0.28
            }
            lastKickStamp = time
        }

        // Advance active "DROP" -> "THE" -> "BASS" sequence in rhythm with real bass kicks (with beat-grid fallback!)
        if dropTextActive {
            dropTextStepAge += dt
            dropTextPulse *= exp(-dt * 8.0)
            let beatDur = max(0.35, min(0.65, beatIntervalEst))
            let minStepWait = max(0.28, beatDur * 0.62)

            if dropTextStep < 2 {
                // Step 0 ("DROP") -> Step 1 ("THE") -> Step 2 ("BASS") right on the next real kick (or beat fallback)
                let advanceOnKick = firedKick && dropTextStepAge >= minStepWait
                let advanceOnGrid = dropTextStepAge >= (hasAudio ? beatDur * 1.42 : beatDur)
                if advanceOnKick || advanceOnGrid {
                    dropTextStep += 1
                    dropTextStepAge = 0.0
                    dropTextPulse = 1.0
                    if config.shockwaveIntensity > 0.01 && earShockCooldown <= 0 {
                        spawnEarShockwave(power: dropTextStep == 2 ? 1.22 : 0.96, softness: config.shockwaveSoftness)
                        earShockCooldown = 0.145
                    }
                }
            } else {
                // Step 2 ("BASS"): pulse bright on any bass kicks while held, then fade smoothly back to live EQ!
                if firedKick && dropTextStepAge >= 0.18 {
                    dropTextPulse = max(dropTextPulse, 0.92)
                }
                let bassHoldDur = beatDur * 1.85
                let fadeDur = 0.26
                if dropTextStepAge >= bassHoldDur {
                    dropTextFadeOut = min(1.0, (dropTextStepAge - bassHoldDur) / fadeDur)
                    if dropTextFadeOut >= 1.0 {
                        dropTextActive = false
                        dropTextFadeOut = 0.0
                    }
                }
            }
        }

        // 1) Volume- & Mastering-Independent MAJOR DROP event straight from audio-rate FFT detector!
        var firedMajorDrop = false
        if audioFresh && majorDropSeq != lastConsumedMajorDropSeq {
            lastConsumedMajorDropSeq = majorDropSeq
            if !bootActive && config.dropTextEnabled && !dropTextActive {
                firedMajorDrop = true
                triggerDropTheBass(config: config)
                dropExprCooldown = 16.0
                recentEnergyQuiet = 0
            }
        }

        if firedKick {
            kickEnergy = min(1.20, max(kickEnergy, kickPower))
            if !bootActive && earShockCooldown <= 0 && config.shockwaveIntensity > 0.01 {
                spawnEarShockwave(power: kickPower, softness: config.shockwaveSoftness)
                earShockCooldown = 0.145
            }
            if !firedMajorDrop && !bootActive && config.dropExpressions && !dropTextActive && dropExprCooldown <= 0 {
                // 2) Moderate musical drop -> joyful Hearts (♥ ♥) / Energy Chevrons (> <)
                let buildupDrop = (recentEnergyQuiet >= 0.85 && kickPower >= 0.68 && (rawSubBass >= 0.34 || subLinScaled >= 0.32))
                let explosiveDrop = (kickPower >= 0.96 && rawSubBass > bassAvg * 1.90 && fullEnergy > max(0.32, preDropEnergyAvg * 1.45))
                if buildupDrop || explosiveDrop {
                    triggerSpecialExpression(duration: 1.80)
                    dropExprCooldown = 14.0
                    recentEnergyQuiet = 0
                }
            }
        }
        if eqActivity > 0.15 && subLinScaled < 0.20 && rawSubBass < 0.26 {
            recentEnergyQuiet = min(3.0, recentEnergyQuiet + dt)
        } else if rawSubBass > 0.42 || subLinScaled > 0.40 {
            recentEnergyQuiet = max(0.0, recentEnergyQuiet - dt * 2.2)
        }
        kickEnergy *= exp(-dt * 10.5)
        bassSmooth += (rawBass - bassSmooth) * min(1.0, dt * 16.0)

        let bassTransient = max(0.0, rawSubBass - bassAvg * 0.55)
        let targetEarBass = min(1.0, max(bassTransient * 1.35, subLinScaled * 0.75) + kickEnergy * 0.88)
        let earRate = targetEarBass > earBassPulse ? 38.0 : 12.0
        earBassPulse += (targetEarBass - earBassPulse) * min(1.0, dt * earRate)

        let targetAct = (!bootActive && (hasAudio || silenceTimer < 0.9)) ? 1.0 : 0.0
        eqActivity += (targetAct - eqActivity) * min(1.0, dt * (targetAct > eqActivity ? 8.0 : 2.6))

        // 5b. Plug-in Green Charging Animation (eyes smoothly fill along their exact shape + optional full-theme emerald wash!)
        if chargeActive {
            chargeTime += dt
            let ct = chargeTime
            if ct >= chargeDuration {
                chargeActive = false
                chargeEyeMix = 0.0
                chargeFillProgress = 0.0
                chargePulseBoost = 0.0
                chargeThemeMix = 0.0
            } else {
                // Smooth envelope for eye green mode & theme green wash
                let fadeIn = min(1.0, ct / 0.22)
                let fadeOut = ct > 1.88 ? max(0.0, 1.0 - (ct - 1.88) / 0.52) : 1.0
                let env = fadeIn * fadeOut
                chargeEyeMix = env
                chargeThemeMix = chargeStyleIsTheme ? env : 0.0

                // Shape-filling progress (0.18s -> 1.44s with silky smoothstep curve)
                let rawFill = max(0.0, min(1.0, (ct - 0.18) / 1.26))
                chargeFillProgress = rawFill * rawFill * (3.0 - 2.0 * rawFill)

                // Completion confirmation flash right when eyes hit 100% full (1.44s -> 1.84s)
                if ct >= 1.44 && ct <= 1.86 {
                    chargePulseBoost = sin(((ct - 1.44) / 0.42) * .pi) * 0.48
                } else {
                    chargePulseBoost = 0.0
                }
                if chargeStyleIsTheme && !chargeWaveFired && ct >= 1.44 && config.shockwaveIntensity > 0.01 {
                    chargeWaveFired = true
                    spawnEarShockwave(power: 0.88, softness: max(0.30, config.shockwaveSoftness))
                }
            }
        } else {
            chargeEyeMix = 0.0
            chargeFillProgress = 0.0
            chargePulseBoost = 0.0
            chargeThemeMix = 0.0
        }

        let isRed = (config.colorMode == "red") || config.lowBatteryAlert
        let isSinger = (loadedModel == "singer" || loadedModel == "pop")
        let nightDim = max(0.45, min(1.0, config.nightDimFactor))
        let effBloom = config.bloomStrength * (0.76 + 0.24 * nightDim)

        // Update 3D Acoustic Ear Shockwaves radiating cleanly along each ear-cup axis (zero GPU when inactive!)
        var anyShockActive = false
        let sinTilt = sin(Double(earTiltY))
        let cosTilt = cos(Double(earTiltY))
        let softVal = max(0.0, min(1.0, config.shockwaveSoftness))
        let shockInt = max(0.0, min(1.5, config.shockwaveIntensity))
        let waveRedMix: Float = (isRed && chargeThemeMix < 0.05) ? 1.0 : Float(isRed ? (1.0 - chargeThemeMix) : 0.0)
        for idx in 0..<earShockwaves.count {
            if !earShockwaves[idx].active { continue }
            earShockwaves[idx].age += dt
            let p = earShockwaves[idx].age / earShockwaves[idx].duration
            if p >= 1.0 || shockInt < 0.01 {
                earShockwaves[idx].active = false
                earShockwaves[idx].leftNode.isHidden = true
                earShockwaves[idx].rightNode.isHidden = true
                earShockwaves[idx].material.setValue(NSNumber(value: Float(0.0)), forKey: "u_waveAlpha")
                continue
            }
            anyShockActive = true
            let ease = 1.0 - pow(1.0 - p, 2.35 - softVal * 0.35)
            let travel = 0.025 + ease * (0.54 + softVal * 0.22)
            let scale = CGFloat(1.0 + ease * (1.18 + softVal * 0.45))
            let attack = min(1.0, p / (0.08 + softVal * 0.07))
            let fade = pow(1.0 - p, 1.75 - softVal * 0.25)
            // Keep peak perceived brightness balanced as wave transitions from crisp line -> wide voluptuous cloud
            let softGainNorm = 1.0 - softVal * 0.14
            let alpha = Float(attack * fade * earShockwaves[idx].power * effBloom * shockInt * softGainNorm * 0.95)

            let dx = Float(travel * cosTilt)
            let dz = Float(travel * sinTilt)
            let dynTilt = Double(earTiltY) + softVal * 0.52
            earShockwaves[idx].leftNode.position  = SCNVector3(CGFloat(-earPosX - dx), CGFloat(earPosY), CGFloat(earPosZ + dz))
            earShockwaves[idx].rightNode.position = SCNVector3(CGFloat( earPosX + dx), CGFloat(earPosY), CGFloat(earPosZ + dz))
            earShockwaves[idx].leftNode.eulerAngles  = SCNVector3(0, CGFloat(-Double.pi * 0.5 + dynTilt), 0)
            earShockwaves[idx].rightNode.eulerAngles = SCNVector3(0, CGFloat( Double.pi * 0.5 - dynTilt), 0)
            earShockwaves[idx].leftNode.scale  = SCNVector3(scale, scale, 1.0)
            earShockwaves[idx].rightNode.scale = SCNVector3(scale, scale, 1.0)

            earShockwaves[idx].material.setValue(NSNumber(value: alpha), forKey: "u_waveAlpha")
            earShockwaves[idx].material.setValue(NSNumber(value: Float(p)), forKey: "u_waveProgress")
            earShockwaves[idx].material.setValue(NSNumber(value: waveRedMix), forKey: "u_waveRed")
            earShockwaves[idx].material.setValue(NSNumber(value: Float(softVal)), forKey: "u_waveSoft")
        }

        // 5c. Smooth 0.38s Sugar Pop Run Flavor Morphing + Optional Full-Theme Charge Green Blend!
        var activeVisualFlavor = SugarPopFlavor.find(nil, forModel: loadedModel)
        var needUniformPush = false
        if loadedModel == "poupou" || loadedModel == "pop" {
            let desired = config.resolvedFlavor(forModel: loadedModel)
            if flavorMorphCurrent == nil {
                flavorMorphStart = desired
                flavorMorphTarget = desired
                flavorMorphCurrent = desired
                flavorMorphProgress = 1.0
                lastRequestedFlavorID = desired.id
                needUniformPush = true
            } else if desired.id != lastRequestedFlavorID {
                flavorMorphStart = flavorMorphCurrent ?? desired
                flavorMorphTarget = desired
                flavorMorphProgress = 0.0
                lastRequestedFlavorID = desired.id
                needUniformPush = true
            }
            if flavorMorphProgress < 1.0, let sFl = flavorMorphStart, let tFl = flavorMorphTarget {
                flavorMorphProgress = min(1.0, flavorMorphProgress + dt / 0.38)
                let smoothT = flavorMorphProgress * flavorMorphProgress * (3.0 - 2.0 * flavorMorphProgress)
                flavorMorphCurrent = SugarPopFlavor.lerp(sFl, tFl, t: smoothT)
                needUniformPush = true
            }
            activeVisualFlavor = flavorMorphCurrent ?? desired
        }
        if abs(chargeThemeMix - lastUniformThemeMix) > 0.002 {
            needUniformPush = true
            lastUniformThemeMix = chargeThemeMix
        }

        isHighActivity = bootActive || chargeActive || dropTextActive || flavorMorphProgress < 1.0 || anyShockActive || isWinking || specialExprTimer > 0 || duoGlanceActive || eqActivity > 0.02 || hairBassSmooth > 0.02 || idleSincePointer < 0.65 || isBlinking || abs(gazeVelX) > 0.04 || abs(headYawVel) > 0.02 || abs(hairBendVelX) > 0.015 || abs(hairWhipVelX) > 0.015

        // True event-driven GPU sleep: once springs, eyes, hair, and audio settle completely, pause CADisplayLink (0% GPU!)
        // until mouse moves, music plays, or an autonomous blink / glance / wink triggers!
        isResting = !isHighActivity
            && !doubleBlinkQueued
            && eqActivity < 0.004
            && hairBassSmooth < 0.004
            && earBassPulse < 0.015
            && idleSincePointer > 1.05
            && abs(gazeX - targetGazeX) < 0.005
            && abs(gazeY - targetGazeY) < 0.005
            && abs(gazeVelX) < 0.008
            && abs(gazeVelY) < 0.008
            && abs(headYawVel) < 0.006
            && abs(headPitchVel) < 0.006
            && abs(hairBendVelX) < 0.008
            && abs(hairWhipVelX) < 0.008
            && abs(focusAmount) < 0.015
            && focusReleaseTimer <= 0

        // 6. Update GPU Ear Rings, Studio Rims, Ambient Halo & Flavor Uniforms (skip redundant SceneKit mutations!)
        let bassSwell = min(1.0, earBassPulse) * eqActivity
        let idleRing = 0.78 + 0.05 * sin(time * 1.6)
        let musicRing = 0.18 + bassSwell * 1.38
        let ringGain = earPower * (idleRing * (1.0 - eqActivity) + musicRing * eqActivity + chargePulseBoost * 0.65) * (0.78 + 0.22 * nightDim)
        let ringTemp = min(1.0, bassSwell + chargePulseBoost)

        if abs(ringGain - lastRingGain) > 0.012 {
            lastRingGain = ringGain
            earRingMaterial?.setValue(NSNumber(value: Float(ringGain)), forKey: "u_ringGain")
        }
        if abs(ringTemp - lastRingTemp) > 0.005 {
            lastRingTemp = ringTemp
            earRingMaterial?.setValue(NSNumber(value: Float(ringTemp)), forKey: "u_ringTemp")
        }
        if abs(waveRedMix - lastRingRed) > 0.002 {
            lastRingRed = waveRedMix
            earRingMaterial?.setValue(NSNumber(value: waveRedMix), forKey: "u_ringRed")
        }

        // Studio HDR rim intensity breathes subtly with bass kicks + boot-up fade-in
        let targetEnvInt = (1.45 + bassSwell * 0.35) * helmetReveal
        if abs(targetEnvInt - lastEnvInt) > 0.002 {
            lastEnvInt = targetEnvInt
            scene.lightingEnvironment.intensity = CGFloat(targetEnvInt)
        }

        // Crown top-rim intensity control (80% = 1.00 reference calibrated look; 0% = dark obsidian; 100% = 1.25x brighter crest)
        let crownGainValue = max(0.0, config.crownLight / 0.80)
        if abs(crownGainValue - lastCrownGain) > 0.0015 {
            lastCrownGain = crownGainValue
            for mat in crownMaterials {
                mat.setValue(NSNumber(value: crownGainValue), forKey: "u_crownLight")
            }
        }

        // Push morphed Sugar Pop Run flavor + optional emerald charging theme wash to GPU uniforms
        if needUniformPush {
            let finalFl = chargeThemeMix > 0.002 ? SugarPopFlavor.lerp(activeVisualFlavor, .chargeGreen, t: chargeThemeMix) : activeVisualFlavor
            if loadedModel == "poupou" || loadedModel == "pop" {
                let v0 = NSValue(scnVector3: finalFl.c0)
                let v1 = NSValue(scnVector3: finalFl.c1)
                let v2 = NSValue(scnVector3: finalFl.c2)
                let v3 = NSValue(scnVector3: finalFl.c3)
                let v4 = NSValue(scnVector3: finalFl.c4)
                let vRim = NSValue(scnVector3: finalFl.rim)
                for mat in poupouHairMaterials {
                    mat.setValue(v0, forKey: "u_c0")
                    mat.setValue(v1, forKey: "u_c1")
                    mat.setValue(v2, forKey: "u_c2")
                    mat.setValue(v3, forKey: "u_c3")
                    mat.setValue(v4, forKey: "u_c4")
                    mat.setValue(vRim, forKey: "u_rimCol")
                }
                let isPureFramboise = (finalFl.id == "framboise" && flavorMorphProgress >= 0.999 && chargeThemeMix < 0.002)
                let useOrig: Float = isPureFramboise ? 1.0 : 0.0
                for mat in popHairMaterials {
                    mat.setValue(NSNumber(value: useOrig), forKey: "u_useOrig")
                    mat.setValue(v0, forKey: "u_c0")
                    mat.setValue(v1, forKey: "u_c1")
                    mat.setValue(v2, forKey: "u_c2")
                    mat.setValue(v3, forKey: "u_c3")
                    mat.setValue(v4, forKey: "u_c4")
                    mat.setValue(vRim, forKey: "u_rimCol")
                }
                earRingMaterial?.setValue(NSValue(scnVector3: finalFl.earBase), forKey: "u_sigBase")
                earRingMaterial?.setValue(NSValue(scnVector3: finalFl.earHot), forKey: "u_sigHot")
                for slot in earShockwaves {
                    slot.material.setValue(NSValue(scnVector3: finalFl.shockCol), forKey: "u_waveSigCol")
                }
            } else {
                // DJ / Chanteuse: blend ear rings & shockwaves toward emerald green when chargeAnimStyle == "theme"
                let baseEar = isSinger ? SCNVector3(2.25, 0.00, 0.92) : SCNVector3(0.00, 1.15, 2.25)
                let hotEar  = isSinger ? SCNVector3(3.60, 0.06, 1.65) : SCNVector3(0.06, 2.35, 3.60)
                let baseShk = isSinger ? SCNVector3(3.15, 0.06, 1.42) : SCNVector3(0.05, 1.78, 3.35)
                let cg = CGFloat(chargeThemeMix)
                @inline(__always) func lv(_ a: SCNVector3, _ b: SCNVector3) -> SCNVector3 {
                    SCNVector3(a.x + (b.x - a.x) * cg, a.y + (b.y - a.y) * cg, a.z + (b.z - a.z) * cg)
                }
                earRingMaterial?.setValue(NSValue(scnVector3: lv(baseEar, SugarPopFlavor.chargeGreen.earBase)), forKey: "u_sigBase")
                earRingMaterial?.setValue(NSValue(scnVector3: lv(hotEar,  SugarPopFlavor.chargeGreen.earHot)),  forKey: "u_sigHot")
                let shk = lv(baseShk, SugarPopFlavor.chargeGreen.shockCol)
                for slot in earShockwaves {
                    slot.material.setValue(NSValue(scnVector3: shk), forKey: "u_waveSigCol")
                }
            }
        }

        // Studio Ambient Background Halo (0% GPU when intensity == 0!)
        let haloInt = max(0.0, min(1.0, config.ambientHaloIntensity))
        if haloInt > 0.005 {
            haloNode?.isHidden = false
            let hCol = SugarPopFlavor.haloLinearRGB(
                choice: config.ambientHaloColor,
                model: loadedModel,
                activeFlavor: activeVisualFlavor,
                isRed: isRed,
                chargeThemeMix: chargeThemeMix
            )
            let hBreathe = 1.0 + bassSwell * 0.24 + chargePulseBoost * 0.35
            let hAlpha = Float(haloInt * 0.85 * hBreathe * helmetReveal * (0.72 + 0.28 * nightDim))
            haloMaterial?.setValue(NSValue(scnVector3: hCol), forKey: "u_haloCol")
            haloMaterial?.setValue(NSNumber(value: hAlpha), forKey: "u_haloAlpha")
        } else {
            haloNode?.isHidden = true
        }

        // 7. Render BOTH Recessed Crisp LED Matrix (512x256) AND Soft Curved-Glass Internal Reflection (128x64)!
        // Dirty-check: skip redundant 512KB CPU raster + Metal upload when eyes & audio are completely calm!
        let activeLedMotion = bootActive || chargeActive || dropTextActive || eqActivity > 0.004 || specialExprMix > 0.004 || flavorMorphProgress < 1.0
        let ledDirty = activeLedMotion
            || loadedModel != lastLedModel
            || isRed != lastLedRed
            || activeVisualFlavor.id != lastLedFlavorID
            || abs(gazeX - lastLedGazeX) > 0.0025
            || abs(gazeY - lastLedGazeY) > 0.0025
            || abs(blinkAmount - lastLedBlink) > 0.0025
            || abs(winkAmount - lastLedWink) > 0.0025
            || abs(focusAmount - lastLedFocus) > 0.0025
            || abs(config.ledBrightness * nightDim - lastLedBri) > 0.003
            || abs(config.bloomStrength - lastLedBloom) > 0.003
            || (time - lastLedUploadTime) > 0.14 // gentle ~7 Hz breathing update when fully idle
        if ledDirty {
            lastLedUploadTime = time
            lastLedGazeX = gazeX
            lastLedGazeY = gazeY
            lastLedBlink = blinkAmount
            lastLedWink = winkAmount
            lastLedFocus = focusAmount
            lastLedBri = config.ledBrightness * nightDim
            lastLedBloom = config.bloomStrength
            lastLedRed = isRed
            lastLedFlavorID = activeVisualFlavor.id
            lastLedModel = loadedModel
            if dropTextActive && !bootActive {
                renderDropTextVisorTextures(config: config, activeFlavor: activeVisualFlavor, isRed: isRed, nightDim: nightDim)
            } else if loadedModel == "pop" {
                renderPopVisorTextures(config: config, activeFlavor: activeVisualFlavor, eyeSweep: eyeSweep, bootSurge: bootSurge, isRed: isRed, nightDim: nightDim)
            } else if isSinger {
                renderSingerVisorTextures(config: config, eyeSweep: eyeSweep, bootSurge: bootSurge, isRed: isRed, nightDim: nightDim)
            } else {
                renderVisorTextures(config: config, activeFlavor: activeVisualFlavor, eyeSweep: eyeSweep, bootSurge: bootSurge, isRed: isRed, nightDim: nightDim)
            }
        }
    }

    // MARK: - Major-Drop Beat-Synced LED Typography ("DROP" -> "THE" -> "BASS") for ALL 4 Helmets!
    private static let dropGlyphs: [Character: [String]] = [
        "D": [
            "####.",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "####."
        ],
        "R": [
            "####.",
            "#...#",
            "#...#",
            "####.",
            "#.#..",
            "#..#.",
            "#...#"
        ],
        "O": [
            ".###.",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            ".###."
        ],
        "P": [
            "####.",
            "#...#",
            "#...#",
            "####.",
            "#....",
            "#....",
            "#...."
        ],
        "T": [
            "#####",
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            "..#.."
        ],
        "H": [
            "#...#",
            "#...#",
            "#...#",
            "#####",
            "#...#",
            "#...#",
            "#...#"
        ],
        "E": [
            "#####",
            "#....",
            "#....",
            "####.",
            "#....",
            "#....",
            "#####"
        ],
        "B": [
            "####.",
            "#...#",
            "#...#",
            "####.",
            "#...#",
            "#...#",
            "####."
        ],
        "A": [
            ".###.",
            "#...#",
            "#...#",
            "#####",
            "#...#",
            "#...#",
            "#...#"
        ],
        "S": [
            ".####",
            "#....",
            "#....",
            ".###.",
            "....#",
            "....#",
            "####."
        ]
    ]

    private func renderDropTextVisorTextures(config: WallpaperConfig, activeFlavor: SugarPopFlavor, isRed: Bool, nightDim: Double) {
        let isPinkVisor = (loadedModel == "singer" || loadedModel == "pop")
        ledPixels.withUnsafeMutableBytes { dst in
            (isRed ? ledBaseRed : (isPinkVisor ? ledBasePink : ledBaseBlue)).withUnsafeBytes { src in
                dst.copyMemory(from: src)
            }
        }
        reflPixels.withUnsafeMutableBytes { ptr in
            _ = memset(ptr.baseAddress!, 0, ptr.count)
        }

        let words = ["DROP", "THE", "BASS"]
        let word = words[max(0, min(2, dropTextStep))]
        let chars = Array(word)
        let glyphW = 5
        let glyphH = 7
        let gapCols = 1
        let totalCols = chars.count * glyphW + max(0, chars.count - 1) * gapCols

        // Calibrated panoramic visor framing per character (crisp, dead-center, zero cheek distortion!)
        let baseUStep: Double
        let baseVStep: Double
        let vCenter: Double
        let baseDotR: Double
        if loadedModel == "pop" {
            baseUStep = 0.0222; baseVStep = 0.056; vCenter = 0.495; baseDotR = 2.60
        } else if loadedModel == "singer" {
            baseUStep = 0.0228; baseVStep = 0.055; vCenter = 0.545; baseDotR = 2.55
        } else if loadedModel == "poupou" {
            baseUStep = 0.0230; baseVStep = 0.056; vCenter = 0.505; baseDotR = 2.65
        } else {
            baseUStep = 0.0236; baseVStep = 0.056; vCenter = 0.520; baseDotR = 2.65
        }

        // Punchy beat-entry scale + smooth entry/exit envelope
        let fadeIn  = min(1.0, dropTextStepAge / 0.045)
        let fadeOut = 1.0 - dropTextFadeOut
        let env = fadeIn * fadeOut
        let punch = 1.0 + dropTextPulse * 0.055
        let uStep = baseUStep * punch
        let vStep = baseVStep * punch
        let startU = 0.5 - Double(totalCols - 1) * 0.5 * uStep

        let sxR = Double(reflW) / Double(texW)
        let syR = Double(reflH) / Double(texH)
        let glassGhostOffsetX = -headYaw * 8.0
        let glassGhostOffsetY = -1.8 - headPitch * 6.0

        // Active signature palette (respects DJ cyan, Singer rose, all 10 Sugar Pop Run flavors, and Rouge Sanction!)
        let bR: Double; let bG: Double; let bB: Double
        let hR: Double; let hG: Double; let hB: Double
        let cR: Double; let cG: Double; let cB: Double
        let rfR: Double; let rfG: Double; let rfB: Double
        if isRed {
            bR = 1.0; bG = 0.06; bB = 0.02
            hR = 1.0; hG = 0.48; hB = 0.28
            cR = 1.0; cG = 0.80; cB = 0.65
            rfR = 0.20; rfG = 0.025; rfB = 0.01
        } else if loadedModel == "poupou" || loadedModel == "pop" {
            bR = activeFlavor.ledBody.0; bG = activeFlavor.ledBody.1; bB = activeFlavor.ledBody.2
            hR = activeFlavor.ledHot.0;  hG = activeFlavor.ledHot.1;  hB = activeFlavor.ledHot.2
            cR = activeFlavor.ledCore.0; cG = activeFlavor.ledCore.1; cB = activeFlavor.ledCore.2
            rfR = activeFlavor.ledRefl.0; rfG = activeFlavor.ledRefl.1; rfB = activeFlavor.ledRefl.2
        } else if loadedModel == "singer" {
            bR = 1.0; bG = 0.08; bB = 0.52
            hR = 1.0; hG = 0.46; hB = 0.80
            cR = 1.0; cG = 0.84; cB = 0.96
            rfR = 0.22; rfG = 0.03; rfB = 0.14
        } else {
            bR = 0.04; bG = 0.44; bB = 1.0
            hR = 0.42; hG = 0.88; hB = 1.0
            cR = 0.80; cG = 0.96; cB = 1.0
            rfR = 0.02; rfG = 0.10; rfB = 0.26
        }

        let hotMix = min(1.0, dropTextPulse * 0.88 + (dropTextStep == 2 ? 0.28 : 0.0))
        let colR = bR * (1.0 - hotMix) + hR * hotMix
        let colG = bG * (1.0 - hotMix) + hG * hotMix
        let colB = bB * (1.0 - hotMix) + hB * hotMix

        @inline(__always)
        func stampTextLED(uTex: Double, vFromBottom: Double, lum: Double, radius: Double) {
            let px = uTex * Double(texW)
            let py = (1.0 - vFromBottom) * Double(texH)
            let rpx = px * sxR
            let rpy = py * syR
            stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: radius, ry: radius, r: lum * colR, g: lum * colG, b: lum * colB)
            if lum > 0.35 {
                let coreGain = 0.65 + dropTextPulse * 0.35
                stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: radius * 0.46, ry: radius * 0.46, r: lum * coreGain * cR, g: lum * coreGain * cG, b: lum * coreGain * cB)
            }
            stampDot(&reflPixels, w: reflW, h: reflH, cx: rpx, cy: rpy, rx: 4.4, ry: 4.4, r: lum * rfR, g: lum * rfG, b: lum * rfB)
            stampDot(&reflPixels, w: reflW, h: reflH, cx: rpx + glassGhostOffsetX * sxR, cy: rpy + glassGhostOffsetY * syR, rx: 2.4, ry: 2.4, r: lum * (rfR + 0.02), g: lum * (rfG + 0.02), b: lum * (rfB + 0.02))
        }

        // Stamp crisp 5x7 matrix letters across the panoramic visor
        var colCursor = 0
        for ch in chars {
            guard let rows = Self.dropGlyphs[ch] else {
                colCursor += glyphW + gapCols
                continue
            }
            for r in 0..<glyphH {
                let rowChars = Array(rows[r])
                let vPos = vCenter + (Double(glyphH - 1) * 0.5 - Double(r)) * vStep
                for c in 0..<min(glyphW, rowChars.count) {
                    if rowChars[c] != "#" { continue }
                    let uPos = startU + Double(colCursor + c) * uStep
                    let lum = min(1.0, env * (0.86 + dropTextPulse * 0.24))
                    stampTextLED(uTex: uPos, vFromBottom: vPos, lum: lum, radius: baseDotR)
                }
            }
            colCursor += glyphW + gapCols
        }

        // Subtle bass-synced temple accent chevrons flanking "BASS" on step 2 for extra festival punch!
        if dropTextStep == 2 {
            let sideLum = min(1.0, env * (0.55 + dropTextPulse * 0.45 + kickEnergy * 0.25))
            for side in [-1.0, 1.0] {
                for r in 0..<5 {
                    let vPos = vCenter + (2.0 - Double(r)) * vStep * 0.85
                    let chevronOffset = abs(Double(r) - 2.0) * 0.011
                    let uPos = 0.5 + side * (0.335 + chevronOffset + dropTextPulse * 0.015)
                    stampTextLED(uTex: uPos, vFromBottom: vPos, lum: sideLum, radius: baseDotR * 0.85)
                }
            }
        }

        if let tex = ledTexture {
            ledPixels.withUnsafeBytes { ptr in
                tex.replace(region: MTLRegionMake2D(0, 0, texW, texH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: texW * 4)
            }
        }
        if let rTex = reflTexture {
            reflPixels.withUnsafeBytes { ptr in
                rTex.replace(region: MTLRegionMake2D(0, 0, reflW, reflH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: reflW * 4)
            }
        }

        var flavorLumNorm = 1.0
        if (loadedModel == "poupou" || loadedModel == "pop") && !isRed {
            let percLum = 0.2126 * activeFlavor.ledBody.0 + 0.7152 * activeFlavor.ledBody.1 + 0.0722 * activeFlavor.ledBody.2
            flavorLumNorm = max(0.48, min(1.0, 0.38 / max(0.25, percLum)))
        }
        let ledBri = max(0.20, min(1.60, config.ledBrightness)) * nightDim
        let baseGain = (loadedModel == "dj" || loadedModel == "poupou") ? (isRed ? 7.6 : 7.0) : (isRed ? 6.2 : 5.2)
        updateVisorGains(
            ledGain: baseGain * flavorLumNorm * ledBri * config.bloomStrength,
            reflGain: 1.45 * flavorLumNorm * ledBri * config.bloomStrength
        )
    }

    @inline(__always)
    private func updateVisorGains(ledGain: Double, reflGain: Double) {
        if abs(ledGain - lastLedGain) > 0.008 {
            lastLedGain = ledGain
            visorLedMaterial?.setValue(NSNumber(value: ledGain), forKey: "u_ledGain")
        }
        if abs(reflGain - lastGlassReflGain) > 0.008 {
            lastGlassReflGain = reflGain
            visorGlassMaterial?.setValue(NSNumber(value: reflGain), forKey: "u_glassReflGain")
        }
    }

    @inline(__always)
    private func stampDot(_ buf: inout [UInt8], w: Int, h: Int, cx: Double, cy: Double, rx: Double, ry: Double, r: Double, g: Double, b: Double) {
        let x0 = max(0, Int(floor(cx - rx - 1.0)))
        let x1 = min(w - 1, Int(ceil(cx + rx + 1.0)))
        let y0 = max(0, Int(floor(cy - ry - 1.0)))
        let y1 = min(h - 1, Int(ceil(cy + ry + 1.0)))
        guard x0 <= x1, y0 <= y1 else { return }
        let invRx = 1.0 / max(0.35, rx)
        let invRy = 1.0 / max(0.35, ry)
        for y in y0...y1 {
            let dy = (Double(y) + 0.5 - cy) * invRy
            let dy2 = dy * dy
            if dy2 >= 1.25 { continue }
            let rowOff = y * w * 4
            for x in x0...x1 {
                let dx = (Double(x) + 0.5 - cx) * invRx
                let d2 = dx * dx + dy2
                if d2 >= 1.0 { continue }
                // Crisp diode core with smooth anti-aliased falloff
                let wgt = (1.0 - d2) * (1.0 - d2 * 0.45)
                let idx = rowOff + x * 4
                let nr = Int(buf[idx + 0]) + Int(r * wgt * 255.0)
                let ng = Int(buf[idx + 1]) + Int(g * wgt * 255.0)
                let nb = Int(buf[idx + 2]) + Int(b * wgt * 255.0)
                buf[idx + 0] = UInt8(nr > 255 ? 255 : nr)
                buf[idx + 1] = UInt8(ng > 255 ? 255 : ng)
                buf[idx + 2] = UInt8(nb > 255 ? 255 : nb)
                buf[idx + 3] = 255
            }
        }
    }

    private func renderVisorTextures(config: WallpaperConfig, activeFlavor: SugarPopFlavor, eyeSweep: Double, bootSurge: Double, isRed: Bool, nightDim: Double) {
        // Fast memcpy of pre-baked unlit substrate + zero-clear reflection buffer (~0.002ms!)
        ledPixels.withUnsafeMutableBytes { dst in
            (isRed ? ledBaseRed : ledBaseBlue).withUnsafeBytes { src in
                dst.copyMemory(from: src)
            }
        }
        reflPixels.withUnsafeMutableBytes { ptr in
            _ = memset(ptr.baseAddress!, 0, ptr.count)
        }

        let idleBreath = 0.93 + 0.07 * sin(time * 1.85)
        let amp = config.gazeAmplitude
        let shiftU = max(-0.11, min(0.11, gazeX * 0.068 * amp))
        let shiftV = max(-0.10, min(0.10, gazeY * 0.060 * amp))
        let eqMix = eqActivity

        let minRow = (eqMix > 0.05 && config.eqStyle == "sculpted") ? -2 : 0
        let maxRow = (eqMix > 0.05 && config.eqStyle == "sculpted") ? 6 : 4

        let sxR = Double(reflW) / Double(texW)
        let syR = Double(reflH) / Double(texH)
        let glassGhostOffsetX = -headYaw * 8.0
        let glassGhostOffsetY = -1.8 - headPitch * 6.0

        for sideIdx in 0..<2 {
            let side = sideIdx == 0 ? -1.0 : 1.0
            let sideWink = (isWinking && sideIdx == winkSide) ? winkAmount : 0.0
            let effBlink = max(blinkAmount, sideWink)

            // Special Energy Chevron (> <) burst on DJ & Poupou during big drops / manual expression!
            if !bootActive && specialExprMix > 0.05 {
                let chevMask: [[Int]] = [
                    [0, 0, 0, 0, 0, 1, 1, 1, 0], // row 0 (bottom outer tail)
                    [0, 0, 0, 1, 1, 1, 0, 0, 0], // row 1
                    [0, 1, 1, 1, 0, 0, 0, 0, 0], // row 2
                    [1, 1, 1, 0, 0, 0, 0, 0, 0], // row 3 (sharp inner apex pointing to nose!)
                    [0, 1, 1, 1, 0, 0, 0, 0, 0], // row 4
                    [0, 0, 0, 1, 1, 1, 0, 0, 0], // row 5
                    [0, 0, 0, 0, 0, 1, 1, 1, 0], // row 6 (top outer tail)
                ]
                let pulse = 1.0 + 0.12 * sin(time * 12.0) + kickEnergy * 0.16
                let uCenter = 0.50 + side * 0.195 + shiftU
                let vCenter = 0.53 - shiftV
                for r in 0..<7 {
                    for c in 0..<9 {
                        if chevMask[r][c] == 0 { continue }
                        let uFrac = Double(c) / 8.0 // 0 = inner apex, 1 = outer tails
                        let vFrac = (Double(r) / 6.0) * 2.0 - 1.0
                        let uTex = uCenter + side * ((uFrac * 2.0 - 1.0) * 0.105 * pulse)
                        let vTop = 1.0 - (vCenter + vFrac * 0.145 * pulse)
                        let px = uTex * Double(texW)
                        let py = vTop * Double(texH)
                        let lum = min(1.0, specialExprMix * (0.90 + 0.25 * pulse))
                        let isHot = (c <= 2)
                        if isRed {
                            stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: 2.7, ry: 2.7, r: lum, g: lum * (isHot ? 0.48 : 0.08), b: lum * (isHot ? 0.26 : 0.02))
                            stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: 1.3, ry: 1.3, r: lum, g: lum * 0.78, b: lum * 0.62)
                            stampDot(&reflPixels, w: reflW, h: reflH, cx: px * sxR, cy: py * syR, rx: 4.4, ry: 4.4, r: lum * 0.18, g: lum * 0.02, b: lum * 0.01)
                        } else if loadedModel == "poupou" {
                            let fl = activeFlavor
                            let body = isHot ? fl.ledHot : fl.ledBody
                            stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: 2.7, ry: 2.7, r: lum * body.0, g: lum * body.1, b: lum * body.2)
                            stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: 1.3, ry: 1.3, r: lum * fl.ledCore.0, g: lum * fl.ledCore.1, b: lum * fl.ledCore.2)
                            stampDot(&reflPixels, w: reflW, h: reflH, cx: px * sxR, cy: py * syR, rx: 4.4, ry: 4.4, r: lum * fl.ledRefl.0, g: lum * fl.ledRefl.1, b: lum * fl.ledRefl.2)
                        } else {
                            stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: 2.7, ry: 2.7, r: lum * (isHot ? 0.42 : 0.06), g: lum * (isHot ? 0.88 : 0.46), b: lum)
                            stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: 1.3, ry: 1.3, r: lum * 0.76, g: lum * 0.96, b: lum)
                            stampDot(&reflPixels, w: reflW, h: reflH, cx: px * sxR, cy: py * syR, rx: 4.4, ry: 4.4, r: lum * 0.02, g: lum * 0.10, b: lum * 0.26)
                        }
                    }
                }
            }

            let baseVisMix = 1.0 - specialExprMix
            if baseVisMix <= 0.02 { continue }

            for c in 0..<eyeCols {
                let u = Double(c) / Double(eyeCols - 1)
                let bootResp = bootTachometerResponse(u: u)
                let colBoot = bootResp.alpha
                if colBoot <= 0.01 { continue }

                let energy = colEnergy[c]
                let peak = colPeak[c]
                let idleGlint = 0.94 + 0.06 * sin(time * 2.2 - u * 4.2 + side * 0.8)

                for r in minRow...maxRow {
                    let rnClamped = max(0.0, min(1.0, Double(r) / Double(baseRows - 1)))
                    let cStart = 4.2 * (1.0 - rnClamped) + (r < 0 ? Double(-r) * 1.15 : 0.0) + (r > 4 ? Double(r - 4) * 0.9 : 0.0)
                    let cEnd   = Double(eyeCols - 1) - 1.35 * rnClamped - (r > 4 ? Double(r - 4) * 0.8 : 0.0)
                    if Double(c) < cStart - 0.15 || Double(c) > cEnd + 0.15 { continue }

                    let inIdle = (r >= 0 && r <= 4)
                    let idleAlpha = inIdle ? (idleBreath * idleGlint) : 0.0

                    var eqAlpha = 0.0
                    var isHot = false

                    if eqMix > 0.01 {
                        if config.eqStyle == "sculpted" {
                            let rowFromBottom = Double(4 - r)
                            if r <= 4 {
                                let activeH = 1.65 + energy * 4.85
                                if rowFromBottom <= activeH {
                                    let topness = rowFromBottom / max(1.0, activeH)
                                    eqAlpha = 0.62 + 0.38 * min(1.0, energy * 0.8 + topness * 0.45)
                                    if rowFromBottom >= activeH - 0.9 && energy > 0.45 { isHot = true }
                                } else if inIdle {
                                    eqAlpha = 0.10
                                }
                                let peakH = 1.65 + peak * 4.85
                                if abs(rowFromBottom - peakH) < 0.55 && peak > 0.35 {
                                    eqAlpha = max(eqAlpha, 0.92)
                                    isHot = true
                                }
                            } else if r == 5 && u < 0.55 && kickEnergy > 0.42 {
                                eqAlpha = (kickEnergy - 0.42) * 0.75 * (1.0 - u / 0.55)
                            }
                        } else if inIdle {
                            let span = max(1.0, cEnd - cStart)
                            let pRow = max(0.0, min(1.0, (Double(c) - cStart) / span))
                            let rEng = rowEnergy[r]
                            let rPk = rowPeak[r]
                            let reach = 0.08 + min(0.95, rEng * 0.94)
                            let peakReach = 0.08 + min(0.95, rPk * 0.94)

                            if pRow <= reach {
                                let tipP = pRow / max(0.08, reach)
                                eqAlpha = 0.62 + 0.42 * tipP
                                if pRow >= reach - 0.11 && rEng > 0.25 { isHot = true }
                            } else {
                                eqAlpha = 0.085
                            }
                            if abs(pRow - peakReach) < 0.055 && rPk > 0.18 {
                                eqAlpha = max(eqAlpha, 0.96)
                                isHot = true
                            }
                        }
                    }

                    let baseAlpha = (idleAlpha * (1.0 - eqMix) + eqAlpha * eqMix) * colBoot * baseVisMix
                    var alpha = baseAlpha
                    if chargeEyeMix > 0.01 && !bootActive {
                        if inIdle {
                            // Shape-filling emerald green charge bar along slanted eye (inner nose u=0 -> outer temple u=1)!
                            let edgeW = 0.09
                            let filled: Double
                            if u <= chargeFillProgress - edgeW {
                                filled = 0.92 + chargePulseBoost
                            } else if u <= chargeFillProgress {
                                filled = 1.15 + chargePulseBoost
                                isHot = true
                            } else if u <= chargeFillProgress + edgeW {
                                let frac = 1.0 - (u - chargeFillProgress) / edgeW
                                filled = 0.14 + 0.85 * frac
                            } else {
                                filled = 0.14 // Crisp dim emerald eye silhouette waiting to fill
                            }
                            alpha = baseAlpha * (1.0 - chargeEyeMix) + filled * chargeEyeMix
                        } else {
                            alpha = baseAlpha * (1.0 - chargeEyeMix)
                        }
                    }
                    if alpha < 0.025 { continue }
                    if bootResp.hot > 0.42 { isHot = true }

                    let rn = Double(r) / Double(baseRows - 1)
                    let rowSlant = side * (0.5 - rn) * 0.012
                    let uTex = 0.50 + side * (0.068 + u * 0.315) + rowSlant + shiftU

                    let gazeTilt = gazeX * side * 0.014 * amp * u
                    let vMid = 0.45 + 0.24 * pow(u, 1.15) - shiftV - gazeTilt
                    let compress = (1.0 - focusAmount * 0.24) * (1.0 - effBlink * 0.92)
                    let spread = 0.185 * (0.94 + 0.12 * u) * compress
                    let blinkDrop = effBlink * 0.042
                    // MTLTexture row 0 is top of image (v=0), matching export_3d_asset.py (1.0 - vf)
                    let vTexTop = 1.0 - (vMid - blinkDrop + (0.5 - rn) * spread)

                    let px = uTex * Double(texW)
                    let py = vTexTop * Double(texH)
                    let dotR = 2.65
                    let dotRY = dotR * (1.0 - effBlink * 0.35)
                    let lum = min(1.0, alpha * (1.0 + bootSurge + bootResp.hot * 0.42 + kickEnergy * 0.18 + chargePulseBoost * 0.45))

                    // A) Razor-sharp recessed diode stamped into 512x256 MTLTexture (with smooth Charge Emerald blend!)
                    let rpx = px * sxR
                    let rpy = py * syR
                    var bR = 0.0, bG = 0.0, bB = 0.0
                    var cR = 0.0, cG = 0.0, cB = 0.0
                    var rfR = 0.0, rfG = 0.0, rfB = 0.0
                    if isRed {
                        bR = 1.0; bG = isHot ? 0.42 : 0.05; bB = isHot ? 0.22 : 0.015
                        cR = 1.0; cG = 0.72; cB = 0.55
                        rfR = 0.18; rfG = 0.02; rfB = 0.006
                    } else if loadedModel == "poupou" {
                        let body = isHot ? activeFlavor.ledHot : activeFlavor.ledBody
                        bR = body.0; bG = body.1; bB = body.2
                        cR = activeFlavor.ledCore.0; cG = activeFlavor.ledCore.1; cB = activeFlavor.ledCore.2
                        rfR = activeFlavor.ledRefl.0; rfG = activeFlavor.ledRefl.1; rfB = activeFlavor.ledRefl.2
                    } else {
                        bR = isHot ? 0.36 : 0.03; bG = isHot ? 0.84 : 0.38; bB = 1.0
                        cR = 0.72; cG = 0.94; cB = 1.0
                        rfR = 0.015; rfG = 0.08; rfB = 0.24
                    }
                    if chargeEyeMix > 0.01 {
                        let cm = chargeEyeMix
                        let gBody = isHot ? SugarPopFlavor.chargeGreen.ledHot : SugarPopFlavor.chargeGreen.ledBody
                        let gCore = SugarPopFlavor.chargeGreen.ledCore
                        let gRefl = SugarPopFlavor.chargeGreen.ledRefl
                        bR = bR * (1.0 - cm) + gBody.0 * cm
                        bG = bG * (1.0 - cm) + gBody.1 * cm
                        bB = bB * (1.0 - cm) + gBody.2 * cm
                        cR = cR * (1.0 - cm) + gCore.0 * cm
                        cG = cG * (1.0 - cm) + gCore.1 * cm
                        cB = cB * (1.0 - cm) + gCore.2 * cm
                        rfR = rfR * (1.0 - cm) + gRefl.0 * cm
                        rfG = rfG * (1.0 - cm) + gRefl.1 * cm
                        rfB = rfB * (1.0 - cm) + gRefl.2 * cm
                    }
                    stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: dotR, ry: dotRY, r: lum * bR, g: lum * bG, b: lum * bB)
                    if lum > 0.3 {
                        stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: dotR * 0.48, ry: dotRY * 0.48, r: lum * cR, g: lum * cG, b: lum * cB)
                    }
                    stampDot(&reflPixels, w: reflW, h: reflH, cx: rpx, cy: rpy, rx: 4.5, ry: 4.5, r: lum * rfR, g: lum * rfG, b: lum * rfB)
                    stampDot(&reflPixels, w: reflW, h: reflH, cx: rpx + glassGhostOffsetX * sxR, cy: rpy + glassGhostOffsetY * syR, rx: 2.5, ry: 2.5, r: lum * (rfR + 0.02), g: lum * (rfG + 0.03), b: lum * (rfB + 0.03))
                }
            }
        }

        // Direct in-place GPU texture update (zero allocations, zero mipmap rebuilds!)
        if let tex = ledTexture {
            ledPixels.withUnsafeBytes { ptr in
                tex.replace(region: MTLRegionMake2D(0, 0, texW, texH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: texW * 4)
            }
        }
        if let rTex = reflTexture {
            reflPixels.withUnsafeBytes { ptr in
                rTex.replace(region: MTLRegionMake2D(0, 0, reflW, reflH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: reflW * 4)
            }
        }

        var flavorLumNorm = 1.0
        if !isRed && loadedModel == "poupou" {
            let percLum = 0.2126 * activeFlavor.ledBody.0 + 0.7152 * activeFlavor.ledBody.1 + 0.0722 * activeFlavor.ledBody.2
            flavorLumNorm = max(0.46, min(1.0, 0.36 / max(0.25, percLum)))
        }
        if chargeEyeMix > 0.01 {
            // Keep bright charging emerald diode dots razor-sharp!
            flavorLumNorm = flavorLumNorm * (1.0 - chargeEyeMix) + 0.56 * chargeEyeMix
        }
        let ledBri = max(0.20, min(1.60, config.ledBrightness)) * nightDim
        updateVisorGains(
            ledGain: (isRed ? 7.8 : 7.4) * flavorLumNorm * ledBri * config.bloomStrength,
            reflGain: 1.55 * flavorLumNorm * ledBri * config.bloomStrength
        )
    }

    // MARK: - Singer Large Expressive Polar-Arc Inverted-U (∩ ∩) Pink LEDs + Subtle // Blush + Horizon / Sculpted EQ
    private func renderSingerVisorTextures(config: WallpaperConfig, eyeSweep: Double, bootSurge: Double, isRed: Bool, nightDim: Double) {
        ledPixels.withUnsafeMutableBytes { dst in
            (isRed ? ledBaseRed : ledBasePink).withUnsafeBytes { src in
                dst.copyMemory(from: src)
            }
        }
        reflPixels.withUnsafeMutableBytes { ptr in
            _ = memset(ptr.baseAddress!, 0, ptr.count)
        }

        let idleBreath = 0.93 + 0.07 * sin(time * 1.85)
        let amp = config.gazeAmplitude
        let shiftU = max(-0.08, min(0.08, gazeX * 0.052 * amp))
        let shiftV = max(-0.08, min(0.08, gazeY * 0.048 * amp))
        let eqMix = eqActivity

        let sxR = Double(reflW) / Double(texW)
        let syR = Double(reflH) / Double(texH)
        let glassGhostOffsetX = -headYaw * 8.0
        let glassGhostOffsetY = -1.8 - headPitch * 6.0

        let compressY = (1.0 - focusAmount * 0.22) * (1.0 - blinkAmount * 0.90)
        let blinkDrop = blinkAmount * 0.055

        @inline(__always)
        func stampSingerLED(uTex: Double, vFromBottom: Double, dotR: Double, lum: Double, isHot: Bool, useChargeGreen: Bool = false) {
            let px = uTex * Double(texW)
            let py = (1.0 - vFromBottom) * Double(texH)
            let dotRY = dotR * (1.0 - blinkAmount * 0.35)
            var bR = 1.0, bG = isHot ? 0.62 : 0.11, bB = isHot ? 0.88 : 0.55
            var cR = 1.0, cG = 0.76, cB = 0.92
            var rfR = 0.18, rfG = 0.03, rfB = 0.11
            if isRed {
                bR = 1.0; bG = isHot ? 0.42 : 0.05; bB = isHot ? 0.22 : 0.015
                cR = 1.0; cG = 0.72; cB = 0.55
                rfR = 0.14; rfG = 0.018; rfB = 0.006
            }
            if useChargeGreen && chargeEyeMix > 0.01 {
                let cm = chargeEyeMix
                let gBody = isHot ? SugarPopFlavor.chargeGreen.ledHot : SugarPopFlavor.chargeGreen.ledBody
                let gCore = SugarPopFlavor.chargeGreen.ledCore
                let gRefl = SugarPopFlavor.chargeGreen.ledRefl
                bR = bR * (1.0 - cm) + gBody.0 * cm
                bG = bG * (1.0 - cm) + gBody.1 * cm
                bB = bB * (1.0 - cm) + gBody.2 * cm
                cR = cR * (1.0 - cm) + gCore.0 * cm
                cG = cG * (1.0 - cm) + gCore.1 * cm
                cB = cB * (1.0 - cm) + gCore.2 * cm
                rfR = rfR * (1.0 - cm) + gRefl.0 * cm
                rfG = rfG * (1.0 - cm) + gRefl.1 * cm
                rfB = rfB * (1.0 - cm) + gRefl.2 * cm
            }
            stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: dotR, ry: dotRY, r: lum * bR, g: lum * bG, b: lum * bB)
            if lum > 0.3 {
                stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: dotR * 0.44, ry: dotRY * 0.44, r: lum * cR, g: lum * cG, b: lum * cB)
            }

            let rpx = px * sxR
            let rpy = py * syR
            stampDot(&reflPixels, w: reflW, h: reflH, cx: rpx, cy: rpy, rx: 4.0, ry: 4.0, r: lum * rfR, g: lum * rfG, b: lum * rfB)
            stampDot(&reflPixels, w: reflW, h: reflH, cx: rpx + glassGhostOffsetX * sxR, cy: rpy + glassGhostOffsetY * syR, rx: 2.2, ry: 2.2, r: lum * (rfR + 0.02), g: lum * (rfG + 0.03), b: lum * (rfB + 0.03))
        }

        // EXACT 11x6 orthogonal micro-LED pixel-matrix inverted-U (∩ ∩):
        // Inner opening widened by +1 pixel (5px hollow gap), extending the arch bridge 1px inward toward the nose!
        let eyeMask: [[Int]] = [
            [1, 1, 1, 0, 0, 0, 0, 0, 1, 1, 1], // row 0 (bottom vertical legs: 5px inner gap)
            [1, 1, 1, 0, 0, 0, 0, 0, 1, 1, 1], // row 1
            [1, 1, 1, 0, 0, 0, 0, 0, 1, 1, 1], // row 2
            [1, 1, 1, 1, 0, 0, 0, 1, 1, 1, 1], // row 3 (arch inner transition: 3px opening)
            [0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0], // row 4 (arch bridge extended +1px)
            [0, 0, 0, 1, 1, 1, 1, 1, 0, 0, 0], // row 5 (rounded top crest extended +1px)
        ]
        let mCols = 11
        let mRows = 6
        let rxBase = 0.0889      // Exact +1 pixel column width at identical pixel pitch (outer edge stays fixed!)
        let ryBase = 0.265       // Exact eye height
        let vCenterBase = 0.418 - shiftV - blinkDrop  // Lowered by 1 pixel row (~0.052)

        let isOndesMode = (config.eqStyle == "sculpted")
        let midVocal = (rowEnergy[1] + rowEnergy[2]) * 0.5

        let heartMask: [[Int]] = [
            [0, 0, 0, 0, 1, 0, 0, 0, 0],
            [0, 0, 0, 1, 1, 1, 0, 0, 0],
            [0, 0, 1, 1, 1, 1, 1, 0, 0],
            [0, 1, 1, 1, 1, 1, 1, 1, 0],
            [1, 1, 1, 1, 1, 1, 1, 1, 1],
            [1, 1, 1, 1, 0, 1, 1, 1, 1],
            [0, 1, 1, 0, 0, 0, 1, 1, 0],
        ]

        for sideIdx in 0..<2 {
            let side = sideIdx == 0 ? -1.0 : 1.0
            let uCenter = 0.50 + side * 0.1371 + shiftU // Shifted inward by half-pitch so outer edge stays fixed & bridge grows toward nose!
            let sideWink = (isWinking && sideIdx == winkSide) ? winkAmount : 0.0
            let sideCompressY = compressY * (1.0 - sideWink * 0.86)

            // Special Joyful LED Hearts ♥ ♥ on Singer during drops / manual expression!
            if !bootActive && specialExprMix > 0.05 {
                let hPulse = 1.0 + 0.11 * sin(time * 9.5) + kickEnergy * 0.14
                for r in 0..<7 {
                    for c in 0..<9 {
                        if heartMask[r][c] == 0 { continue }
                        let dx = (Double(c) / 8.0) * 2.0 - 1.0
                        let dy = Double(r) / 6.0
                        let uTex = uCenter + side * (dx * rxBase * 0.96 * hPulse)
                        let vPos = vCenterBase - 0.02 + dy * ryBase * 1.02 * hPulse
                        let isCore = (r >= 2 && r <= 4 && c >= 3 && c <= 5)
                        stampSingerLED(uTex: uTex, vFromBottom: vPos, dotR: 2.35, lum: min(1.0, specialExprMix * (0.88 + 0.20 * hPulse)), isHot: isCore)
                    }
                }
            }
            let baseEyeMix = 1.0 - specialExprMix

            // MODE A ("Pulsation" / tag "horizon"): Eyes stay 100% iconic ∩ ∩, bounce & breathe with the beat,
            // glow dynamically from legs (bass) -> crest (vocals), sprout a radiant curved frequency crown around each arch,
            // and pulse iconic subtle // kawaii blush marks on sub-bass hits!
            // MODE B ("Ondes" / tag "sculpted"): Expressive ∩ ∩ eyes glide gracefully into the upper visor and smile-pulse
            // with kicks while a sleek 28-column mirrored vocal spectrum wave dances across the lower panoramic visor!
            let eyeScaleX: Double
            let eyeScaleY: Double
            let eyeOffsetV: Double
            if isOndesMode {
                eyeScaleX  = 1.0 - 0.08 * eqMix + kickEnergy * 0.035 * eqMix
                eyeScaleY  = (1.0 - 0.12 * eqMix) * (1.0 - kickEnergy * 0.10 * eqMix)
                eyeOffsetV = (0.115 + kickEnergy * 0.015) * eqMix
            } else {
                eyeScaleX  = 1.0 + kickEnergy * 0.055 * eqMix
                eyeScaleY  = 1.0 + (midVocal * 0.11 - kickEnergy * 0.04) * eqMix
                eyeOffsetV = (kickEnergy * 0.034 + earBassPulse * 0.016) * eqMix
            }

            let curRx = rxBase * eyeScaleX
            let curRy = ryBase * eyeScaleY
            let curV0 = vCenterBase + eyeOffsetV

            // 1) ALWAYS RENDER HER ICONIC 10x6 ∩ ∩ EYES INTEGRATED INTO THE AUDIO DYNAMICS!
            for r in 0..<mRows {
                let rowFrac = Double(r) / Double(mRows - 1) // 0 = legs (bass), 1 = top crest (vocals/highs)
                let bandIdx = min(4, max(0, (mRows - 1 - r) * 5 / mRows))
                let rEng = rowEnergy[bandIdx]
                let rPk  = rowPeak[bandIdx]

                for c in 0..<mCols {
                    if eyeMask[r][c] == 0 { continue }

                    let p = Double(c) / Double(mCols - 1) // 0 = center nose side, 1 = outer temple side
                    let bootResp = bootTachometerResponse(u: p)
                    let colBoot = bootResp.alpha
                    if colBoot <= 0.01 { continue }

                    let idleGlint = 0.94 + 0.06 * sin(time * 2.2 - p * 4.2 + side * 0.8)
                    let idleAlpha = idleBreath * idleGlint
                    var eqAlpha = idleAlpha
                    var isHot = bootResp.hot > 0.42

                    if eqMix > 0.01 && !bootActive {
                        if isOndesMode {
                            // Mode "Ondes": Eyes stay vividly lit & expressive, shimmering smoothly with vocal energy & kicks!
                            let shimmer = 0.84 + 0.16 * sin(time * 4.4 - p * 5.0 + rowFrac * 2.2)
                            eqAlpha = min(1.0, (0.74 + 0.28 * midVocal + kickEnergy * 0.22) * shimmer)
                            if rowFrac >= 0.78 && (midVocal > 0.42 || kickEnergy > 0.48) { isHot = true }
                        } else {
                            // Mode "Pulsation": Vertical arch energy wave (legs=bass -> crest=vocals) keeping ∩ ∩ 100% readable!
                            let archFill = 0.25 + min(0.95, rEng * 0.85 + earBassPulse * 0.35)
                            let legToCrestBoost = (rowFrac <= archFill) ? (0.72 + 0.32 * min(1.0, rEng * 0.9 + rowFrac * 0.35)) : 0.48
                            eqAlpha = min(1.0, legToCrestBoost)
                            if (rowFrac >= archFill - 0.22 && rEng > 0.34) || (rPk > 0.58 && rowFrac >= 0.78) {
                                isHot = true
                            }
                        }
                    }

                    let baseAlpha = (idleAlpha * (1.0 - eqMix) + eqAlpha * eqMix) * colBoot * baseEyeMix
                    var alpha = baseAlpha
                    if chargeEyeMix > 0.01 && !bootActive {
                        // Shape-filling emerald green charge rising from bottom arch legs (rowFrac=0) -> top crest (rowFrac=1)!
                        let edgeH = 0.18
                        let filled: Double
                        if rowFrac <= chargeFillProgress - edgeH {
                            filled = 0.92 + chargePulseBoost
                        } else if rowFrac <= chargeFillProgress {
                            filled = 1.15 + chargePulseBoost
                            isHot = true
                        } else if rowFrac <= chargeFillProgress + edgeH {
                            let frac = 1.0 - (rowFrac - chargeFillProgress) / edgeH
                            filled = 0.14 + 0.84 * frac
                        } else {
                            filled = 0.14
                        }
                        alpha = baseAlpha * (1.0 - chargeEyeMix) + filled * chargeEyeMix
                    }
                    if alpha < 0.025 { continue }

                    let dx = p * 2.0 - 1.0
                    let uTex = uCenter + side * (dx * curRx)
                    let vPos = curV0 + rowFrac * curRy * sideCompressY
                    let lum = min(1.0, alpha * (1.0 + bootSurge + bootResp.hot * 0.42 + kickEnergy * 0.18 + chargePulseBoost * 0.40))
                    stampSingerLED(uTex: uTex, vFromBottom: vPos, dotR: isOndesMode ? (2.35 - 0.22 * eqMix) : 2.35, lum: lum, isHot: isHot, useChargeGreen: true)
                }
            }

            // 2A) MODE "PULSATION": Sleek concentric echo-arch contour lifting above each ∩ eye + clean // bass cheek blush!
            if !bootActive && !isOndesMode && eqMix > 0.03 {
                // Smooth 14-dot parallel neon echo-arch floating cleanly ABOVE each ∩ eye (zero spiky eyelashes!)
                let archDots = 14
                let crownCenterV = curV0 + curRy * 0.22 * compressY
                for k in 0..<archDots {
                    let frac = Double(k) / Double(archDots - 1) // 0 = inner arch shoulder .. 0.5 = crest .. 1 = outer shoulder
                    let theta = (0.10 + frac * 0.80) * .pi       // Clean upper arc hugging the ∩ brow (18° .. 162°)
                    let binIdx = min(eyeCols - 1, Int(abs(frac * 2.0 - 1.0) * Double(eyeCols - 1)))
                    let eng = colEnergy[binIdx]
                    let pk  = colPeak[binIdx]

                    // Echo arch smoothly lifts outward with local frequency energy (tight & sleek when soft, radiant halo on vocals!)
                    let liftScale = 1.20 + eng * 0.26
                    let haloAlpha = (0.22 + 0.78 * min(1.0, eng * 1.15)) * eqMix * (1.0 - blinkAmount * 0.85)
                    if haloAlpha > 0.04 {
                        let uTex = uCenter - side * cos(theta) * (curRx * liftScale)
                        let vPos = crownCenterV + sin(theta) * (curRy * 0.90 * liftScale) * compressY
                        if vPos > 0.10 && vPos < 0.90 {
                            stampSingerLED(uTex: uTex, vFromBottom: vPos, dotR: 1.85, lum: min(1.0, haloAlpha * (0.88 + kickEnergy * 0.18)), isHot: eng > 0.55)
                        }
                    }

                    // Crisp floating peak-hold spark hovering softly above the echo arch on strong transients
                    if pk > 0.36 {
                        let pkScale = 1.24 + pk * 0.36
                        let pkAlpha = min(0.92, (pk - 0.30) * 1.35) * eqMix * (1.0 - blinkAmount * 0.85)
                        let uPk = uCenter - side * cos(theta) * (curRx * pkScale)
                        let vPk = crownCenterV + sin(theta) * (curRy * 0.90 * pkScale) * compressY
                        if pkAlpha > 0.05 && vPk > 0.10 && vPk < 0.92 {
                            stampSingerLED(uTex: uPk, vFromBottom: vPk, dotR: 1.55, lum: pkAlpha, isHot: true)
                        }
                    }
                }

                // Iconic // cheek blush emotion strokes — active in NORMAL (idle) mode AND pulsing dynamically on bass in EQ!
                // (Moved outside the Pulsation-only block below so they appear consistently in normal & EQ modes!)
            }

            // Iconic // cheek blush micro-LEDs cleanly below & outside each outer eye corner (Normal + EQ modes!)
            let blushBoot = bootActive ? bootTachometerResponse(u: 1.0).alpha : 1.0
            let idleBlush = 0.72 * idleBreath
            let eqBlush   = 0.34 + 0.66 * earBassPulse
            let blushAlpha = (idleBlush * (1.0 - eqMix) + eqBlush * eqMix) * blushBoot * (1.0 - blinkAmount * 0.78)
            if blushAlpha > 0.05 {
                let blushHot = (!bootActive && eqMix > 0.1 && earBassPulse > 0.58)
                for slash in 0..<2 {
                    let su = uCenter + side * (curRx * 1.02 + Double(slash) * 0.025)
                    let sv = curV0 - 0.102
                    for dot in 0..<3 {
                        let df = Double(dot)
                        let du = su + side * (df * 0.0085)
                        let dv = sv + df * 0.023
                        stampSingerLED(uTex: du, vFromBottom: dv, dotR: 1.75, lum: min(1.0, blushAlpha * (1.0 + bootSurge)), isHot: blushHot)
                    }
                }
            }

            // 2B) MODE "ONDES": Sleek Architectural Mirrored Vocal Soundwave Ribbon across the lower panoramic visor!
            if !bootActive && isOndesMode && eqMix > 0.03 {
                let waveCols = 16
                for c in 0..<waveCols {
                    let uNorm = Double(c) / Double(waveCols - 1) // 0 = center nose bridge .. 1 = outer temple
                    let binIdx = min(eyeCols - 1, Int(pow(uNorm, 1.15) * Double(eyeCols - 1)))
                    let eng = colEnergy[binIdx]
                    let pk  = colPeak[binIdx]

                    // Refined low-profile stereo vocal envelope with generous obsidian breathing room below the ∩ ∩ eyes!
                    let envelope = 1.0 - 0.45 * (uNorm * uNorm)
                    let maxHalfRows = 2.8 * envelope
                    let activeHalf = 0.25 + min(maxHalfRows, eng * (3.0 * envelope))
                    let peakHalf   = 0.25 + min(maxHalfRows, pk * (3.0 * envelope))

                    // Seamless continuous stereo horizon across the lower panoramic visor (no center break!)
                    let uTex = 0.50 + side * (0.009 + uNorm * 0.275) + shiftU * 0.55
                    let baseV = 0.215 + 0.022 * (uNorm * uNorm) - shiftV * 0.45

                    for stepIdx in -3...3 {
                        let dist = abs(Double(stepIdx))
                        var a = 0.0
                        var hot = false
                        if dist <= activeHalf {
                            let centerWeight = 1.0 - (dist / max(1.0, activeHalf)) * 0.45
                            a = (0.46 + 0.54 * centerWeight) * (0.52 + 0.48 * min(1.0, eng * 1.1))
                            if dist >= activeHalf - 0.65 && eng > 0.36 { hot = true }
                        }
                        if abs(dist - peakHalf) < 0.45 && pk > 0.28 && stepIdx != 0 {
                            a = max(a, 0.92)
                            hot = true
                        }
                        if stepIdx == 0 {
                            a = max(a, 0.30) // Fine luminous studio baseline filament
                        }
                        let alpha = a * eqMix
                        if alpha < 0.035 { continue }

                        let vPos = baseV + Double(stepIdx) * 0.028
                        if vPos < 0.06 || vPos > 0.40 { continue }
                        stampSingerLED(uTex: uTex, vFromBottom: vPos, dotR: (stepIdx == 0 ? 1.65 : 1.78), lum: min(1.0, alpha * (1.0 + kickEnergy * 0.16)), isHot: hot)
                    }
                }
            }
        }

        if let tex = ledTexture {
            ledPixels.withUnsafeBytes { ptr in
                tex.replace(region: MTLRegionMake2D(0, 0, texW, texH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: texW * 4)
            }
        }
        if let rTex = reflTexture {
            reflPixels.withUnsafeBytes { ptr in
                rTex.replace(region: MTLRegionMake2D(0, 0, reflW, reflH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: reflW * 4)
            }
        }

        let chargeNorm = 1.0 * (1.0 - chargeEyeMix) + 0.65 * chargeEyeMix
        let ledBri = max(0.20, min(1.60, config.ledBrightness)) * nightDim * chargeNorm
        updateVisorGains(
            ledGain: (isRed ? 6.2 : 4.6) * ledBri * config.bloomStrength,
            reflGain: 1.25 * ledBri * config.bloomStrength
        )
    }

    // MARK: - Pop 11 Wide Chibi Visor: Sleek Crescent ⌒ ⌒ Eyes + 3 Tailored EQ Modes (Arcs / Aurore / Tempes)
    private func renderPopVisorTextures(config: WallpaperConfig, activeFlavor: SugarPopFlavor, eyeSweep: Double, bootSurge: Double, isRed: Bool, nightDim: Double) {
        ledPixels.withUnsafeMutableBytes { dst in
            (isRed ? ledBaseRed : ledBasePink).withUnsafeBytes { src in
                dst.copyMemory(from: src)
            }
        }
        reflPixels.withUnsafeMutableBytes { ptr in
            _ = memset(ptr.baseAddress!, 0, ptr.count)
        }

        let idleBreath = 0.93 + 0.07 * sin(time * 1.85)
        let amp = config.gazeAmplitude
        let shiftU = max(-0.07, min(0.07, gazeX * 0.046 * amp))
        let shiftV = max(-0.07, min(0.07, gazeY * 0.042 * amp))
        let eqMix = eqActivity

        let sxR = Double(reflW) / Double(texW)
        let syR = Double(reflH) / Double(texH)
        let glassGhostOffsetX = -headYaw * 8.0
        let glassGhostOffsetY = -1.8 - headPitch * 6.0

        let compressY = (1.0 - focusAmount * 0.22) * (1.0 - blinkAmount * 0.90)
        let blinkDrop = blinkAmount * 0.050

        @inline(__always)
        func stampPopLED(uTex: Double, vFromBottom: Double, dotR: Double, lum: Double, isHot: Bool, cyanTint: Double = 0.0, useChargeGreen: Bool = false) {
            let px = uTex * Double(texW)
            let py = (1.0 - vFromBottom) * Double(texH)
            let dotRY = dotR * (1.0 - blinkAmount * 0.35)
            var rBody = 1.0, gBody = 0.11, bBody = 0.55
            var rCore = 1.0, gCore = 0.76, bCore = 0.92
            var rr = 0.18, rg = 0.03, rb = 0.11
            if isRed {
                rBody = 1.0; gBody = isHot ? 0.42 : 0.05; bBody = isHot ? 0.22 : 0.015
                rCore = 1.0; gCore = 0.72; bCore = 0.55
                rr = 0.14; rg = 0.018; rb = 0.006
            } else {
                let ct = max(0.0, min(1.0, cyanTint))
                let baseCol = isHot ? activeFlavor.ledHot : activeFlavor.ledBody
                rBody = baseCol.0 * (1.0 - ct) + 0.16 * ct
                gBody = baseCol.1 * (1.0 - ct) + 0.78 * ct
                bBody = baseCol.2 * (1.0 - ct) + 1.00 * ct
                rCore = activeFlavor.ledCore.0 * (1.0 - ct) + 0.65 * ct
                gCore = activeFlavor.ledCore.1 * (1.0 - ct) + 0.96 * ct
                bCore = activeFlavor.ledCore.2 * (1.0 - ct) + 1.00 * ct
                rr = activeFlavor.ledRefl.0 * (1.0 - ct) + 0.02 * ct
                rg = activeFlavor.ledRefl.1 * (1.0 - ct) + 0.14 * ct
                rb = activeFlavor.ledRefl.2 * (1.0 - ct) + 0.22 * ct
            }
            if useChargeGreen && chargeEyeMix > 0.01 {
                let cm = chargeEyeMix
                let gB = isHot ? SugarPopFlavor.chargeGreen.ledHot : SugarPopFlavor.chargeGreen.ledBody
                let gC = SugarPopFlavor.chargeGreen.ledCore
                let gR = SugarPopFlavor.chargeGreen.ledRefl
                rBody = rBody * (1.0 - cm) + gB.0 * cm
                gBody = gBody * (1.0 - cm) + gB.1 * cm
                bBody = bBody * (1.0 - cm) + gB.2 * cm
                rCore = rCore * (1.0 - cm) + gC.0 * cm
                gCore = gCore * (1.0 - cm) + gC.1 * cm
                bCore = bCore * (1.0 - cm) + gC.2 * cm
                rr = rr * (1.0 - cm) + gR.0 * cm
                rg = rg * (1.0 - cm) + gR.1 * cm
                rb = rb * (1.0 - cm) + gR.2 * cm
            }
            stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: dotR, ry: dotRY, r: lum * rBody, g: lum * gBody, b: lum * bBody)
            if lum > 0.3 {
                stampDot(&ledPixels, w: texW, h: texH, cx: px, cy: py, rx: dotR * 0.44, ry: dotRY * 0.44, r: lum * rCore, g: lum * gCore, b: lum * bCore)
            }
            let rpx = px * sxR
            let rpy = py * syR
            stampDot(&reflPixels, w: reflW, h: reflH, cx: rpx, cy: rpy, rx: 4.0, ry: 4.0, r: lum * rr, g: lum * rg, b: lum * rb)
            stampDot(&reflPixels, w: reflW, h: reflH, cx: rpx + glassGhostOffsetX * sxR, cy: rpy + glassGhostOffsetY * syR, rx: 2.2, ry: 2.2, r: lum * (rr + 0.02), g: lum * (rg + 0.03), b: lum * (rb + 0.03))
        }

        // Sleek wide chibi smiling crescent matrix (13x5) tailored specifically for Pop 11's wide horizontal ski-goggle visor!
        let popEyeMask: [[Int]] = [
            [1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1], // row 0 (clean bottom crescent tips)
            [1, 1, 1, 1, 0, 0, 0, 0, 0, 1, 1, 1, 1], // row 1 (graceful arch rise)
            [0, 1, 1, 1, 1, 0, 0, 0, 1, 1, 1, 1, 0], // row 2 (sleek curved shoulders)
            [0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0], // row 3 (wide smiling upper bridge)
            [0, 0, 0, 0, 1, 1, 1, 1, 1, 0, 0, 0, 0], // row 4 (soft rounded crest)
        ]
        let mCols = 13
        let mRows = 5
        let rxBase = 0.110       // Sleek wide chibi crescent matching Pop 11.blend proportions
        let ryBase = 0.185       // Low graceful arch height (never tall/narrow horseshoe!)
        let vCenterBase = 0.500 - shiftV - blinkDrop

        let isAuroreMode = (config.eqStyle == "sculpted")
        let isTempesMode = (config.eqStyle == "temples")
        let isArcsMode   = (!isAuroreMode && !isTempesMode)
        let midVocal = (rowEnergy[1] + rowEnergy[2]) * 0.5
        let highAir  = rowEnergy[0]

        let heartMask: [[Int]] = [
            [0, 0, 0, 0, 1, 0, 0, 0, 0],
            [0, 0, 0, 1, 1, 1, 0, 0, 0],
            [0, 0, 1, 1, 1, 1, 1, 0, 0],
            [0, 1, 1, 1, 1, 1, 1, 1, 0],
            [1, 1, 1, 1, 1, 1, 1, 1, 1],
            [1, 1, 1, 1, 0, 1, 1, 1, 1],
            [0, 1, 1, 0, 0, 0, 1, 1, 0],
        ]

        for sideIdx in 0..<2 {
            let side = sideIdx == 0 ? -1.0 : 1.0
            let uCenter = 0.50 + side * 0.162 + shiftU
            let sideWink = (isWinking && sideIdx == winkSide) ? winkAmount : 0.0
            let sideCompressY = compressY * (1.0 - sideWink * 0.86)

            // Special Joyful LED Hearts ♥ ♥ on Pop during musical drops or manual trigger (inspired by Cœurs.001!)
            if !bootActive && specialExprMix > 0.05 {
                let hPulse = 1.0 + 0.12 * sin(time * 9.5) + kickEnergy * 0.14
                for r in 0..<7 {
                    for c in 0..<9 {
                        if heartMask[r][c] == 0 { continue }
                        let dx = (Double(c) / 8.0) * 2.0 - 1.0
                        let dy = Double(r) / 6.0
                        let uTex = uCenter + side * (dx * rxBase * 0.86 * hPulse)
                        let vPos = vCenterBase - 0.04 + dy * (ryBase * 1.38) * hPulse
                        let isCore = (r >= 2 && r <= 4 && c >= 3 && c <= 5)
                        stampPopLED(uTex: uTex, vFromBottom: vPos, dotR: 2.25, lum: min(1.0, specialExprMix * (0.90 + 0.20 * hPulse)), isHot: isCore)
                    }
                }
            }
            let baseEyeMix = 1.0 - specialExprMix

            // Expressive eye dynamics tailored per mode (always keeping her adorable ⌒ ⌒ smile 100% pure!)
            let eyeScaleX: Double
            let eyeScaleY: Double
            let eyeOffsetV: Double
            if isArcsMode {
                // Mode "Arcs": The crescent eyes themselves dance & breathe with bass/vocals!
                eyeScaleX  = 1.0 + (kickEnergy * 0.068 + earBassPulse * 0.025) * eqMix
                eyeScaleY  = 1.0 + (midVocal * 0.18 - kickEnergy * 0.05) * eqMix
                eyeOffsetV = (kickEnergy * 0.036 + earBassPulse * 0.014) * eqMix
            } else if isAuroreMode {
                // Mode "Aurore": Clean serene smiling eyes slightly lifted to give maximum glass depth for the bottom aurora
                eyeScaleX  = 1.0 + kickEnergy * 0.032 * eqMix
                eyeScaleY  = 1.0 + midVocal * 0.07 * eqMix
                eyeOffsetV = (0.042 + kickEnergy * 0.022) * eqMix
            } else {
                // Mode "Tempes": Pure calm centered eyes framed by lateral ear-to-eye temple bars
                eyeScaleX  = 1.0 - 0.04 * eqMix + kickEnergy * 0.030 * eqMix
                eyeScaleY  = 1.0 + midVocal * 0.06 * eqMix
                eyeOffsetV = (kickEnergy * 0.024) * eqMix
            }

            let curRx = rxBase * eyeScaleX
            let curRy = ryBase * eyeScaleY
            let curV0 = vCenterBase + eyeOffsetV

            // 1) ALWAYS RENDER POP'S SLEEK WIDE 13x5 CHIBI ⌒ ⌒ EYES!
            for r in 0..<mRows {
                let rowFrac = Double(r) / Double(mRows - 1)
                for c in 0..<mCols {
                    if popEyeMask[r][c] == 0 { continue }

                    let p = Double(c) / Double(mCols - 1) // 0 = inner nose side, 1 = outer temple side
                    let bootResp = bootTachometerResponse(u: p)
                    let colBoot = bootResp.alpha
                    if colBoot <= 0.01 { continue }

                    let idleGlint = 0.94 + 0.06 * sin(time * 2.2 - p * 4.2 + side * 0.8)
                    let idleAlpha = idleBreath * idleGlint
                    var eqAlpha = idleAlpha
                    var isHot = bootResp.hot > 0.42

                    if eqMix > 0.01 && !bootActive {
                        if isArcsMode {
                            // Travelling fluid frequency wave right along the crescent arch (bass at legs -> vocal crest!)
                            let archPos = abs(p * 2.0 - 1.0) // 0 = center crest, 1 = leg tips
                            let binIdx = min(eyeCols - 1, Int((1.0 - archPos) * Double(eyeCols - 1) * 0.85))
                            let localEng = colEnergy[binIdx]
                            let localPk  = colPeak[binIdx]
                            let shimmer  = 0.86 + 0.14 * sin(time * 4.8 - p * 5.2 + side * 0.7)
                            eqAlpha = min(1.0, (0.56 + 0.50 * localEng + kickEnergy * 0.22) * shimmer)
                            if (localEng > 0.48 && rowFrac >= 0.50) || (localPk > 0.56 && rowFrac >= 0.75) {
                                isHot = true
                            }
                        } else {
                            // Modes "Aurore" & "Tempes": Crisp, vivid, gently shimmering smiling eyes
                            let shimmer = 0.88 + 0.12 * sin(time * 3.6 - p * 4.4)
                            eqAlpha = min(1.0, (0.78 + 0.24 * midVocal + kickEnergy * 0.18) * shimmer)
                            if rowFrac >= 0.75 && (midVocal > 0.46 || kickEnergy > 0.52) {
                                isHot = true
                            }
                        }
                    }

                    let baseAlpha = (idleAlpha * (1.0 - eqMix) + eqAlpha * eqMix) * colBoot * baseEyeMix
                    var alpha = baseAlpha
                    if chargeEyeMix > 0.01 && !bootActive {
                        // Shape-filling emerald green charge rising from bottom crescent tips (rowFrac=0) -> top crest (rowFrac=1)!
                        let edgeH = 0.20
                        let filled: Double
                        if rowFrac <= chargeFillProgress - edgeH {
                            filled = 0.92 + chargePulseBoost
                        } else if rowFrac <= chargeFillProgress {
                            filled = 1.15 + chargePulseBoost
                            isHot = true
                        } else if rowFrac <= chargeFillProgress + edgeH {
                            let frac = 1.0 - (rowFrac - chargeFillProgress) / edgeH
                            filled = 0.14 + 0.84 * frac
                        } else {
                            filled = 0.14
                        }
                        alpha = baseAlpha * (1.0 - chargeEyeMix) + filled * chargeEyeMix
                    }
                    if alpha < 0.025 { continue }

                    let dx = p * 2.0 - 1.0
                    let uTex = uCenter + side * (dx * curRx)
                    let vPos = curV0 + rowFrac * curRy * sideCompressY
                    let lum = min(1.0, alpha * (1.0 + bootSurge + bootResp.hot * 0.42 + kickEnergy * 0.18 + chargePulseBoost * 0.40))
                    stampPopLED(uTex: uTex, vFromBottom: vPos, dotR: 2.15, lum: lum, isHot: isHot, useChargeGreen: true)
                }
            }

            // 2) ICONIC // CHEEK BLUSH EMOTION STROKES (always cleanly below & outside the outer crescent corner!)
            let blushBoot = bootActive ? bootTachometerResponse(u: 1.0).alpha : 1.0
            let idleBlush = 0.68 * idleBreath
            let eqBlush   = 0.34 + 0.66 * earBassPulse
            let blushAlpha = (idleBlush * (1.0 - eqMix) + eqBlush * eqMix) * blushBoot * (1.0 - blinkAmount * 0.78)
            if blushAlpha > 0.05 {
                let blushHot = (!bootActive && eqMix > 0.1 && earBassPulse > 0.58)
                for slash in 0..<2 {
                    let su = uCenter + side * (curRx * 0.78 + Double(slash) * 0.024)
                    let sv = curV0 - 0.122
                    for dot in 0..<3 {
                        let df = Double(dot)
                        let du = su + side * (df * 0.0075)
                        let dv = sv + df * 0.020
                        stampPopLED(uTex: du, vFromBottom: dv, dotR: 1.60, lum: min(1.0, blushAlpha * (1.0 + bootSurge)), isHot: blushHot)
                    }
                }
            }

            // 3A) MODE "ARCS": Delicate twinkling micro-LED high-frequency sparkles flanking the upper outer corners!
            if !bootActive && isArcsMode && eqMix > 0.04 {
                let sparklePts: [(Double, Double, Double)] = [
                    (0.16, 0.20, 0.0),
                    (0.21, 0.12, 1.7),
                    (0.14, 0.27, 3.1),
                    (0.23, 0.22, 4.5),
                ]
                for (k, pt) in sparklePts.enumerated() {
                    let binIdx = min(eyeCols - 1, 14 + k * 2)
                    let spEng = max(colEnergy[binIdx], highAir * 0.85)
                    let twinkle = 0.5 + 0.5 * sin(time * (4.2 + Double(k) * 0.9) + pt.2 + side)
                    let spAlpha = max(0.0, spEng - 0.14) * (0.45 + 0.55 * twinkle) * eqMix * (1.0 - blinkAmount * 0.75)
                    if spAlpha > 0.06 {
                        let su = uCenter + side * (curRx + pt.0 * 0.55)
                        let sv = curV0 + pt.1 * compressY
                        if su > 0.06 && su < 0.94 && sv > 0.12 && sv < 0.88 {
                            stampPopLED(uTex: su, vFromBottom: sv, dotR: 1.55 + spEng * 0.55, lum: min(1.0, spAlpha * 1.25), isHot: spEng > 0.42)
                        }
                    }
                }
            }

            // 3B) MODE "AURORE": Delicate curved crescent aurora hugging the exact bottom rim of Pop's ski-goggle visor!
            if !bootActive && isAuroreMode && eqMix > 0.03 {
                let auroraCols = 18
                for c in 0..<auroraCols {
                    let uNorm = Double(c) / Double(auroraCols - 1) // 0 = bottom center -> 1 = outer lower visor curve
                    let binIdx = min(eyeCols - 1, Int(pow(uNorm, 1.08) * Double(eyeCols - 1)))
                    let eng = colEnergy[binIdx]
                    let pk  = colPeak[binIdx]

                    // Hugs the exact curved lower glass edge of Écran (zero floating "mouth" look!)
                    let uTex = 0.50 + side * (0.012 + uNorm * 0.375) + shiftU * 0.35
                    let rimV = 0.088 + 0.215 * pow(uNorm, 2.20) - shiftV * 0.25

                    let maxRows = 3.2 * (1.0 - 0.30 * uNorm * uNorm)
                    let activeR = 0.35 + min(maxRows, eng * 3.4)
                    let peakR   = 0.35 + min(maxRows, pk * 3.4)

                    for rowIdx in 0..<4 {
                        let rf = Double(rowIdx)
                        var a = 0.0
                        var hot = false
                        if rf <= activeR {
                            // Brightest softly along the glass rim, fading ethereally upward like aurora light!
                            let heightFade = 1.0 - (rf / max(1.0, activeR)) * 0.48
                            a = (0.34 + 0.66 * heightFade) * (0.42 + 0.58 * min(1.0, eng * 1.15))
                            if rf >= activeR - 0.72 && eng > 0.38 { hot = true }
                        }
                        if abs(rf - peakR) < 0.46 && pk > 0.30 && rowIdx > 0 {
                            a = max(a, 0.88)
                            hot = true
                        }
                        if rowIdx == 0 {
                            // Whisper-thin luminous horizon hugging the bottom visor bevel
                            a = max(a, 0.24 * (1.0 - uNorm * 0.45))
                        }
                        let alpha = a * eqMix
                        if alpha < 0.035 { continue }

                        let vPos = rimV + rf * 0.034
                        if vPos < 0.05 || vPos > 0.42 { continue }
                        // Subtle iconic pink -> glacier-cyan aurora shimmer on upper sparkling tips!
                        let cyanMix = (rowIdx >= 2 && !isRed) ? min(0.72, (0.28 + 0.44 * (1.0 - uNorm * 0.7)) * max(0.35, highAir + eng * 0.5)) : 0.0
                        stampPopLED(uTex: uTex, vFromBottom: vPos, dotR: (rowIdx == 0 ? 1.50 : 1.62), lum: min(1.0, alpha * (0.95 + kickEnergy * 0.16)), isHot: hot, cyanTint: cyanMix)
                    }
                }
            }

            // 3C) MODE "TEMPES": Sleek horizontal micro-LED bars radiating INWARD from both ear cups across the visor temples!
            if !bootActive && isTempesMode && eqMix > 0.03 {
                let nBars = 6
                let dotsPerBar = 5
                for b in 0..<nBars {
                    let frac = Double(b) / Double(nBars - 1) // 0 = bottom (sub-bass) -> 1 = top (hi-hats)
                    let bandIdx = min(4, max(0, 4 - Int(round(frac * 4.0))))
                    let bEng = rowEnergy[bandIdx]
                    let bPk  = rowPeak[bandIdx]

                    // Outer curved visor silhouette (clean separation from eyes & // cheek blush!)
                    let vBar = 0.36 + frac * 0.41 - shiftV * 0.35
                    let bezelCurve = 0.030 * pow(1.0 - frac, 1.8)
                    let uOuter = 0.50 + side * (0.442 - bezelCurve) + shiftU * 0.25

                    let reach = 0.60 + min(Double(dotsPerBar - 1), bEng * Double(dotsPerBar - 1) * 1.08)
                    let pkReach = 0.60 + min(Double(dotsPerBar - 1), bPk * Double(dotsPerBar - 1) * 1.08)

                    for d in 0..<dotsPerBar {
                        let df = Double(d) // 0 = right at the ear rim -> 4 = pointing inward toward her eyes
                        var a = 0.0
                        var hot = false
                        if df <= reach {
                            let tipRatio = df / max(1.0, reach)
                            a = (0.45 + 0.55 * tipRatio) * (0.48 + 0.52 * min(1.0, bEng * 1.15))
                            if df >= reach - 0.85 && bEng > 0.32 { hot = true }
                        } else if d == 0 {
                            a = 0.22 // Subtle dim anchor dot right beside the glowing headphone ear ring
                        }
                        if abs(df - pkReach) < 0.48 && bPk > 0.26 {
                            a = max(a, 0.94)
                            hot = true
                        }
                        let alpha = a * eqMix
                        if alpha < 0.04 { continue }

                        let uTex = uOuter - side * (df * 0.019)
                        stampPopLED(uTex: uTex, vFromBottom: vBar, dotR: 1.62, lum: min(1.0, alpha * (1.0 + kickEnergy * 0.16)), isHot: hot)
                    }
                }
            }
        }

        if let tex = ledTexture {
            ledPixels.withUnsafeBytes { ptr in
                tex.replace(region: MTLRegionMake2D(0, 0, texW, texH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: texW * 4)
            }
        }
        if let rTex = reflTexture {
            reflPixels.withUnsafeBytes { ptr in
                rTex.replace(region: MTLRegionMake2D(0, 0, reflW, reflH), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: reflW * 4)
            }
        }

        var flavorLumNorm = 1.0
        if !isRed {
            let percLum = 0.2126 * activeFlavor.ledBody.0 + 0.7152 * activeFlavor.ledBody.1 + 0.0722 * activeFlavor.ledBody.2
            flavorLumNorm = max(0.50, min(1.0, 0.40 / max(0.25, percLum)))
        }
        if chargeEyeMix > 0.01 {
            flavorLumNorm = flavorLumNorm * (1.0 - chargeEyeMix) + 0.62 * chargeEyeMix
        }
        let ledBri = max(0.20, min(1.60, config.ledBrightness)) * nightDim
        updateVisorGains(
            ledGain: (isRed ? 6.2 : 4.6) * flavorLumNorm * ledBri * config.bloomStrength,
            reflGain: 1.25 * flavorLumNorm * ledBri * config.bloomStrength
        )
    }
}
