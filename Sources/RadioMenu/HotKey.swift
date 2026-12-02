import Carbon.HIToolbox
import AppKit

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

/// A hotkey made of modifiers alone, like ⌃⌘: hold them to open, tap them to keep the strip
/// open. macOS has no shortcut API for that, so this watches which modifiers are down
/// (which needs no permission) and counts key presses to ignore ⌃⌘ when it's part of another
/// shortcut, like ⌃⌘F.
final class ModifierHotKey {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    private let flags: NSEvent.ModifierFlags
    private var timer: Timer?
    private var downSince: Date?
    private var keysAtDown: UInt32 = 0
    private var pressed = false
    private var spoiled = false

    /// How long the modifiers must be held, alone, before the strip opens.
    private static let holdDelay: TimeInterval = 0.18

    init(flags: NSEvent.ModifierFlags) {
        self.flags = flags
        let timer = Timer(timeInterval: 1.0 / 40, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    deinit { timer?.invalidate() }

    private func tick() {
        let held = NSEvent.modifierFlags.intersection([.control, .option, .shift, .command])
        let keys = CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
        if held == flags {
            if downSince == nil {
                downSince = Date()
                keysAtDown = keys
                spoiled = false
            }
            // Pressing another key makes it a different shortcut, unless the strip is already up
            // (then that key is browsing it).
            if keys != keysAtDown && !pressed { spoiled = true }
            if !pressed, !spoiled, let since = downSince, Date().timeIntervalSince(since) >= Self.holdDelay {
                pressed = true
                onPress?()
            }
        } else if let since = downSince {
            // Letting go of the modifiers one at a time: wait until they're all up.
            if !pressed, !held.isEmpty, flags.isSuperset(of: held) { return }
            downSince = nil
            if pressed {
                pressed = false
                onRelease?()
            } else if !spoiled, keys == keysAtDown, held.isEmpty, Date().timeIntervalSince(since) < Self.holdDelay {
                onPress?()   // a quick tap: open and stay open
                onRelease?()
            }
        }
    }
}
