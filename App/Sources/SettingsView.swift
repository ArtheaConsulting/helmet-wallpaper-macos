import AppKit
import SwiftUI
import Combine

/// Isolated 15 Hz observable for the tiny audio level bar ONLY — prevents re-rendering the entire SettingsView!
final class AudioMeterStore: ObservableObject {
    @Published var level: Double = 0.0
}

/// Isolated observable for the 1-line header status subtitle ONLY — prevents layout shifts in SettingsView!
final class SettingsStatusStore: ObservableObject {
    @Published var audioStatusText: String = "Initialisation…"
    @Published var resourceStatusText: String = "3D Metal actif"
}

/// Dedicated zero-GeometryReader audio level bar (uses GPU scaleEffect so ScrollView layout NEVER jitters!)
private struct LiveAudioMeterView: View {
    @ObservedObject var meter: AudioMeterStore
    let accentColor: Color

    var body: some View {
        let clamped = max(0.0, min(1.0, meter.level))
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Niveau reçu (calibrage)")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.45))
                Spacer()
                Text("\(Int(round(clamped * 100)))%")
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(accentColor.opacity(0.88))
                    .frame(width: 40, alignment: .trailing)
            }
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 5)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [accentColor.opacity(0.7), Color.white.opacity(0.9)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 5)
                    .scaleEffect(x: max(0.0001, clamped), y: 1.0, anchor: .leading)
                    .opacity(clamped > 0.002 ? 1.0 : 0.0)
            }
            .frame(maxWidth: .infinity, minHeight: 5, maxHeight: 5)
            .clipped()
        }
    }
}

/// Observable bridge connecting SwiftUI Settings <-> WallpaperWindowManager & AudioCaptureEngine
final class WallpaperSettingsStore: ObservableObject {
    @Published fileprivate var page: SettingsPage = .characters
    @Published fileprivate var selection = ""
    @Published fileprivate var confirmReset = false
    @Published fileprivate var pendingDelete: CustomWallpaperPreset?
    @Published fileprivate var applied = ""
    @Published var helmetModel: String
    @Published var perScreenModels: [String: String]
    @Published var poupouFlavor: String
    @Published var popFlavor: String
    @Published var perScreenFlavors: [String: String]
    @Published var connectedScreens: [ScreenDescriptor]
    @Published var eqStyle: String
    @Published var perScreenEqStyles: [String: String]
    @Published var colorMode: String
    @Published var gazeMode: String
    @Published var gazeAmplitude: Double
    @Published var headMotion: Double
    @Published var helmetScale: Double
    @Published var ledBrightness: Double
    @Published var bloomStrength: Double
    @Published var crownLight: Double
    @Published var ambientHaloIntensity: Double
    @Published var ambientHaloColor: String
    @Published var shockwaveIntensity: Double
    @Published var shockwaveSoftness: Double
    @Published var audioSensitivity: Double
    @Published var bassNodAmount: Double
    @Published var alternateBassNods: Bool
    @Published var livingExpressions: Bool
    @Published var dropExpressions: Bool
    @Published var dropTextEnabled: Bool
    @Published var duoMode: Bool
    @Published var autoBatteryEco: Bool
    @Published var autoNightMode: Bool
    @Published var batteryReactions: Bool
    @Published var chargeAnimStyle: String
    @Published var flavorRotationMode: String
    @Published var globalHotkeysEnabled: Bool
    @Published var autoPauseBackground: Bool
    @Published var preferredFPS: Int
    @Published var allScreens: Bool
    @Published var paused: Bool
    @Published var audioMode: AudioSourceMode
    @Published var launchAtLogin: Bool
    @Published var customPresets: [CustomWallpaperPreset] = []
    @Published var newPresetName: String = ""
    let statusStore = SettingsStatusStore()
    let meterStore = AudioMeterStore()
    let updates = Updates()

    var onConfigChanged: ((WallpaperConfig) -> Void)?
    var onCustomPresetsChanged: (([CustomWallpaperPreset]) -> Void)?
    var onAudioModeChanged: ((AudioSourceMode) -> Void)?
    var onLaunchAtLoginChanged: ((Bool) -> Void)?
    var onTriggerBoot: (() -> Void)?
    var onTriggerBlink: (() -> Void)?
    var onTriggerFocus: (() -> Void)?
    var onTriggerWink: (() -> Void)?
    var onPreviewDrop: ((DropEvent.Kind) -> Void)?
    var onTriggerTestShockwave: (() -> Void)?
    var onTriggerTestCharge: (() -> Void)?

    private var isUpdating = false

