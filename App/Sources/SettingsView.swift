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

/// Dedicated 1-line header subtitle so live GPU/rest status updates NEVER invalidate SettingsView layout!
private struct SettingsStatusSubtitleView: View {
    @ObservedObject var status: SettingsStatusStore
    let isOff: Bool
    let accentColor: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isOff ? Color.gray : accentColor)
                .frame(width: 6, height: 6)
                .shadow(color: isOff ? .clear : accentColor, radius: 4)
            Text("\(status.audioStatusText) • \(status.resourceStatusText)")
                .font(.system(size: 10.5))
                .foregroundColor(.white.opacity(0.60))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 14)
    }
}

/// Observable bridge connecting SwiftUI Settings <-> WallpaperWindowManager & AudioCaptureEngine
final class WallpaperSettingsStore: ObservableObject {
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
    @Published var isAddingPreset: Bool = false
    @Published var newPresetName: String = ""
    let statusStore = SettingsStatusStore()
    let meterStore = AudioMeterStore()

    var onConfigChanged: ((WallpaperConfig) -> Void)?
    var onCustomPresetsChanged: (([CustomWallpaperPreset]) -> Void)?
    var onAudioModeChanged: ((AudioSourceMode) -> Void)?
    var onLaunchAtLoginChanged: ((Bool) -> Void)?
    var onTriggerBoot: (() -> Void)?
    var onTriggerBlink: (() -> Void)?
    var onTriggerFocus: (() -> Void)?
    var onTriggerWink: (() -> Void)?
    var onTriggerSpecialExpression: (() -> Void)?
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

    func setModel(_ model: String, forScreen screenID: String) {
        let prev = modelForScreen(screenID)
        perScreenModels[screenID] = model
        if prev != model {
            // Reset per-screen flavor override when changing character so Poupou starts Glacier & Pop starts Framboise
            perScreenFlavors.removeValue(forKey: screenID)
        }
        // Keep primary helmetModel synced with first screen for accent theme consistency
        if connectedScreens.first?.id == screenID {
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
            livingExpressions: livingExpressions,
            dropExpressions: dropExpressions,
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
        livingExpressions = p.livingExpressions
        dropExpressions = p.dropExpressions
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
        autoPauseBackground = true
        allScreens = true
        paused = false
        isUpdating = false
        notifyConfig()
    }
}

// MARK: - Luxury Studio Dark Settings UI (3D Metal Edition)
struct SettingsView: View {
    @ObservedObject var store: WallpaperSettingsStore

