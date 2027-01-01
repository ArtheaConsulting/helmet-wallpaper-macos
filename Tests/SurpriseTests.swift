import Foundation

// Compile with App/Sources (except main.swift) and the pinned Sparkle SDK.
@main
struct SurpriseTests {
    static func main() {
        let models = WallpaperSettingsStore.models
        let screens = models.indices.map {
            ScreenDescriptor(id: String($0), index: $0 + 1, name: "Test", isMain: $0 == 0, resolution: "1920×1080")
        }
        let settings = WallpaperSettingsStore(config: WallpaperConfig(), audioMode: .systemAudio,
            launchAtLogin: false, screens: screens)
        precondition(settings.currentConfig.alternateBassNods)
        settings.alternateBassNods = false
        settings.bassNodAmount = 0.82
        settings.saveCurrentAsCustomPreset(name: "Simple")
        let data = try! JSONEncoder().encode(settings.customPresets.last!)
        var preset = try! JSONDecoder().decode(CustomWallpaperPreset.self, from: data)
        settings.alternateBassNods = true
        settings.bassNodAmount = 0
        settings.applyCustomPreset(preset)
        precondition(!settings.currentConfig.alternateBassNods && settings.currentConfig.bassNodAmount == 0.82)
        preset.alternateBassNods = nil
        preset.bassNodAmount = 0
        settings.applyCustomPreset(preset)
        precondition(!settings.currentConfig.alternateBassNods && settings.currentConfig.bassNodAmount == 0)
        print("PASS custom nod settings and legacy presets")
        var draws = 0
        for count in 0...screens.count {
            for target in 0..<max(1, count) {
                for start in models {
                    var config = WallpaperConfig()
                    config.allScreens = count > 0
                    config.helmetModel = start
                    config.preferredFPS = 60
                    config.perScreenModels = ["offline": "pop"]
                    config.perScreenFlavors = ["offline": "glacier"]
                    if count > 1 {
                        for i in 1..<count { config.perScreenModels[String(i)] = models[i] }
                    }
                    let active = Array(screens.prefix(count))
                    let store = WallpaperSettingsStore(config: config, audioMode: .systemAudio,
                        launchAtLogin: false, screens: active)
                    var changes = 0
                    store.onConfigChanged = { _ in changes += 1 }
                    let id = String(target)
                    for n in 1...25 {
                        let before = store.currentConfig
                        let previous = before.model(forDisplayID: id)
                        let others = active.filter { $0.id != id }
                        let occupied = others.map { before.model(forDisplayID: $0.id) }
                        store.surprise(on: target == 0 ? nil : id)
                        let after = store.currentConfig
                        let next = after.model(forDisplayID: id)
                        precondition(changes == n && after.preferredFPS == 60)
                        precondition(next != previous && models.contains(next))
                        if models.contains(where: { $0 != previous && !occupied.contains($0) }) {
                            precondition(!occupied.contains(next))
                        }
                        if next == "poupou" || next == "pop" {
                            let flavor = after.flavorID(forDisplayID: id, model: next)
                            precondition(flavor != before.flavorID(forDisplayID: id, model: previous))
                            precondition(SugarPopFlavor.all.contains { $0.id == flavor })
                        }
                        for other in others {
                            let model = before.model(forDisplayID: other.id)
                            precondition(after.model(forDisplayID: other.id) == model)
                            if model == "poupou" || model == "pop" {
                                precondition(before.flavorID(forDisplayID: other.id, model: model)
                                    == after.flavorID(forDisplayID: other.id, model: model))
                            }
                        }
                        precondition(after.perScreenModels["offline"] == "pop" && after.perScreenFlavors["offline"] == "glacier")
                        draws += 1
                    }
                }
            }
        }
        print("PASS \(draws) surprise draws")
    }
}
