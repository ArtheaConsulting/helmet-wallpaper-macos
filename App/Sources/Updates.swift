import AppKit
import Sparkle

/// One updater for the whole application, independent of the display links.
final class Updates: NSObject, ObservableObject, SPUStandardUserDriverDelegate {
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    private var observations: [NSKeyValueObservation] = []
    @Published private(set) var automatic = true
    @Published private(set) var canCheck = false
    @Published private(set) var available: String?
    var onReminderChange: (() -> Void)?

    func start() {
        controller.startUpdater()
        let updater = controller.updater
        observations = [
            updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) { [weak self] value, _ in
                self?.automatic = value.automaticallyChecksForUpdates
            },
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] value, _ in
                self?.canCheck = value.canCheckForUpdates
            }
        ]
    }

    func setAutomatic(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    @objc func check(_ sender: Any?) {
        controller.checkForUpdates(sender)
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
                                                   forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        guard !state.userInitiated else { return }
        available = update.displayVersionString
        onReminderChange?()
    }

    func standardUserDriverWillFinishUpdateSession() {
        guard available != nil else { return }
        available = nil
        onReminderChange?()
    }
}