    init(config: WallpaperConfig, audioMode: AudioSourceMode, launchAtLogin: Bool, screens: [ScreenDescriptor], customPresets: [CustomWallpaperPreset] = []) {
        self.helmetModel = config.helmetModel
        self.perScreenModels = config.perScreenModels
        self.poupouFlavor = config.poupouFlavor
        self.popFlavor = config.popFlavor
        self.perScreenFlavors = config.perScreenFlavors
        self.connectedScreens = screens
        self.eqStyle = config.eqStyle
        self.perScreenEqStyles = config.perScreenEqStyles
        self.colorMode = config.colorMode
        self.gazeMode = config.gazeMode
        self.gazeAmplitude = config.gazeAmplitude
        self.headMotion = config.headMotion
        self.helmetScale = config.helmetScale
        self.ledBrightness = config.ledBrightness
        self.bloomStrength = config.bloomStrength
        self.crownLight = config.crownLight
        self.ambientHaloIntensity = config.ambientHaloIntensity
        self.ambientHaloColor = config.ambientHaloColor
        self.shockwaveIntensity = config.shockwaveIntensity
        self.shockwaveSoftness = config.shockwaveSoftness
        self.audioSensitivity = config.audioSensitivity
        self.bassNodAmount = config.bassNodAmount
        self.alternateBassNods = config.alternateBassNods
        self.livingExpressions = config.livingExpressions
        self.dropExpressions = config.dropExpressions
        self.dropTextEnabled = config.dropTextEnabled
        self.duoMode = config.duoMode
        self.autoBatteryEco = config.autoBatteryEco
        self.autoNightMode = config.autoNightMode
        self.batteryReactions = config.batteryReactions
        self.chargeAnimStyle = config.chargeAnimStyle
        self.flavorRotationMode = config.flavorRotationMode
        self.globalHotkeysEnabled = config.globalHotkeysEnabled
        self.autoPauseBackground = config.autoPauseBackground
        self.preferredFPS = config.preferredFPS
        self.allScreens = config.allScreens
        self.paused = config.paused
        self.audioMode = audioMode
        self.launchAtLogin = launchAtLogin
        self.customPresets = customPresets
    }

    var currentConfig: WallpaperConfig {
        WallpaperConfig(
            helmetModel: helmetModel,
            perScreenModels: perScreenModels,
            poupouFlavor: poupouFlavor,
            popFlavor: popFlavor,
            perScreenFlavors: perScreenFlavors,
            eqStyle: eqStyle,
            perScreenEqStyles: perScreenEqStyles,
            colorMode: colorMode,
            gazeMode: gazeMode,
            gazeAmplitude: gazeAmplitude,
            headMotion: headMotion,
            helmetScale: helmetScale,
            ledBrightness: ledBrightness,
            bloomStrength: bloomStrength,
            crownLight: crownLight,
            ambientHaloIntensity: ambientHaloIntensity,
            ambientHaloColor: ambientHaloColor,
            shockwaveIntensity: shockwaveIntensity,
            shockwaveSoftness: shockwaveSoftness,
            audioSensitivity: audioSensitivity,
            bassNodAmount: bassNodAmount,
            alternateBassNods: alternateBassNods,
            livingExpressions: livingExpressions,
            dropExpressions: dropExpressions,
            dropTextEnabled: dropTextEnabled,
            duoMode: duoMode,
            autoBatteryEco: autoBatteryEco,
            autoNightMode: autoNightMode,
            batteryReactions: batteryReactions,
            chargeAnimStyle: chargeAnimStyle,
            flavorRotationMode: flavorRotationMode,
            globalHotkeysEnabled: globalHotkeysEnabled,
            autoPauseBackground: autoPauseBackground,
            preferredFPS: preferredFPS,
            allScreens: allScreens,
            paused: paused
        )
    }

    func notifyConfig() {
        guard !isUpdating else { return }
        onConfigChanged?(currentConfig)
    }

    func notifyAudioMode() {
        guard !isUpdating else { return }
        onAudioModeChanged?(audioMode)
    }

    func notifyLaunchAtLogin() {
        guard !isUpdating else { return }
        onLaunchAtLoginChanged?(launchAtLogin)
    }

    func modelForScreen(_ screenID: String) -> String {
        perScreenModels[screenID] ?? helmetModel
    }

    static let models = ["dj", "singer", "poupou", "pop"]

    /// One draw per click. Prefer a character not already on another display.
    func surprise(on screenID: String?) {
        let target = allScreens ? (screenID ?? connectedScreens.first?.id) : nil
        let current = target.map(modelForScreen) ?? helmetModel
        let alternatives = Self.models.filter { $0 != current }
        let unused = alternatives.filter { candidate in
            !allScreens || !connectedScreens.contains { $0.id != target && modelForScreen($0.id) == candidate }
        }
        guard let next = (unused.isEmpty ? alternatives : unused).randomElement() else { return }
        let previousFlavor = target.map(flavorForScreen) ?? (current == "pop" ? popFlavor : poupouFlavor)
        let flavor = (next == "pop" || next == "poupou")
            ? SugarPopFlavor.all.filter { $0.id != previousFlavor }.randomElement()?.id : nil

        // Apply both choices together so the renderer never loads an intermediate look.
        isUpdating = true
        if let target {
            setModel(next, forScreen: target)
            if let flavor { setFlavor(flavor, forScreen: target) }
        } else {
            helmetModel = next
            if next != "pop" && eqStyle == "temples" { eqStyle = "horizon" }
            if let flavor {
                if next == "pop" { popFlavor = flavor } else { poupouFlavor = flavor }
            }
        }
        isUpdating = false
        notifyConfig()
    }

    func setModel(_ model: String, forScreen screenID: String) {
        let prev = modelForScreen(screenID)
        perScreenModels[screenID] = model
        if prev != model {
            // Reset per-screen flavor override when changing character so Poupou starts Glacier & Pop starts Framboise
            perScreenFlavors.removeValue(forKey: screenID)
        }
        // Preserve the effective selection on displays still inheriting the default.
        if connectedScreens.first?.id == screenID {
            for other in connectedScreens.dropFirst() where perScreenModels[other.id] == nil {
                perScreenModels[other.id] = helmetModel
            }
            helmetModel = model
        }
        notifyConfig()
    }

    func flavorForScreen(_ screenID: String) -> String {
        let model = modelForScreen(screenID)
        if let custom = perScreenFlavors[screenID], !custom.isEmpty {
            return custom
        }
        return model == "pop" ? popFlavor : poupouFlavor
    }