    private var accentColor: Color {
        if store.colorMode == "red" {
            return Color(red: 1.0, green: 0.22, blue: 0.16)
        }
        if store.helmetModel == "poupou" || store.helmetModel == "pop" {
            let fid: String
            if store.allScreens, let first = store.connectedScreens.first {
                fid = store.flavorForScreen(first.id)
            } else {
                fid = (store.helmetModel == "pop") ? store.popFlavor : store.poupouFlavor
            }
            let fl = SugarPopFlavor.find(fid, forModel: store.helmetModel)
            return Color(red: fl.swatchRGB.0, green: fl.swatchRGB.1, blue: fl.swatchRGB.2)
        }
        if store.helmetModel == "singer" {
            return Color(red: 1.0, green: 0.18, blue: 0.58)
        }
        return Color(red: 0.16, green: 0.62, blue: 1.0)
    }
    private let cardBg = Color.white.opacity(0.055)
    private let cardBorder = Color.white.opacity(0.09)

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.05, blue: 0.08),
                    Color(red: 0.015, green: 0.02, blue: 0.038)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 13) {
                    headerSection
                    helmetSelectorBar
                    presetsBar
                    audioCard
                    motionCard
                    opticsCard
                    systemCard
                    footerRow
                }
                .padding(18)
            }
        }
        .preferredColorScheme(.dark)
        .frame(width: 450, height: 765)
    }

    // MARK: - Header
    private var headerSection: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(accentColor.opacity(0.5), lineWidth: 1)
                    )
                    .frame(width: 42, height: 42)

                Image(nsImage: makeCharacterMenuBarIcon(model: store.helmetModel, size: NSSize(width: 26, height: 26)))
                    .resizable()
                    .renderingMode(.template)
                    .foregroundColor(accentColor)
                    .frame(width: 25, height: 25)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Helmet Wallpaper")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                    Text("3D METAL")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(accentColor.opacity(0.2)))
                        .foregroundColor(accentColor)
                }
                SettingsStatusSubtitleView(
                    status: store.statusStore,
                    isOff: store.audioMode == .off,
                    accentColor: accentColor
                )
            }
            Spacer(minLength: 0)
        }
        .frame(height: 44)
        .padding(.bottom, 2)
    }

    // MARK: - Top Quick Selector: Single Character OR Per-Screen Characters (when 2+ monitors are connected!)
    private var helmetSelectorBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.allScreens && store.connectedScreens.count > 1 {
                HStack(spacing: 6) {
                    Image(systemName: "display.2")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(accentColor)
                    Text("PERSONNAGES PAR ÉCRAN")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(.white.opacity(0.56))
                    Spacer()
                    Text("\(store.connectedScreens.count) écrans")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(accentColor.opacity(0.85))
                }

                ForEach(store.connectedScreens) { scr in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text("Écran \(scr.index)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.90))
                            Text("• \(scr.name)")
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.48))
                                .lineLimit(1)
                            Spacer()
                            Text(scr.resolution)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.white.opacity(0.35))
                        }

                        Picker("", selection: Binding(
                            get: { store.modelForScreen(scr.id) },
                            set: { store.setModel($0, forScreen: scr.id) }
                        )) {
                            Text("DJ").tag("dj")
                            Text("Chanteuse").tag("singer")
                            Text("Poupou").tag("poupou")
                            Text("Pop").tag("pop")
                        }
                        .pickerStyle(.segmented)

                        let scrModel = store.modelForScreen(scr.id)
                        if scrModel == "poupou" || scrModel == "pop" {
                            flavorSwatchRow(
                                selectedID: store.flavorForScreen(scr.id),
                                model: scrModel,
                                onSelect: { store.setFlavor($0, forScreen: scr.id) }
                            )
                        }
                    }
                    if scr.id != store.connectedScreens.last?.id {
                        Divider().background(Color.white.opacity(0.08))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "person.2.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(accentColor)
                            Text("Personnage")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.88))
                        }
                        Spacer()
                        Picker("", selection: $store.helmetModel) {
                            Text("DJ").tag("dj")
                            Text("Chanteuse").tag("singer")
                            Text("Poupou").tag("poupou")
                            Text("Pop").tag("pop")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 285)
                        .onChange(of: store.helmetModel) {
                            if !store.hasAnyPopActive && store.eqStyle == "temples" {
                                store.eqStyle = "horizon"
                            }
                            store.notifyConfig()
                        }
                    }

                    if store.helmetModel == "poupou" || store.helmetModel == "pop" {
                        flavorSwatchRow(
                            selectedID: store.helmetModel == "pop" ? store.popFlavor : store.poupouFlavor,
                            model: store.helmetModel,
                            onSelect: { store.setSingleFlavor($0) }
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(accentColor.opacity(0.28), lineWidth: 1)
                )
        )
    }

    private func flavorSwatchRow(selectedID: String, model: String, onSelect: @escaping (String) -> Void) -> some View {
        let active = SugarPopFlavor.find(selectedID, forModel: model)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Saveur Sugar Pop")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.50))
                Spacer()
                Text(active.name)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(red: active.swatchRGB.0, green: active.swatchRGB.1, blue: active.swatchRGB.2))
            }
            HStack(spacing: 7) {
                ForEach(SugarPopFlavor.all) { fl in
                    let isSel = (fl.id == active.id)
                    let col = Color(red: fl.swatchRGB.0, green: fl.swatchRGB.1, blue: fl.swatchRGB.2)
                    Button(action: { onSelect(fl.id) }) {
                        ZStack {
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [Color.white.opacity(0.65), col, col.opacity(0.75)],
                                        center: .topLeading,
                                        startRadius: 1,
                                        endRadius: 13
                                    )
                                )
                                .frame(width: 19, height: 19)
                                .shadow(color: isSel ? col.opacity(0.85) : .clear, radius: 5)
                            if isSel {
                                Circle()
                                    .stroke(Color.white, lineWidth: 2)
                                    .frame(width: 24, height: 24)
                            } else {
                                Circle()
                                    .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
                                    .frame(width: 19, height: 19)
                            }
                        }
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(fl.name)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.top, 3)
    }

    // MARK: - 1-Click Luxury Ambiance Presets + User Custom Presets
    private var presetsBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                presetPill("Studio", icon: "sparkles") { store.applyPreset("studio") }
                presetPill("Concert", icon: "music.note") { store.applyPreset("concert") }
                presetPill("Duo Pop", icon: "display.2") { store.applyPreset("duo") }
                presetPill("Sanction", icon: "flame.fill") { store.applyPreset("sanction") }
            }

            HStack(spacing: 6) {
                if !store.customPresets.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(store.customPresets) { preset in
                                HStack(spacing: 4) {
                                    Button(action: { store.applyCustomPreset(preset) }) {
                                        Text(preset.name)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundColor(.white.opacity(0.88))
                                    }
                                    .buttonStyle(.plain)
                                    Button(action: { store.deleteCustomPreset(preset.id) }) {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundColor(.white.opacity(0.45))
                                    }
                                    .buttonStyle(.plain)
                                    .help("Supprimer ce preset")
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(accentColor.opacity(0.14))
                                        .overlay(Capsule().stroke(accentColor.opacity(0.32), lineWidth: 1))
                                )
                            }
                        }
                    }
                } else {
                    Text("Tes presets enregistrés")
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.38))
                    Spacer()
                }

                if store.isAddingPreset {
                    TextField("Nom du preset…", text: $store.newPresetName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .frame(width: 120)
                        .onSubmit {
                            store.saveCurrentAsCustomPreset(name: store.newPresetName)
                            store.newPresetName = ""
                            store.isAddingPreset = false
                        }
                    Button("OK") {
                        store.saveCurrentAsCustomPreset(name: store.newPresetName)
                        store.newPresetName = ""
                        store.isAddingPreset = false
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(accentColor)
                } else {
                    Button(action: { store.isAddingPreset = true }) {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("Sauver")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundColor(accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.06))
                                .overlay(Capsule().stroke(accentColor.opacity(0.35), lineWidth: 1))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func presetPill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(accentColor)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(cardBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(cardBorder, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Card 1: Audio & Equalizer
    private var audioCard: some View {
        sectionCard(title: "AUDIO & EQUALIZER", icon: "waveform") {
            VStack(spacing: 11) {
                HStack {
                    Text("Source")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.75))
                    Spacer()
                    Picker("", selection: $store.audioMode) {
                        Text("Système").tag(AudioSourceMode.systemAudio)
                        Text("Micro").tag(AudioSourceMode.microphone)
                        Text("Off").tag(AudioSourceMode.off)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 225)
                    .onChange(of: store.audioMode) { store.notifyAudioMode() }
                }

                if store.allScreens && store.connectedScreens.count > 1 {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Style EQ par écran")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.58))
                        ForEach(store.connectedScreens) { scr in
                            let scrModel = store.modelForScreen(scr.id)
                            let modelLabel = scrModel == "pop" ? "Pop" : (scrModel == "poupou" ? "Poupou" : (scrModel == "singer" ? "Chanteuse" : "DJ"))
                            HStack {
                                Text("Écran \(scr.index) · \(modelLabel)")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.white.opacity(0.78))
                                    .lineLimit(1)
                                Spacer()
                                if scrModel == "pop" {
                                    Picker("", selection: Binding(
                                        get: { store.eqStyleForScreen(scr.id) },
                                        set: { store.setEqStyle($0, forScreen: scr.id) }
                                    )) {
                                        Text("Arcs").tag("horizon")
                                        Text("Aurore").tag("sculpted")
                                        Text("Tempes").tag("temples")
                                    }
                                    .pickerStyle(.segmented)
                                    .frame(width: 225)
                                } else {
                                    Picker("", selection: Binding(
                                        get: { store.eqStyleForScreen(scr.id) },
                                        set: { store.setEqStyle($0, forScreen: scr.id) }
                                    )) {
                                        Text(scrModel == "singer" ? "Pulsation" : "Horizon").tag("horizon")
                                        Text(scrModel == "singer" ? "Ondes" : "Sculpté").tag("sculpted")
                                    }
                                    .pickerStyle(.segmented)
                                    .frame(width: 225)
                                }
                            }
                        }
                    }
                } else {
                    HStack {
                        Text("Style EQ")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.75))
                        Spacer()
                        if store.helmetModel == "pop" {
                            Picker("", selection: $store.eqStyle) {
                                Text("Arcs").tag("horizon")
                                Text("Aurore").tag("sculpted")
                                Text("Tempes").tag("temples")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 225)
                            .onChange(of: store.eqStyle) { store.notifyConfig() }
                        } else {
                            Picker("", selection: $store.eqStyle) {
                                Text(store.helmetModel == "singer" ? "Pulsation" : "Horizon").tag("horizon")
                                Text(store.helmetModel == "singer" ? "Ondes" : "Sculpté").tag("sculpted")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 225)
                            .onChange(of: store.eqStyle) { store.notifyConfig() }
                        }
                    }
                }

                sliderRow(
                    label: "Sensibilité audio",
                    value: $store.audioSensitivity,
                    range: 0.10...2.00,
                    format: { "\(Int(round($0 * 100)))%" }
                )

                Divider().background(Color.white.opacity(0.08))

                sliderRow(
                    label: "Intensité des ondes (oreilles)",
                    value: $store.shockwaveIntensity,
                    range: 0.00...1.50,
                    format: { $0 < 0.01 ? "Off" : "\(Int(round($0 * 100)))%" }
                )

                VStack(spacing: 4) {
                    HStack {
                        Text("Texture des ondes")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.78))
                        Spacer()
                        Text(store.shockwaveSoftness < 0.15 ? "Net (\(Int(round(store.shockwaveSoftness * 100)))%)"
                             : store.shockwaveSoftness > 0.85 ? "Voluptueux (\(Int(round(store.shockwaveSoftness * 100)))%)"
                             : "Diffus (\(Int(round(store.shockwaveSoftness * 100)))%)")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundColor(accentColor)
                    }
                    Slider(value: $store.shockwaveSoftness, in: 0.0...1.0)
                        .tint(accentColor)
                        .onChange(of: store.shockwaveSoftness) { store.notifyConfig() }
                    HStack {
                        Text("Net / Laser")
                            .font(.system(size: 9.5))
                            .foregroundColor(.white.opacity(0.38))
                        Spacer()
                        Button(action: { store.onTriggerTestShockwave?() }) {
                            HStack(spacing: 4) {
                                Image(systemName: "waveform.circle")
                                    .font(.system(size: 10))
                                Text("Tester l’onde")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundColor(accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(accentColor.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Text("Diffus / Voluptueux")
                            .font(.system(size: 9.5))
                            .foregroundColor(.white.opacity(0.38))
                    }
                }

                LiveAudioMeterView(meter: store.meterStore, accentColor: accentColor)
            }
        }
    }

    // MARK: - Card 2: Regard & Mouvement 3D du Casque
    private var motionCard: some View {
        sectionCard(title: "MOUVEMENT 3D & REGARD", icon: "cube.transparent") {
            VStack(spacing: 11) {
                HStack {
                    Text("Comportement")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.75))
                    Spacer()
                    Picker("", selection: $store.gazeMode) {
                        Text("Vivant").tag("living")
                        Text("Autonome").tag("auto")
                        Text("Fixe").tag("fixed")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 225)
                    .onChange(of: store.gazeMode) { store.notifyConfig() }
                }

                sliderRow(
                    label: "Amplitude des yeux",
                    value: $store.gazeAmplitude,
                    range: 0.0...2.00,
                    format: { "\(Int(round($0 * 100)))%" }
                )

                sliderRow(
                    label: "Mouvement 3D du casque",
                    value: $store.headMotion,
                    range: 0.0...1.50,
                    format: { "\(Int(round($0 * 100)))%" }
                )

                HStack(spacing: 7) {
                    actionButton("⚡ Boot") { store.onTriggerBoot?() }
                    actionButton("👁 Cligner") { store.onTriggerBlink?() }
                    actionButton("😉 Clin d’œil") { store.onTriggerWink?() }
                    actionButton("🔥 Drop") { store.onTriggerSpecialExpression?() }
                }
                .padding(.top, 2)

                Divider().background(Color.white.opacity(0.08))

                Toggle(isOn: $store.livingExpressions) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Clins d’œil naturels")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("Clins d’œil rares et organiques au repos")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.livingExpressions) { store.notifyConfig() }

                Toggle(isOn: $store.dropExpressions) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Réactions « Drop » (♥ / > <)")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("Affiche des cœurs ou chevrons LED sur les gros drops musicaux")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.dropExpressions) { store.notifyConfig() }

                Toggle(isOn: $store.dropTextEnabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Texte « DROP THE BASS » (drops majeurs)")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("Écrit séquentiellement DROP → THE → BASS en rythme avec les basses")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.dropTextEnabled) { store.notifyConfig() }

                if store.connectedScreens.count > 1 {
                    Toggle(isOn: $store.duoMode) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Mode Duo complice (multi-écrans)")
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.88))
                            Text("Les personnages échangent parfois un regard et un clin d’œil entre écrans")
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.45))
                        }
                    }
                    .toggleStyle(.switch)
                    .tint(accentColor)
                    .onChange(of: store.duoMode) { store.notifyConfig() }
                }
            }
        }
    }

    // MARK: - Card 3: Optique & Couleur
    private var opticsCard: some View {
        sectionCard(title: "OPTIQUE & COULEUR", icon: "sparkles") {
            VStack(spacing: 11) {
                HStack {
                    Text("Mode LED")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.75))
                    Spacer()
                    Picker("", selection: $store.colorMode) {
                        Text((store.helmetModel == "singer" || store.helmetModel == "pop") ? "Rose Signal" : "Bleu Signal").tag("blue")
                        Text("Rouge Sanction").tag("red")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 225)
                    .onChange(of: store.colorMode) { store.notifyConfig() }
                }

                sliderRow(
                    label: "Cadrage du casque",
                    value: $store.helmetScale,
                    range: 0.60...1.05,
                    format: { "\(Int(round($0 * 100)))%" }
                )

                sliderRow(
                    label: "Luminosité des LEDs",
                    value: $store.ledBrightness,
                    range: 0.25...1.50,
                    format: { "\(Int(round($0 * 100)))%" }
                )

                sliderRow(
                    label: "Intensité optique (Bloom HDR)",
                    value: $store.bloomStrength,
                    range: 0.40...1.50,
                    format: { "\(Int(round($0 * 100)))%" }
                )

                sliderRow(
                    label: "Lumière sommet du casque",
                    value: $store.crownLight,
                    range: 0.00...1.00,
                    format: { "\(Int(round($0 * 100)))%" }
                )

                Divider().background(Color.white.opacity(0.08))

                sliderRow(
                    label: "Halo studio arrière-plan",
                    value: $store.ambientHaloIntensity,
                    range: 0.00...1.00,
                    format: { $0 < 0.01 ? "Noir pur" : "\(Int(round($0 * 100)))%" }
                )

                if store.ambientHaloIntensity > 0.005 {
                    haloColorPickerRow
                }
            }
        }
    }

    private var haloColorPickerRow: some View {
        let activeLabel: String = {
            if store.ambientHaloColor == "auto" { return "Auto (personnage)" }
            if store.ambientHaloColor == "white" { return "Blanc Studio" }
            return SugarPopFlavor.all.first(where: { $0.id == store.ambientHaloColor })?.name ?? "Auto"
        }()
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Couleur du halo")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))
                Spacer()
                Text(activeLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(accentColor)
            }
            HStack(spacing: 5) {
                Button(action: {
                    store.ambientHaloColor = "auto"
                    store.notifyConfig()
                }) {
                    Text("Auto")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(store.ambientHaloColor == "auto" ? .black : .white.opacity(0.78))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule().fill(store.ambientHaloColor == "auto" ? Color.white : Color.white.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)

                Button(action: {
                    store.ambientHaloColor = "white"
                    store.notifyConfig()
                }) {
                    ZStack {
                        Circle().fill(Color(white: 0.88)).frame(width: 16, height: 16)
                        if store.ambientHaloColor == "white" {
                            Circle().stroke(Color.white, lineWidth: 2).frame(width: 21, height: 21)
                        }
                    }
                    .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Blanc Studio")

                ForEach(SugarPopFlavor.all) { fl in
                    let isSel = (store.ambientHaloColor == fl.id)
                    let col = Color(red: fl.swatchRGB.0, green: fl.swatchRGB.1, blue: fl.swatchRGB.2)
                    Button(action: {
                        store.ambientHaloColor = fl.id
                        store.notifyConfig()
                    }) {
                        ZStack {
                            Circle().fill(col).frame(width: 16, height: 16)
                                .shadow(color: isSel ? col.opacity(0.85) : .clear, radius: 4)
                            if isSel {
                                Circle().stroke(Color.white, lineWidth: 2).frame(width: 21, height: 21)
                            }
                        }
                        .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help(fl.name)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Card 4: Système & Économie de ressources
    private var systemCard: some View {
        sectionCard(title: "SYSTÈME & ÉCO RESSOURCES", icon: "leaf") {
            VStack(spacing: 9) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Cadence VSync (en mouvement)")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("30 fps divise la conso GPU par 2 (0 % au repos dans les 2 modes)")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.45))
                    }
                    Spacer()
                    Picker("", selection: $store.preferredFPS) {
                        Text("Éco 30 fps").tag(30)
                        Text("Fluide 60 fps").tag(60)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 185)
                    .onChange(of: store.preferredFPS) { store.notifyConfig() }
                }

                Divider().background(Color.white.opacity(0.08))

                Toggle(isOn: $store.autoBatteryEco) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Mode Éco Batterie automatique")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("Passe automatiquement à 30 fps & MSAA 2× sur batterie ou Mode Éco")
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.autoBatteryEco) { store.notifyConfig() }

                Divider().background(Color.white.opacity(0.08))

                Toggle(isOn: $store.batteryReactions) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Réactions batterie (≤ 20 % & charge)")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("Rouge Sanction sous 20 % • animation verte de remplissage au branchement")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.batteryReactions) { store.notifyConfig() }

                if store.batteryReactions {
                    HStack(spacing: 8) {
                        Picker("", selection: $store.chargeAnimStyle) {
                            Text("Yeux verts").tag("eyes")
                            Text("Tout le thème").tag("theme")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 215)
                        .onChange(of: store.chargeAnimStyle) { store.notifyConfig() }

                        Spacer()

                        Button(action: { store.onTriggerTestCharge?() }) {
                            HStack(spacing: 4) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 9.5, weight: .bold))
                                Text("Tester charge")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundColor(Color(red: 0.15, green: 0.96, blue: 0.50))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color(red: 0.06, green: 0.96, blue: 0.44).opacity(0.14))
                                    .overlay(Capsule().stroke(Color(red: 0.06, green: 0.96, blue: 0.44).opacity(0.40), lineWidth: 1))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().background(Color.white.opacity(0.08))

                Toggle(isOn: $store.autoNightMode) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Mode Nuit automatique (21h30 – 7h)")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("Adoucit automatiquement les LEDs et le bloom le soir")
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.autoNightMode) { store.notifyConfig() }

                Divider().background(Color.white.opacity(0.08))

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Saveur surprise auto")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("Change la saveur Poupou / Pop automatiquement")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.45))
                    }
                    Spacer()
                    Picker("", selection: $store.flavorRotationMode) {
                        Text("Off").tag("off")
                        Text("Déverrouil.").tag("unlock")
                        Text("1 h").tag("hourly")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 195)
                    .onChange(of: store.flavorRotationMode) { store.notifyConfig() }
                }

                Divider().background(Color.white.opacity(0.08))

                Toggle(isOn: $store.globalHotkeysEnabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Raccourcis clavier globaux")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("⌥⌘P Pause • ⌥⌘C Saveur suivante • ⌥⌘R Rouge Sanction")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.globalHotkeysEnabled) { store.notifyConfig() }

                Divider().background(Color.white.opacity(0.08))

                Toggle(isOn: $store.autoPauseBackground) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Pause auto quand une fenêtre masque le bureau")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.88))
                        Text("Coupe le rendu GPU (0 %) dès que tes apps recouvrent l’écran")
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.autoPauseBackground) { store.notifyConfig() }

                Divider().background(Color.white.opacity(0.08))

                Toggle(isOn: $store.allScreens) {
                    Text("Afficher sur tous les écrans")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.88))
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.allScreens) { store.notifyConfig() }

                Divider().background(Color.white.opacity(0.08))

                Toggle(isOn: $store.launchAtLogin) {
                    Text("Lancer au démarrage du Mac")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.88))
                }
                .toggleStyle(.switch)
                .tint(accentColor)
                .onChange(of: store.launchAtLogin) { store.notifyLaunchAtLogin() }

                Divider().background(Color.white.opacity(0.08))

                Toggle(isOn: Binding(
                    get: { !store.paused },
                    set: { active in
                        store.paused = !active
                        store.notifyConfig()
                    }
                )) {
                    Text("Animation active")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.88))
                }
                .toggleStyle(.switch)
                .tint(accentColor)
            }
        }
    }

    private var footerRow: some View {
        HStack {
            Button(action: { store.resetDefaults() }) {
                Text("Réinitialiser par défaut")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.55))
            }
            .buttonStyle(.plain)
            Spacer()
            Text("30 fps éco en veille • 60 fps actif")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.35))
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private func sectionCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(accentColor)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.white.opacity(0.52))
            }
            content()
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(cardBorder, lineWidth: 1)
                )
        )
    }

    private func sliderRow(label: String, value: Binding<Double>, range: ClosedRange<Double>, format: @escaping (Double) -> String) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.78))
                Spacer()
                Text(format(value.wrappedValue))
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundColor(accentColor)
            }
            Slider(value: value, in: range)
                .tint(accentColor)
                .onChange(of: value.wrappedValue) { store.notifyConfig() }
        }
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.white.opacity(0.9))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.white.opacity(0.11), lineWidth: 1)
                        )
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Window Controller
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: WallpaperSettingsStore
    private let audioEngine: AudioCaptureEngine
    private var meterTimer: Timer?

    init(store: WallpaperSettingsStore, audioEngine: AudioCaptureEngine) {
        self.store = store
        self.audioEngine = audioEngine
        super.init()
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(store: store))
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 450, height: 765),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "Réglages — Helmet Wallpaper"
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.isMovableByWindowBackground = true
            win.backgroundColor = NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.08, alpha: 1.0)
            win.isReleasedWhenClosed = false
            win.level = .floating
            win.contentViewController = hosting
            win.delegate = self
            win.center()
            self.window = win
        }

        store.connectedScreens = WallpaperWindowManager.currentScreens()
        startMeterTimer()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        stopMeterTimer()
    }

    private func startMeterTimer() {
        stopMeterTimer()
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
        meterTimer?.invalidate()
        meterTimer = nil
    }
}
