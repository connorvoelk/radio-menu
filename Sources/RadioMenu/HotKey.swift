import Carbon.HIToolbox
import Foundation

/// A global hotkey via Carbon's RegisterEventHotKey. Needs no Accessibility
/// permission and reports both press and release, so the menu can behave like
/// a hold-to-open game menu.
final class HotKey {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    /// False when macOS or another app already has this shortcut.
    private(set) var isRegistered = false
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    init(keyCode: Int, modifiers: Int) {
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return noErr }
            let hotKey = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async {
                if pressed { hotKey.onPress?() } else { hotKey.onRelease?() }
            }
            return noErr
        }, types.count, &types, me, &handlerRef)

        let id = EventHotKeyID(signature: OSType(0x524D_4E55), id: 1) // "RMNU"
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        isRegistered = status == noErr
        if status != noErr { print("[hotkey] register failed: \(status)") }
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