    func setFlavor(_ flavorID: String, forScreen screenID: String) {
        let model = modelForScreen(screenID)
        perScreenFlavors[screenID] = flavorID
        if connectedScreens.first?.id == screenID {
            for other in connectedScreens.dropFirst() where modelForScreen(other.id) == model && perScreenFlavors[other.id] == nil {
                perScreenFlavors[other.id] = flavorForScreen(other.id)
            }
            if model == "pop" { popFlavor = flavorID } else { poupouFlavor = flavorID }
        }
        notifyConfig()
    }

    func setSingleFlavor(_ flavorID: String) {
        if helmetModel == "pop" {
            popFlavor = flavorID
        } else {
            poupouFlavor = flavorID
        }
        perScreenFlavors.removeAll()
        notifyConfig()
    }

    func eqStyleForScreen(_ screenID: String) -> String {
        let model = modelForScreen(screenID)
        let raw = perScreenEqStyles[screenID] ?? eqStyle
        if model != "pop" && raw == "temples" {
            return "horizon"
        }
        return raw
    }

    func setEqStyle(_ style: String, forScreen screenID: String) {
        perScreenEqStyles[screenID] = style
        if connectedScreens.first?.id == screenID {
            for other in connectedScreens.dropFirst() where perScreenEqStyles[other.id] == nil {
                perScreenEqStyles[other.id] = eqStyleForScreen(other.id)
            }
            eqStyle = style
        }
        notifyConfig()
    }

    func cycleNextFlavor() {
        let all = SugarPopFlavor.all
        guard !all.isEmpty else { return }
        if allScreens && connectedScreens.count > 1 {
            var changed = false
            for scr in connectedScreens {
                let m = modelForScreen(scr.id)
                if m == "poupou" || m == "pop" {
                    let cur = flavorForScreen(scr.id)
                    let idx = all.firstIndex(where: { $0.id == cur }) ?? 0
                    let next = all[(idx + 1) % all.count].id
                    perScreenFlavors[scr.id] = next
                    if scr.id == connectedScreens.first?.id {
                        if m == "pop" { popFlavor = next } else { poupouFlavor = next }
                    }
                    changed = true
                }
            }
            if changed { notifyConfig() }
        } else if helmetModel == "poupou" || helmetModel == "pop" {
            let cur = (helmetModel == "pop") ? popFlavor : poupouFlavor
            let idx = all.firstIndex(where: { $0.id == cur }) ?? 0
            setSingleFlavor(all[(idx + 1) % all.count].id)
        }
    }

    func rotateRandomFlavor() {
        let all = SugarPopFlavor.all
        guard all.count > 1 else { return }
        if allScreens && connectedScreens.count > 1 {
            var changed = false
            for scr in connectedScreens {
                let m = modelForScreen(scr.id)
                if m == "poupou" || m == "pop" {
                    let cur = flavorForScreen(scr.id)
                    let pool = all.filter { $0.id != cur }
                    if let pick = pool.randomElement()?.id {
                        perScreenFlavors[scr.id] = pick
                        if scr.id == connectedScreens.first?.id {
                            if m == "pop" { popFlavor = pick } else { poupouFlavor = pick }
                        }
                        changed = true
                    }
                }
            }
            if changed { notifyConfig() }
        } else if helmetModel == "poupou" || helmetModel == "pop" {
            let cur = (helmetModel == "pop") ? popFlavor : poupouFlavor
            let pool = all.filter { $0.id != cur }
            if let pick = pool.randomElement()?.id {
                setSingleFlavor(pick)
            }
        }
    }

    func saveCurrentAsCustomPreset(name rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Preset \(customPresets.count + 1)" : trimmed
        let preset = CustomWallpaperPreset(
            name: finalName,
            helmetModel: helmetModel,
            perScreenModels: perScreenModels,
            poupouFlavor: poupouFlavor,
            popFlavor: popFlavor,
            perScreenFlavors: perScreenFlavors,
            eqStyle: eqStyle,
            perScreenEqStyles: perScreenEqStyles,
            colorMode: colorMode,
            gazeMode: gazeMode,
            gazeAmplitude: gazeAmplitude,
            headMotion: headMotion,
            helmetScale: helmetScale,
            ledBrightness: ledBrightness,
            bloomStrength: bloomStrength,
            crownLight: crownLight,
            ambientHaloIntensity: ambientHaloIntensity,
            ambientHaloColor: ambientHaloColor,
            shockwaveIntensity: shockwaveIntensity,
            shockwaveSoftness: shockwaveSoftness,
            audioSensitivity: audioSensitivity,
            bassNodAmount: bassNodAmount,
            alternateBassNods: alternateBassNods,
            livingExpressions: livingExpressions,
            dropExpressions: dropExpressions,
            dropTextEnabled: dropTextEnabled,
            duoMode: duoMode
        )
        customPresets.append(preset)
        onCustomPresetsChanged?(customPresets)
    }

