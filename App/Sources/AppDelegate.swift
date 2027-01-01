import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var statusMenuTitleItem: NSMenuItem?
    private var audioEngine = AudioCaptureEngine()
    private let hotkeyManager = GlobalHotkeyManager()
    private var wallpaperManager: WallpaperWindowManager!
    private var settingsStore: WallpaperSettingsStore!
    private var settingsController: SettingsWindowController!

    private var config = WallpaperConfig()
    private var customPresets: [CustomWallpaperPreset] = []
    private var audioMode: AudioSourceMode = .systemAudio

    private let defaults = UserDefaults.standard
    private let launchAgentLabel = "com.vianney.helmetwallpaper"

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent macOS from silently killing this menu-bar desktop wallpaper app ("No windows open yet")
        ProcessInfo.processInfo.disableAutomaticTermination("HelmetWallpaper active desktop wallpaper")
        ProcessInfo.processInfo.disableSuddenTermination()
        loadPreferences()

        wallpaperManager = WallpaperWindowManager(audioEngine: audioEngine, config: config)
        settingsStore = WallpaperSettingsStore(
            config: config,
            audioMode: audioMode,
            launchAtLogin: isLaunchAtLoginEnabled(),
            screens: WallpaperWindowManager.currentScreens(),
            customPresets: customPresets
        )
        settingsController = SettingsWindowController(store: settingsStore, audioEngine: audioEngine)

        wireCallbacks()
        setupStatusBar()
        settingsStore.updates.onReminderChange = { [weak self] in
            self?.updateStatusBarIcon()
            self?.rebuildMenu()
        }
        settingsStore.updates.start()
        hotkeyManager.setEnabled(config.globalHotkeysEnabled)
        wallpaperManager.start()
        audioEngine.setMode(audioMode)
        rebuildMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.setEnabled(false)
        audioEngine.stop()
        wallpaperManager.stop()
    }

    private func wireCallbacks() {
        audioEngine.onStatusChange = { [weak self] text in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.settingsStore.statusStore.audioStatusText != text {
                    self.settingsStore.statusStore.audioStatusText = text
                    self.statusMenuTitleItem?.title = "\(text) • \(self.settingsStore.statusStore.resourceStatusText)"
                }
            }
        }

        wallpaperManager.onResourceStateChange = { [weak self] text in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.settingsStore.statusStore.resourceStatusText != text {
                    self.settingsStore.statusStore.resourceStatusText = text
                    self.statusMenuTitleItem?.title = "\(self.audioEngine.statusDescription) • \(text)"
                }
            }
        }

        wallpaperManager.onScreensChanged = { [weak self] screens in
            DispatchQueue.main.async {
                self?.settingsStore.connectedScreens = screens
            }
        }

        wallpaperManager.onRequestFlavorRotation = { [weak self] in
            DispatchQueue.main.async {
                self?.settingsStore.rotateRandomFlavor()
            }
        }

        settingsStore.onConfigChanged = { [weak self] newCfg in
            guard let self = self else { return }
            self.config = newCfg
            self.savePreferences()
            self.hotkeyManager.setEnabled(newCfg.globalHotkeysEnabled)
            self.wallpaperManager.applyConfig(newCfg)
            self.updateStatusBarIcon()
            self.rebuildMenu()
        }

        settingsStore.onCustomPresetsChanged = { [weak self] presets in
            guard let self = self else { return }
            self.customPresets = presets
            self.saveCustomPresets()
            self.rebuildMenu()
        }

        hotkeyManager.onTogglePause = { [weak self] in
            self?.togglePause()
        }
        hotkeyManager.onNextFlavor = { [weak self] in
            self?.settingsStore.cycleNextFlavor()
        }
        hotkeyManager.onToggleSanction = { [weak self] in
            guard let self = self else { return }
            self.settingsStore.colorMode = (self.settingsStore.colorMode == "red") ? "blue" : "red"
            self.settingsStore.notifyConfig()
        }

        settingsStore.onAudioModeChanged = { [weak self] newMode in
            guard let self = self else { return }
            self.audioMode = newMode
            self.audioEngine.setMode(newMode)
            self.savePreferences()
            self.rebuildMenu()
        }

        settingsStore.onLaunchAtLoginChanged = { [weak self] enabled in
            self?.setLaunchAtLogin(enabled)
        }

        settingsStore.onTriggerBoot = { [weak self] in self?.wallpaperManager.triggerBoot() }
        settingsStore.onTriggerBlink = { [weak self] in self?.wallpaperManager.triggerBlink() }
        settingsStore.onTriggerFocus = { [weak self] in self?.wallpaperManager.triggerFocus() }
        settingsStore.onTriggerWink = { [weak self] in self?.wallpaperManager.triggerWink() }
        settingsStore.onPreviewDrop = { [weak self] kind in self?.wallpaperManager.previewDrop(kind) }
        settingsStore.onTriggerTestShockwave = { [weak self] in self?.wallpaperManager.triggerTestShockwave() }
        settingsStore.onTriggerTestCharge = { [weak self] in self?.wallpaperManager.triggerChargeAnimation() }
    }

    // MARK: - Preferences
    private func loadPreferences() {
        if let hm = defaults.string(forKey: "helmetModel") { config.helmetModel = hm }
        if let psm = defaults.dictionary(forKey: "perScreenModels") as? [String: String] { config.perScreenModels = psm }
        if let pf = defaults.string(forKey: "poupouFlavor") { config.poupouFlavor = pf }
        if let ppf = defaults.string(forKey: "popFlavor") { config.popFlavor = ppf }
        if let psf = defaults.dictionary(forKey: "perScreenFlavors") as? [String: String] { config.perScreenFlavors = psf }
        if let eq = defaults.string(forKey: "eqStyle") { config.eqStyle = eq }
        if let peq = defaults.dictionary(forKey: "perScreenEqStyles") as? [String: String] { config.perScreenEqStyles = peq }
        if let cm = defaults.string(forKey: "colorMode") { config.colorMode = cm }
        if let gz = defaults.string(forKey: "gazeMode") { config.gazeMode = gz }
        if defaults.object(forKey: "gazeAmplitude") != nil { config.gazeAmplitude = defaults.double(forKey: "gazeAmplitude") }
        if defaults.object(forKey: "headMotion") != nil { config.headMotion = defaults.double(forKey: "headMotion") }
        if defaults.object(forKey: "helmetScale") != nil { config.helmetScale = defaults.double(forKey: "helmetScale") }
        if defaults.object(forKey: "ledBrightness") != nil { config.ledBrightness = defaults.double(forKey: "ledBrightness") }
        if defaults.object(forKey: "bloomStrength") != nil { config.bloomStrength = defaults.double(forKey: "bloomStrength") }
        if defaults.object(forKey: "crownLight") != nil { config.crownLight = defaults.double(forKey: "crownLight") }
        if defaults.object(forKey: "ambientHaloIntensity") != nil { config.ambientHaloIntensity = defaults.double(forKey: "ambientHaloIntensity") }
        if let hc = defaults.string(forKey: "ambientHaloColor") { config.ambientHaloColor = hc }
        if defaults.object(forKey: "shockwaveIntensity") != nil { config.shockwaveIntensity = defaults.double(forKey: "shockwaveIntensity") }
        if defaults.object(forKey: "shockwaveSoftness") != nil { config.shockwaveSoftness = defaults.double(forKey: "shockwaveSoftness") }
        if defaults.object(forKey: "audioSensitivity") != nil { config.audioSensitivity = defaults.double(forKey: "audioSensitivity") }
        config.bassNodAmount = BassNod.restoredAmount(
            defaults.object(forKey: "bassNodAmount") as? Double,
            legacyEnabled: defaults.object(forKey: "bassNodEnabled") as? Bool
        )
        if let alternate = defaults.object(forKey: "alternateBassNods") as? Bool { config.alternateBassNods = alternate }
        if defaults.object(forKey: "livingExpressions") != nil { config.livingExpressions = defaults.bool(forKey: "livingExpressions") }
        if defaults.object(forKey: "dropExpressions") != nil { config.dropExpressions = defaults.bool(forKey: "dropExpressions") }
        if defaults.object(forKey: "dropTextEnabled") != nil { config.dropTextEnabled = defaults.bool(forKey: "dropTextEnabled") }
        if defaults.object(forKey: "duoMode") != nil { config.duoMode = defaults.bool(forKey: "duoMode") }
        if defaults.object(forKey: "autoBatteryEco") != nil { config.autoBatteryEco = defaults.bool(forKey: "autoBatteryEco") }
        if defaults.object(forKey: "autoNightMode") != nil { config.autoNightMode = defaults.bool(forKey: "autoNightMode") }
        if defaults.object(forKey: "batteryReactions") != nil { config.batteryReactions = defaults.bool(forKey: "batteryReactions") }
        if let cs = defaults.string(forKey: "chargeAnimStyle") { config.chargeAnimStyle = cs }
        if let fr = defaults.string(forKey: "flavorRotationMode") { config.flavorRotationMode = fr }
        if defaults.object(forKey: "globalHotkeysEnabled") != nil { config.globalHotkeysEnabled = defaults.bool(forKey: "globalHotkeysEnabled") }
        if defaults.object(forKey: "autoPauseBackground") != nil { config.autoPauseBackground = defaults.bool(forKey: "autoPauseBackground") }
        if defaults.object(forKey: "preferredFPS") != nil { config.preferredFPS = defaults.integer(forKey: "preferredFPS") }
        if defaults.object(forKey: "allScreens") != nil { config.allScreens = defaults.bool(forKey: "allScreens") }
        if let am = defaults.string(forKey: "audioMode"), let parsed = AudioSourceMode(rawValue: am) {
            audioMode = parsed
        }
        if let data = defaults.data(forKey: "customPresets"),
           let decoded = try? JSONDecoder().decode([CustomWallpaperPreset].self, from: data) {
            customPresets = decoded
        }
    }

    private func saveCustomPresets() {
        if let data = try? JSONEncoder().encode(customPresets) {
            defaults.set(data, forKey: "customPresets")
        }
    }

    private func savePreferences() {
        defaults.set(config.helmetModel, forKey: "helmetModel")
        defaults.set(config.perScreenModels, forKey: "perScreenModels")
        defaults.set(config.poupouFlavor, forKey: "poupouFlavor")
        defaults.set(config.popFlavor, forKey: "popFlavor")
        defaults.set(config.perScreenFlavors, forKey: "perScreenFlavors")
        defaults.set(config.eqStyle, forKey: "eqStyle")
        defaults.set(config.perScreenEqStyles, forKey: "perScreenEqStyles")
        defaults.set(config.colorMode, forKey: "colorMode")
        defaults.set(config.gazeMode, forKey: "gazeMode")
        defaults.set(config.gazeAmplitude, forKey: "gazeAmplitude")
        defaults.set(config.headMotion, forKey: "headMotion")
        defaults.set(config.helmetScale, forKey: "helmetScale")
        defaults.set(config.ledBrightness, forKey: "ledBrightness")
        defaults.set(config.bloomStrength, forKey: "bloomStrength")
        defaults.set(config.crownLight, forKey: "crownLight")
        defaults.set(config.ambientHaloIntensity, forKey: "ambientHaloIntensity")
        defaults.set(config.ambientHaloColor, forKey: "ambientHaloColor")
        defaults.set(config.shockwaveIntensity, forKey: "shockwaveIntensity")
        defaults.set(config.shockwaveSoftness, forKey: "shockwaveSoftness")
        defaults.set(config.audioSensitivity, forKey: "audioSensitivity")
        defaults.set(config.bassNodAmount, forKey: "bassNodAmount")
        defaults.set(config.alternateBassNods, forKey: "alternateBassNods")
        defaults.set(config.livingExpressions, forKey: "livingExpressions")
        defaults.set(config.dropExpressions, forKey: "dropExpressions")
        defaults.set(config.dropTextEnabled, forKey: "dropTextEnabled")
        defaults.set(config.duoMode, forKey: "duoMode")
        defaults.set(config.autoBatteryEco, forKey: "autoBatteryEco")
        defaults.set(config.autoNightMode, forKey: "autoNightMode")
        defaults.set(config.batteryReactions, forKey: "batteryReactions")
        defaults.set(config.chargeAnimStyle, forKey: "chargeAnimStyle")
        defaults.set(config.flavorRotationMode, forKey: "flavorRotationMode")
        defaults.set(config.globalHotkeysEnabled, forKey: "globalHotkeysEnabled")
        defaults.set(config.autoPauseBackground, forKey: "autoPauseBackground")
        defaults.set(config.preferredFPS, forKey: "preferredFPS")
        defaults.set(config.allScreens, forKey: "allScreens")
        defaults.set(audioMode.rawValue, forKey: "audioMode")
    }

    // MARK: - Status Bar UI (Dynamic character silhouette icon!)
    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusBarIcon()
    }

    private func updateStatusBarIcon() {
        guard let btn = statusItem?.button else { return }
        let primaryModel: String
        if config.allScreens, let firstScreen = WallpaperWindowManager.currentScreens().first {
            primaryModel = config.model(forDisplayID: firstScreen.id)
        } else {
            primaryModel = config.helmetModel
        }
        btn.image = makeCharacterMenuBarIcon(model: primaryModel, size: NSSize(width: 20, height: 20))
        let pending = settingsStore.updates.available
        btn.title = pending == nil ? "" : "↑"
        statusItem.length = pending == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
        btn.toolTip = pending.map { "Helmet Wallpaper \($0) disponible" } ?? "Helmet Wallpaper 3D"
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let statusTitle = NSMenuItem(title: "\(audioEngine.statusDescription) • \(settingsStore.statusStore.resourceStatusText)", action: nil, keyEquivalent: "")
        statusTitle.isEnabled = false
        statusMenuTitleItem = statusTitle
        menu.addItem(statusTitle)
        menu.addItem(.separator())

        menu.addItem(makeItem("Réglages…", action: #selector(openSettings), key: ","))
        let updates = settingsStore.updates
        let updateTitle = updates.available.map { "Mise à jour \($0) disponible…" } ?? "Rechercher des mises à jour…"
        let check = NSMenuItem(title: updateTitle, action: #selector(Updates.check(_:)), keyEquivalent: "")
        check.target = updates
        menu.addItem(check)
        menu.addItem(.separator())

        let djItem = makeItem("Casque DJ", action: #selector(selectHelmetDJ))
        djItem.state = (config.helmetModel != "singer" && config.helmetModel != "poupou" && config.helmetModel != "pop") ? .on : .off
        menu.addItem(djItem)
        let singerItem = makeItem("Casque Chanteuse", action: #selector(selectHelmetSinger))
        singerItem.state = (config.helmetModel == "singer") ? .on : .off
        menu.addItem(singerItem)
        let poupouItem = makeItem("Poupou DJ", action: #selector(selectHelmetPoupou))
        poupouItem.state = (config.helmetModel == "poupou") ? .on : .off
        menu.addItem(poupouItem)
        let popItem = makeItem("Pop (Féminin)", action: #selector(selectHelmetPop))
        popItem.state = (config.helmetModel == "pop") ? .on : .off
        menu.addItem(popItem)
        let surprise = makeItem("Surprise !", action: #selector(surpriseHelmet))
        surprise.image = NSImage(systemSymbolName: "dice.fill", accessibilityDescription: nil)
        surprise.toolTip = "Changer le casque de l’écran principal au hasard"
        menu.addItem(surprise)

        // Sugar Pop Run flavor submenu (for Poupou & Pop!)
        let flavorRoot = NSMenuItem(title: "Saveurs Poupou & Pop", action: nil, keyEquivalent: "")
        let flavorMenu = NSMenu()
        let activeFlavorID = (config.helmetModel == "pop") ? config.popFlavor : config.poupouFlavor
        for fl in SugarPopFlavor.all {
            let item = NSMenuItem(title: fl.name, action: #selector(selectFlavor(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = fl.id
            item.image = makeColorDotImage(r: fl.swatchRGB.0, g: fl.swatchRGB.1, b: fl.swatchRGB.2)
            item.state = ((config.helmetModel == "poupou" || config.helmetModel == "pop") && activeFlavorID == fl.id) ? .on : .off
            flavorMenu.addItem(item)
        }
        flavorRoot.submenu = flavorMenu
        menu.addItem(flavorRoot)
        menu.addItem(.separator())

        // 1-Click Ambiance Presets submenu
        let presetsRoot = NSMenuItem(title: "Ambiances", action: nil, keyEquivalent: "")
        let presetsMenu = NSMenu()
        presetsMenu.addItem(makeItem("✦ Studio Sobre", action: #selector(presetStudio)))
        presetsMenu.addItem(makeItem("♫ Live Concert", action: #selector(presetConcert)))
        presetsMenu.addItem(makeItem("👯 Duo Poupou & Pop", action: #selector(presetDuo)))
        presetsMenu.addItem(makeItem("🔥 Alerte Rouge Sanction", action: #selector(presetSanction)))
        if !customPresets.isEmpty {
            presetsMenu.addItem(.separator())
            for cp in customPresets {
                let item = NSMenuItem(title: "★ \(cp.name)", action: #selector(applyCustomPresetMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = cp.id
                presetsMenu.addItem(item)
            }
        }
        presetsRoot.submenu = presetsMenu
        menu.addItem(presetsRoot)
        menu.addItem(.separator())

        menu.addItem(makeItem("⚡ Rejouer Boot-up", action: #selector(actionBoot), key: "b"))
        menu.addItem(makeItem("😉 Clin d’œil", action: #selector(actionWink)))
        menu.addItem(makeItem("🎭 Tester la réaction du casque", action: #selector(actionReaction)))
        menu.addItem(makeItem("🔥 Tester « DROP THE BASS »", action: #selector(actionSpecialExpr)))
        let dropTextItem = makeItem("Texte « DROP THE BASS » auto", action: #selector(toggleDropText))
        dropTextItem.state = config.dropTextEnabled ? .on : .off
        menu.addItem(dropTextItem)
        menu.addItem(makeItem("◎ Tester l’onde sonore", action: #selector(actionTestWave)))
        menu.addItem(makeItem("🔋 Animation de charge", action: #selector(actionTestCharge)))
        menu.addItem(.separator())

        menu.addItem(makeItem(config.paused ? "▶ Reprendre l'animation" : "⏸ Mettre en pause", action: #selector(togglePause), key: "p"))
        menu.addItem(makeItem("Quitter Helmet Wallpaper", action: #selector(quitApp), key: "q"))

        statusItem.menu = menu
    }

    private func makeItem(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func makeColorDotImage(r: Double, g: Double, b: Double) -> NSImage {
        let sz = NSSize(width: 12, height: 12)
        let img = NSImage(size: sz)
        img.lockFocus()
        let rect = NSRect(x: 1, y: 1, width: 10, height: 10)
        NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1.0).setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor(white: 1.0, alpha: 0.35).setStroke()
        let border = NSBezierPath(ovalIn: rect)
        border.lineWidth = 0.8
        border.stroke()
        img.unlockFocus()
        img.isTemplate = false
        return img
    }

    // MARK: - Actions
    @objc private func openSettings() {
        settingsController.show()
    }

    @objc private func surpriseHelmet() {
        settingsStore.surprise(on: nil)
    }

    @objc private func selectHelmetDJ() {
        settingsStore.helmetModel = "dj"
        settingsStore.perScreenModels.removeAll()
        settingsStore.notifyConfig()
    }

    @objc private func selectHelmetSinger() {
        settingsStore.helmetModel = "singer"
        settingsStore.perScreenModels.removeAll()
        settingsStore.notifyConfig()
    }

    @objc private func selectHelmetPoupou() {
        settingsStore.helmetModel = "poupou"
        settingsStore.perScreenModels.removeAll()
        settingsStore.notifyConfig()
    }

    @objc private func selectHelmetPop() {
        settingsStore.helmetModel = "pop"
        settingsStore.perScreenModels.removeAll()
        settingsStore.perScreenFlavors.removeAll()
        settingsStore.notifyConfig()
    }

    @objc private func selectFlavor(_ sender: NSMenuItem) {
        guard let flavorID = sender.representedObject as? String else { return }
        // If user was on DJ or Singer, switch naturally to Poupou or Pop depending on the signature flavor
        if settingsStore.helmetModel != "poupou" && settingsStore.helmetModel != "pop" {
            settingsStore.helmetModel = (flavorID == "framboise" || flavorID == "violette" || flavorID == "mandarine" || flavorID == "grenadine") ? "pop" : "poupou"
            settingsStore.perScreenModels.removeAll()
        }
        settingsStore.setSingleFlavor(flavorID)
    }

    @objc private func togglePause() {
        settingsStore.paused.toggle()
        settingsStore.notifyConfig()
    }

    @objc private func actionBoot() { wallpaperManager.triggerBoot() }
    @objc private func actionBlink() { wallpaperManager.triggerBlink() }
    @objc private func actionFocus() { wallpaperManager.triggerFocus() }
    @objc private func actionWink() { wallpaperManager.triggerWink() }
    @objc private func actionReaction() { wallpaperManager.previewDrop(.major) }
    @objc private func actionSpecialExpr() { wallpaperManager.previewDrop(.exceptional) }
    @objc private func toggleDropText() {
        settingsStore.dropTextEnabled.toggle()
        settingsStore.notifyConfig()
    }
    @objc private func actionTestWave() { wallpaperManager.triggerTestShockwave() }
    @objc private func actionTestCharge() { wallpaperManager.triggerChargeAnimation() }

    @objc private func applyCustomPresetMenu(_ sender: NSMenuItem) {
        guard let pid = sender.representedObject as? String,
              let preset = customPresets.first(where: { $0.id == pid }) else { return }
        settingsStore.applyCustomPreset(preset)
    }

    @objc private func presetStudio() { settingsStore.applyPreset("studio") }
    @objc private func presetConcert() { settingsStore.applyPreset("concert") }
    @objc private func presetDuo() { settingsStore.applyPreset("duo") }
    @objc private func presetSanction() { settingsStore.applyPreset("sanction") }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Launch at Login via User LaunchAgent
    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    private func isLaunchAtLoginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let fm = FileManager.default
        if !enabled {
            try? fm.removeItem(at: launchAgentURL)
        } else {
            let execPath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            try? fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: launchAgentURL)
            }
        }
    }
}
