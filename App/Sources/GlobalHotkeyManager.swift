import Carbon

/// Zero-permission native Carbon global hotkeys (⌥⌘P Pause, ⌥⌘C Next Flavor, ⌥⌘R Toggle Sanction).
final class GlobalHotkeyManager {
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var isRegistered = false

    var onTogglePause: (() -> Void)?
    var onNextFlavor: (() -> Void)?
    var onToggleSanction: (() -> Void)?

    private static let signature: OSType = 0x484C4D54 // 'HLMT'

    func setEnabled(_ enabled: Bool) {
        if enabled == isRegistered { return }
        if enabled {
            register()
        } else {
            unregister()
        }
    }

    deinit {
        unregister()
    }

    private func register() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData = userData, let event = event else { return noErr }
                var hkID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard err == noErr else { return noErr }
                let mgr = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    switch hkID.id {
                    case 1: mgr.onTogglePause?()
                    case 2: mgr.onNextFlavor?()
                    case 3: mgr.onToggleSanction?()
                    default: break
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
        guard status == noErr else { return }

        let mods = UInt32(cmdKey | optionKey)
        // ANSI key codes: P = 35, C = 8, R = 15
        let bindings: [(UInt32, UInt32)] = [(1, 35), (2, 8), (3, 15)]
        for (id, keyCode) in bindings {
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: Self.signature, id: id)
            if RegisterEventHotKey(keyCode, mods, hkID, GetApplicationEventTarget(), 0, &ref) == noErr,
               let r = ref {
                hotKeyRefs.append(r)
            }
        }
        isRegistered = true
    }

    private func unregister() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        isRegistered = false
    }
}