    func applyCustomPreset(_ p: CustomWallpaperPreset) {
        isUpdating = true
        helmetModel = p.helmetModel
        perScreenModels = p.perScreenModels
        poupouFlavor = p.poupouFlavor
        popFlavor = p.popFlavor
        perScreenFlavors = p.perScreenFlavors
        eqStyle = p.eqStyle
        perScreenEqStyles = p.perScreenEqStyles
        colorMode = p.colorMode
        gazeMode = p.gazeMode
        gazeAmplitude = p.gazeAmplitude
        headMotion = p.headMotion
        helmetScale = p.helmetScale
        ledBrightness = p.ledBrightness
        bloomStrength = p.bloomStrength
        crownLight = p.crownLight
        ambientHaloIntensity = p.ambientHaloIntensity
        ambientHaloColor = p.ambientHaloColor
        shockwaveIntensity = p.shockwaveIntensity
        shockwaveSoftness = p.shockwaveSoftness
        audioSensitivity = p.audioSensitivity
        bassNodAmount = BassNod.restoredAmount(p.bassNodAmount, legacyEnabled: p.bassNodEnabled)
        alternateBassNods = p.alternateBassNods ?? alternateBassNods
        livingExpressions = p.livingExpressions
        dropExpressions = p.dropExpressions
        dropTextEnabled = p.dropTextEnabled ?? dropTextEnabled
        duoMode = p.duoMode
        isUpdating = false
        notifyConfig()
    }

    func deleteCustomPreset(_ id: String) {
        customPresets.removeAll { $0.id == id }
        onCustomPresetsChanged?(customPresets)
    }

    var hasAnyPopActive: Bool {
        if allScreens && connectedScreens.count > 1 {
            return connectedScreens.contains { modelForScreen($0.id) == "pop" }
        }
        return helmetModel == "pop"
    }

    var hasOnlyPopActive: Bool {
        if allScreens && connectedScreens.count > 1 {
            return connectedScreens.allSatisfy { modelForScreen($0.id) == "pop" }
        }
        return helmetModel == "pop"
    }

    var hasOnlyPinkActive: Bool {
        if allScreens && connectedScreens.count > 1 {
            return connectedScreens.allSatisfy {
                let m = modelForScreen($0.id)
                return m == "singer" || m == "pop"
            }
        }
        return helmetModel == "singer" || helmetModel == "pop"
    }

    func applyPreset(_ preset: String) {
        isUpdating = true
        switch preset {
        case "studio":
            colorMode = "blue"
            bloomStrength = 0.92
            crownLight = 0.80
            shockwaveIntensity = 0.72
            shockwaveSoftness = 0.0
            headMotion = 0.78
            gazeAmplitude = 0.95
            audioSensitivity = 0.70
        case "concert":
            colorMode = "blue"
            bloomStrength = 1.25
            crownLight = 0.88
            shockwaveIntensity = 1.30
            shockwaveSoftness = 0.78
            headMotion = 1.05
            gazeAmplitude = 1.10
            audioSensitivity = 0.90
            livingExpressions = true
            dropExpressions = true
        case "duo":
            colorMode = "blue"
            if connectedScreens.count >= 2 {
                allScreens = true
                perScreenModels[connectedScreens[0].id] = "poupou"
                perScreenModels[connectedScreens[1].id] = "pop"
                helmetModel = "poupou"
            } else {
                helmetModel = "pop"
                perScreenModels = [:]
            }
            eqStyle = "sculpted"
            bloomStrength = 1.05
            crownLight = 0.85
            shockwaveIntensity = 1.05
            shockwaveSoftness = 0.45
            duoMode = true
            livingExpressions = true
            dropExpressions = true
        case "sanction":
            colorMode = "red"
            bloomStrength = 1.18
            crownLight = 0.45
            shockwaveIntensity = 1.28
            shockwaveSoftness = 0.0
            gazeAmplitude = 1.15
            headMotion = 0.95
        default:
            break
        }
        isUpdating = false
        notifyConfig()
    }

    func resetDefaults() {
        isUpdating = true
        helmetModel = "dj"
        perScreenModels = [:]
        poupouFlavor = "glacier"
        popFlavor = "framboise"
        perScreenFlavors = [:]
        eqStyle = "horizon"
        perScreenEqStyles = [:]
        colorMode = "blue"
        gazeMode = "living"
        gazeAmplitude = 1.0
        headMotion = 0.85
        bassNodAmount = BassNod.defaultAmount
        alternateBassNods = true
        helmetScale = 0.90
        ledBrightness = 1.0
        bloomStrength = 1.0
        crownLight = 0.80
        ambientHaloIntensity = 0.0
        ambientHaloColor = "auto"
        shockwaveIntensity = 1.0
        shockwaveSoftness = 0.0
        audioSensitivity = 0.70
        livingExpressions = true
        dropExpressions = true
        duoMode = true
        autoBatteryEco = true
        autoNightMode = false
        batteryReactions = true
        chargeAnimStyle = "eyes"
        flavorRotationMode = "off"
        globalHotkeysEnabled = false
        preferredFPS = 30
        dropTextEnabled = true
        autoPauseBackground = true
        allScreens = true
        paused = false
        isUpdating = false
        notifyConfig()
    }
}

// MARK: - Settings
private enum SettingsPage: String, CaseIterable, Identifiable {
    case characters = "Personnages", audio = "Audio et basses", motion = "Mouvements"
    case light = "Éclairage", presets = "Ambiances", system = "Système"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .characters: return "person.2"
        case .audio: return "waveform"
        case .motion: return "eye"
        case .light: return "sun.max"
        case .presets: return "slider.horizontal.3"
        case .system: return "gearshape"
        }
    }
    var subtitle: String {
        switch self {
        case .characters: return "Choisis le casque et sa couleur pour chaque écran."
        case .audio: return "Règle la visière, les ondes des écouteurs et les réactions aux drops."
        case .motion: return "Ajuste le regard et le mouvement de la tête."
        case .light: return "Règle la lumière du casque et le halo du fond d’écran."
        case .presets: return "Applique une ambiance ou enregistre tes propres réglages."
        case .system: return "Gère la fluidité, la batterie et les raccourcis du Mac."
        }
    }
}

private struct RenderStatus: View {
    @ObservedObject var status: SettingsStatusStore
    var body: some View {
        Text(status.resourceStatusText.replacingOccurrences(of: "3D Metal actif • ", with: ""))
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct InputStatus: View {
    @ObservedObject var status: SettingsStatusStore
    var body: some View {
        Text(status.audioStatusText).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsView: View {
    @ObservedObject var store: WallpaperSettingsStore
    var meterVisibility: (Bool) -> Void = { _ in }
    private let accent = Color(red: 0.39, green: 0.77, blue: 1.0)
    private let panel = Color(white: 0.145)
    private static let names = ["dj":"DJ", "singer":"Chanteuse", "poupou":"Poupou", "pop":"Pop"]
    // The four thumbnails are offline renders. No second SceneKit scene in Settings.
    private static let portraits: [String: NSImage] = {
        var images = [String: NSImage]()
        for key in names.keys {
            if let url = Bundle.main.url(forResource: key, withExtension: "png", subdirectory: "Portraits") {
                images[key] = NSImage(contentsOf: url)
            }
        }
        return images
    }()

    private var screen: ScreenDescriptor? {
        guard store.allScreens else { return nil }
        return store.connectedScreens.first { $0.id == store.selection } ?? store.connectedScreens.first
    }
    private var model: String { screen.map { store.modelForScreen($0.id) } ?? store.helmetModel }
    private var flavor: String {
        screen.map { store.flavorForScreen($0.id) } ?? (model == "pop" ? store.popFlavor : store.poupouFlavor)
    }
    private func setting<T>(_ key: ReferenceWritableKeyPath<WallpaperSettingsStore,T>) -> Binding<T> {
        Binding(get: { store[keyPath: key] }, set: { store[keyPath: key] = $0; store.notifyConfig() })
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Color.white.opacity(0.08).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(store.page.rawValue).font(.system(size: 25, weight: .semibold))
                        Text(store.page.subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if store.page == .characters {
                        Button { store.surprise(on: screen?.id) } label: {
                            Label("Surprise !", systemImage: "dice.fill")
                        }
                        .controlSize(.large)
                        .help("Tirer un autre casque pour cet écran et une saveur pour Pop ou Poupou")
                    }
                    Button {
                        store.paused.toggle()
                        store.notifyConfig()
                    } label: {
                        Label(store.paused ? "Reprendre" : "Pause", systemImage: store.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 4)
                    }
                    .controlSize(.large)
                }
                .padding(.horizontal, 28).padding(.top, 37).padding(.bottom, 22)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switch store.page {
                        case .characters: characters
                        case .audio: audio
                        case .motion: motion
                        case .light: lighting
                        case .presets: presets
                        case .system: system
                        }
                    }
                    .padding(.horizontal, 28).padding(.bottom, 24)
                    .frame(maxWidth: 850, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .id(store.page)
            }
            .background(Color(red: 0.087, green: 0.092, blue: 0.105))
        }
        .frame(minWidth: 820, minHeight: 510)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .tint(accent)
        .onChange(of: store.page) { store.applied = "" }
        .onChange(of: store.page == .audio && store.audioMode != .off && !store.paused, initial: true) {
            meterVisibility(store.page == .audio && store.audioMode != .off && !store.paused)
        }
        .alert("Rétablir les réglages par défaut ?", isPresented: $store.confirmReset) {
            Button("Annuler", role: .cancel) {}
            Button("Rétablir", role: .destructive) { store.resetDefaults() }
        } message: { Text("Les ambiances enregistrées seront conservées.") }
        .alert("Supprimer cette ambiance ?", isPresented: Binding(get: { store.pendingDelete != nil }, set: { if !$0 { store.pendingDelete = nil } }), presenting: store.pendingDelete) { item in
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) { store.deleteCustomPreset(item.id) }
        } message: { Text($0.name) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Helmet").font(.system(size: 17, weight: .bold))
                    Text("Wallpaper").foregroundStyle(.secondary).font(.system(size: 13, weight: .medium))
                }
            }
            .padding(.top, 39).padding(.bottom, 24).padding(.leading, 5)
            ForEach(SettingsPage.allCases) { item in
                if item == .system { Divider().padding(.vertical, 9) }
                Button { store.page = item } label: {
                    HStack(spacing: 11) {
                        Image(systemName: item.symbol).frame(width: 19).font(.system(size: 15, weight: .medium))
                            .foregroundStyle(store.page == item ? accent : Color.white.opacity(0.62))
                        Text(item.rawValue).font(.system(size: 13, weight: store.page == item ? .semibold : .regular))
                        Spacer()
                    }
                    .padding(.horizontal, 12).frame(height: 37)
                    .background(RoundedRectangle(cornerRadius: 9).fill(store.page == item ? accent.opacity(0.16) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(store.page == item ? .isSelected : [])
            }
            Spacer(minLength: 12)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Label("Rendu Metal", systemImage: "cube").font(.system(size: 12, weight: .medium))
                RenderStatus(status: store.statusStore)
            }.padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 22)
        }
        .padding(.horizontal, 13).frame(width: 201)
        .background(Color(red: 0.115, green: 0.126, blue: 0.147))
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 14, weight: .semibold))
            VStack(alignment: .leading, spacing: 13) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 17).padding(.vertical, 15)
                .background(panel, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.07)))
        }
    }

    private func row<Content: View>(_ label: String, detail: String? = nil, @ViewBuilder _ control: () -> Content) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.system(size: 13, weight: .medium))
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control()
        }
    }

    private func toggle(_ name: String, _ key: ReferenceWritableKeyPath<WallpaperSettingsStore,Bool>, _ hint: String? = nil) -> some View {
        row(name, detail: hint) {
            Toggle(name, isOn: setting(key)).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }

    private func slider(_ label: String, _ key: ReferenceWritableKeyPath<WallpaperSettingsStore,Double>, _ range: ClosedRange<Double>) -> some View {
        HStack(spacing: 14) {
            Text(label).frame(width: 165, alignment: .leading)
            Slider(value: setting(key), in: range).accessibilityLabel(label)
            Text("\(Int((store[keyPath: key] * 100).rounded())) %")
                .monospacedDigit().foregroundStyle(accent).frame(width: 53, alignment: .trailing)
        }
    }

    private func segments(_ title: String, _ binding: Binding<String>, _ items: [(String,String)]) -> some View {
        Picker(title, selection: binding) {
            ForEach(items, id: \.0) { item in Text(item.1).tag(item.0) }
        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 332)
    }

    private var screenControl: some View {
        HStack(spacing: 10) {
            Image(systemName: "display").foregroundStyle(accent)
            if let screen {
                Picker("Écran", selection: Binding(get: { screen.id }, set: { store.selection = $0 })) {
                    ForEach(store.connectedScreens) { scr in
                        Text("\(scr.index) · \(scr.name)").tag(scr.id)
                    }
                }
                .labelsHidden().frame(maxWidth: 240, alignment: .leading)
                .disabled(store.connectedScreens.count < 2)
                Text(screen.resolution).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text("Écran principal").fontWeight(.medium)
            }
            Spacer(minLength: 4)
            Toggle("Tous les écrans", isOn: setting(\.allScreens)).toggleStyle(.switch).controlSize(.small)
        }
    }

    private func choose(_ id: String) {
        if let screen { store.setModel(id, forScreen: screen.id) }
        else {
            store.helmetModel = id
            if id != "pop" && store.eqStyle == "temples" { store.eqStyle = "horizon" }
            store.notifyConfig()
        }
    }

    @ViewBuilder private var characters: some View {
        screenControl
        HStack(spacing: 12) {
            ForEach(WallpaperSettingsStore.models, id: \.self) { id in
                let selected = id == model
                Button { choose(id) } label: {
                    VStack(spacing: 0) {
                        if let img = Self.portraits[id] {
                            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                        }
                        HStack {
                            Text(Self.names[id] ?? id).font(.system(size: 13, weight: .semibold))
                            Spacer(minLength: 1)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 15)).foregroundStyle(selected ? accent : Color.white.opacity(0.28))
                        }
                        .padding(.horizontal, 12).frame(height: 40)
                    }
                    .background(selected ? accent.opacity(0.15) : panel)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? accent : Color.white.opacity(0.09), lineWidth: selected ? 2 : 1))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        if model == "poupou" || model == "pop" {
            group("Saveur de \(Self.names[model] ?? model)") {
                HStack(spacing: 12) {
                    swatches(id: flavor) { value in
                        if let screen { store.setFlavor(value, forScreen: screen.id) }
                        else { store.setSingleFlavor(value) }
                    }
                    Spacer(minLength: 2)
                    Text(SugarPopFlavor.find(flavor, forModel: model).name).fontWeight(.medium)
                }
                Divider()
                row("Changer de saveur") {
                    segments("Rotation", setting(\.flavorRotationMode), [("off","Jamais"),("unlock","Au déverrouillage"),("hourly","Toutes les heures")])
                }
            }
        }
        group("Affichage") {
            slider("Taille du casque", \.helmetScale, 0.60...1.05)
            if store.allScreens && store.connectedScreens.count > 1 {
                Divider()
                toggle("Mode Duo", \.duoMode, "Les personnages échangent des regards entre écrans.")
            }
        }
    }

    private func swatches(id: String, action: @escaping (String) -> Void) -> some View {
        HStack(spacing: 10) {
            ForEach(SugarPopFlavor.all) { fl in
                let color = Color(red: fl.swatchRGB.0, green: fl.swatchRGB.1, blue: fl.swatchRGB.2)
                Button { action(fl.id) } label: {
                    Circle().fill(color.gradient).frame(width: 22, height: 22).padding(3)
                        .overlay(Circle().strokeBorder(fl.id == id ? .white : .clear, lineWidth: 1.5))
                        .contentShape(Circle())
                }.buttonStyle(.plain).help(fl.name).accessibilityLabel(fl.name)
                    .accessibilityAddTraits(fl.id == id ? .isSelected : [])
            }
        }
    }

    private var equalizer: some View {
        let binding = Binding<String>(
            get: { screen.map { store.eqStyleForScreen($0.id) } ?? (model != "pop" && store.eqStyle == "temples" ? "horizon" : store.eqStyle) },
            set: { value in
                if let screen { store.setEqStyle(value, forScreen: screen.id) }
                else { store.eqStyle = value; store.notifyConfig() }
            })
        return segments("Égaliseur", binding, model == "pop"
                        ? [("horizon","Arcs"),("sculpted","Aurore"),("temples","Tempes")]
                        : [("horizon",model == "singer" ? "Pulsation" : "Horizon"),("sculpted", model == "singer" ? "Ondes" : "Sculpté")])
    }

    @ViewBuilder private var audio: some View {
        group("Entrée audio") {
            row("Source") {
                Picker("Source", selection: Binding(get: { store.audioMode }, set: { store.audioMode = $0; store.notifyAudioMode() })) {
                    Text("Système").tag(AudioSourceMode.systemAudio)
                    Text("Micro").tag(AudioSourceMode.microphone)
                    Text("Désactivée").tag(AudioSourceMode.off)
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 332)
            }
            if store.audioMode != .off {
                InputStatus(status: store.statusStore)
                LiveAudioMeterView(meter: store.meterStore, accentColor: accent)
            }
            slider("Sensibilité visuelle", \.audioSensitivity, 0.10...2)
        }
        group("Visière et écouteurs") {
            screenControl
            row("Égaliseur · \(Self.names[model] ?? model)") { equalizer }
            Divider()
            slider("Intensité des ondes", \.shockwaveIntensity, 0...1.5)
            slider("Diffusion des ondes", \.shockwaveSoftness, 0...1)
            row("Des contours nets aux ondes diffuses") {
                Button("Tester l’onde") { store.onTriggerTestShockwave?() }
            }
        }
        group("Drops") {
            toggle("Expressions et messages propres à chaque casque", \.dropExpressions)
            toggle("« DROP THE BASS » sur les drops exceptionnels", \.dropTextEnabled)
            Divider()
            row("Aperçu") {
                Button("Expression") { store.onPreviewDrop?(.expression) }
                Button("Gros drop") { store.onPreviewDrop?(.major) }
                Button("Exceptionnel") { store.onPreviewDrop?(.exceptional) }
            }
        }
    }

    @ViewBuilder private var motion: some View {
        group("Regard") {
            row("Comportement") {
                segments("Regard", setting(\.gazeMode), [("living","Vivant"),("auto","Autonome"),("fixed","Fixe")])
            }
            Text(store.gazeMode == "living" ? "Le casque suit le pointeur. Après huit secondes sans son ni mouvement, les grands gestes se mettent en pause." :
                    store.gazeMode == "auto" ? "Les personnages regardent autour d’eux sans suivre le pointeur." : "Le regard reste centré.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            slider("Amplitude des yeux", \.gazeAmplitude, 0...2)
            slider("Rotation de la tête", \.headMotion, 0...1.5)
            HStack(spacing: 14) {
                Text("Hochement sur les basses").frame(width: 165, alignment: .leading)
                Slider(value: Binding(get: { store.bassNodAmount }, set: { value in
                    let amount = (value * 100).rounded() / 100
                    guard amount != store.bassNodAmount else { return }
                    store.bassNodAmount = amount
                    store.notifyConfig()
                }), in: 0...1)
                    .accessibilityLabel("Hochement sur les basses")
                    .accessibilityValue(store.bassNodAmount == 0 ? "Désactivé" : "\(Int((store.bassNodAmount * 100).rounded())) %")
                Text(store.bassNodAmount == 0 ? "Arrêt" : "\(Int((store.bassNodAmount * 100).rounded())) %")
                    .monospacedDigit().foregroundStyle(accent).frame(width: 53, alignment: .trailing)
            }
            .help("À 0 %, seul le hochement s’arrête. Le halo et la rotation restent inchangés.")
            toggle("Alterner rebond et balancement", \.alternateBassNods,
                   "Le geste change tous les 8 impacts de basse. Désactivez pour garder le hochement simple.")
            toggle("Clins d’œil spontanés", \.livingExpressions)
        }
        group("Essayer une animation") {
            HStack(spacing: 10) {
                Button("Démarrage") { store.onTriggerBoot?() }
                Button("Clignement") { store.onTriggerBlink?() }
                Button("Clin d’œil") { store.onTriggerWink?() }
                Button("Concentration") { store.onTriggerFocus?() }
                Button("Drop") { store.onPreviewDrop?(.major) }
            }.controlSize(.large)
        }
    }

    @ViewBuilder private var lighting: some View {
        group("Casque") {
            row("Couleur des LED") {
                segments("Couleur", setting(\.colorMode), [("blue","Du personnage"),("red","Rouge Sanction")])
            }
            Divider()
            slider("Luminosité des LED", \.ledBrightness, 0.25...1.5)
            slider("Éclat HDR", \.bloomStrength, 0.4...1.5)
            slider("Lumière du sommet", \.crownLight, 0...1)
        }
        group("Arrière-plan") {
            slider("Halo du studio", \.ambientHaloIntensity, 0...1)
            if store.ambientHaloIntensity > 0.005 {
                row("Couleur du halo") {
                    Picker("Teinte", selection: setting(\.ambientHaloColor)) {
                        Text("Du personnage").tag("auto")
                        Text("Blanc studio").tag("white")
                        ForEach(SugarPopFlavor.all) { fl in Text(fl.name).tag(fl.id) }
                    }.labelsHidden().frame(width: 185)
                }
                swatches(id: store.ambientHaloColor) { store.ambientHaloColor = $0; store.notifyConfig() }
            } else {
                Text("Le fond noir limite le rendu à la zone du casque.").font(.callout).foregroundStyle(.secondary)
            }
        }
        group("Le soir") {
            toggle("Mode nuit", \.autoNightMode, "Réduire la luminosité de 21 h 30 à 7 h.")
        }
    }

    private func preset(_ id: String, _ name: String, _ symbol: String, _ tint: Color, _ hint: String) -> some View {
        Button {
            store.applyPreset(id)
            store.applied = name
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(tint)
                    .frame(width: 42, height: 42).background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 5) {
                    Text(name).font(.headline)
                    Text(hint).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
            }.padding(15).background(panel, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func savePreset() {
        store.saveCurrentAsCustomPreset(name: store.newPresetName)
        store.newPresetName = ""
    }

    @ViewBuilder private var presets: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            preset("studio","Studio","camera.aperture",accent,"Lumière douce et ondes nettes")
            preset("concert","Concert","waveform",.purple,"Éclat vif et basses diffuses")
            preset("duo","Duo Pop","display.2",.pink,"Poupou et Pop sur deux écrans")
            preset("sanction","Sanction","flame",.orange,"Rouge intense et ondes nettes")
        }
        if !store.applied.isEmpty {
            Label("Ambiance appliquée · \(store.applied)", systemImage: "checkmark.circle.fill").foregroundStyle(accent)
        }
        group("Mes ambiances") {
            HStack {
                TextField("Nom de l’ambiance", text: $store.newPresetName).textFieldStyle(.roundedBorder).onSubmit(savePreset)
                Button("Enregistrer les réglages actuels", action: savePreset)
            }.controlSize(.large)
            ForEach(store.customPresets) { item in
                Divider()
                row(item.name) {
                    Button("Appliquer") { store.applyCustomPreset(item); store.applied = item.name }
                    Button { store.pendingDelete = item } label: { Image(systemName: "trash") }.help("Supprimer cette ambiance")
                }
            }
        }
    }

    @ViewBuilder private var system: some View {
        group("Performances") {
            row("Cadence en mouvement") {
                Picker("Cadence", selection: setting(\.preferredFPS)) {
                    Text("30 i/s").tag(30)
                    Text("60 i/s").tag(60)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 200)
            }
            toggle("Pause automatique", \.autoPauseBackground, "Suspendre le rendu sur les écrans où le casque est masqué.")
            toggle("Économie d’énergie", \.autoBatteryEco, "Limiter la cadence et la résolution sur batterie ou en mode économie.")
        }
        group("Batterie") {
            toggle("Alerte à 20 % et animation de charge", \.batteryReactions)
            if store.batteryReactions {
                HStack {
                    segments("Animation de charge", setting(\.chargeAnimStyle), [("eyes","Yeux verts"),("theme","Thème complet")])
                    Spacer()
                    Button("Tester la charge") { store.onTriggerTestCharge?() }
                }
            }
        }
        group("macOS") {
            row("Ouvrir à la connexion") {
                Toggle("Ouverture à la connexion", isOn: Binding(get: { store.launchAtLogin }, set: { store.launchAtLogin = $0; store.notifyLaunchAtLogin() }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            toggle("Raccourcis globaux", \.globalHotkeysEnabled, "⌥⌘P  Pause     ⌥⌘C  Saveur suivante     ⌥⌘R  Rouge Sanction")
        }
        group("Mises à jour") {
            UpdateSettings(updates: store.updates)
        }
        Button("Rétablir les réglages par défaut…") { store.confirmReset = true }
    }
}

private struct UpdateSettings: View {
    @ObservedObject var updates: Updates
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Version \(version)")
                Spacer()
                Button(updates.available.map { "Voir la version \($0)…" } ?? "Rechercher des mises à jour…") {
                    updates.check(nil)
                }.disabled(!updates.canCheck)
            }
            HStack {
                Text("Vérifier chaque jour sur GitHub")
                Spacer()
                Toggle("Vérification automatique", isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }
}

// MARK: - Window Controller
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: WallpaperSettingsStore
    private let audioEngine: AudioCaptureEngine
    private var meterTimer: Timer?
    private var meterRequested = false

    init(store: WallpaperSettingsStore, audioEngine: AudioCaptureEngine) {
        self.store = store
        self.audioEngine = audioEngine
        super.init()
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(store: store, meterVisibility: { [weak self] requested in
                self?.meterRequested = requested
                self?.syncMeter()
            }))
            hosting.sizingOptions = []
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 950, height: 678),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "Réglages — Helmet Wallpaper"
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.isMovableByWindowBackground = true
            win.backgroundColor = NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.08, alpha: 1.0)
            win.isReleasedWhenClosed = false
            win.contentMinSize = NSSize(width: 820, height: 510)
            win.setFrameAutosaveName("HelmetSettingsWide")
            win.contentViewController = hosting
            win.delegate = self
            if !win.setFrameUsingName("HelmetSettingsWide") { win.center() }
            self.window = win
        }

        store.connectedScreens = WallpaperWindowManager.currentScreens()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        syncMeter()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { syncMeter() }

    private func syncMeter() {
        if meterRequested && window?.occlusionState.contains(.visible) == true {
            if meterTimer == nil { startMeterTimer() }
        } else {
            stopMeterTimer()
        }
    }

    func windowWillClose(_ notification: Notification) {
        stopMeterTimer()
    }

    private func startMeterTimer() {
        let timer = Timer(timeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let nextLevel: Double
            if self.audioEngine.currentMode != .off {
                let snap = self.audioEngine.fft.snapshot()
                if snap.fresh {
                    var peak: Float = 0
                    for i in 0..<64 {
                        if snap.bins[i] > peak { peak = snap.bins[i] }
                    }
                    nextLevel = min(1.0, Double(peak) * self.store.audioSensitivity)
                } else {
                    nextLevel = 0.0
                }
            } else {
                nextLevel = 0.0
            }
            // Only publish when level actually changed (0 updates in silence, and isolated to LiveAudioMeterView!)
            if abs(nextLevel - self.store.meterStore.level) > 0.006 || (nextLevel == 0.0 && self.store.meterStore.level != 0.0) {
                self.store.meterStore.level = nextLevel
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func stopMeterTimer() {
        guard let timer = meterTimer else { return }
        timer.invalidate()
        meterTimer = nil
        store.meterStore.level = 0
    }
}
