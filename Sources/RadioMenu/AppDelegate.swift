import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Screen-sized overlay that never activates the app, so whatever you were
/// using keeps focus once the strip closes. Only the top band is drawn.
final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
}

final class OverlayHostingView: NSHostingView<StripView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let player = Player()
    let library = SourceLibrary()
    let model = StripModel()

    private var config = Config()
    private var keys = KeyBindings(Config())
    private var panel: OverlayPanel!
    private var blur: NSVisualEffectView!
    private var host: OverlayHostingView!
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var eventMonitor: Any?
    private var dwell: DispatchWorkItem?
    private var pressedAt = Date.distantPast
    /// Whether Spotify was the app in front when the strip opened (then it's fine for it to be).
    private var spotifyWasFront = false
    /// Lets the pre-tuned stations go a little after the strip closes (reopening keeps them).
    private var coolDown: DispatchWorkItem?

    // Trackpad gesture state.
    private var scrollX: CGFloat = 0
    private var scrollY: CGFloat = 0
    private var scrollAxis = 0          // 0 undecided, 1 horizontal, 2 vertical
    private var tabSwitchedThisSwipe = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = AppIcon.image(size: 512)
        buildMainMenu()
        buildPanel()
        buildStatusItem()
        applyConfig()
        player.spotifyAccount = library.spotifyAccount
        player.artwork = { [weak self] ch in self?.library.artwork[ch.id] }
        player.onNextStation = { [weak self] in self?.flipStation(1) }
        player.onPreviousStation = { [weak self] in self?.flipStation(-1) }
        watchForFocusThieves()

        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--tune"), i + 1 < args.count, let n = Int(args[i + 1]) {
            player.muted = args.contains("--mute")
            if let radio = library.sources.first(where: { $0.id == "radio" }), !radio.channels.isEmpty {
                let channel = radio.channels[StripModel.wrap(n, radio.channels.count)]
                if args.contains("--warm") { // test what opening the strip does: connect first, pick later
                    player.prewarm(radio.channels)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.player.play(channel) }
                } else {
                    player.play(channel)
                }
            }
            if let j = args.firstIndex(of: "--quit-after"), j + 1 < args.count, let s = Double(args[j + 1]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + s) { NSApp.terminate(nil) }
            }
        } else {
            // Say hello on launch so it's obvious the app is running.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.show(sticky: true) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show(sticky: true)
        return false
    }

    private func applyConfig() {
        config = Config.load()
        keys = KeyBindings(config)
        hotKey = nil // unregister before re-registering
        hotKey = HotKey(keyCode: keys.hotKeyCode, modifiers: keys.hotKeyModifiers)
        hotKey?.onPress = { [weak self] in self?.hotKeyDown() }
        hotKey?.onRelease = { [weak self] in self?.hotKeyUp() }
        library.configure(config)
        model.sourceIndex = min(model.sourceIndex, max(library.sources.count - 1, 0))
        log("hotkey \(keys.hotKeyLabel), \(library.sources.map(\.title).joined(separator: " / "))")
    }

    // MARK: Setup

    private func buildPanel() {
        panel = OverlayPanel()
        let root = NSView()
        blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        host = OverlayHostingView(rootView: makeView(topInset: 0))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        root.addSubview(blur)
        root.addSubview(host)
        panel.contentView = root
    }

    private func makeView(topInset: CGFloat) -> StripView {
        StripView(model: model, library: library, player: player, topInset: topInset,
                  previousKey: keys.previousLabel, nextKey: keys.nextLabel, toggleKey: keys.toggleLabel,
                  shuffleKey: keys.shuffleLabel,
                  onTapTile: { [weak self] v in self?.tapTile(v) },
                  onTapOutside: { [weak self] in self?.hide() })
    }

    /// Blur only the top band, fading out toward its bottom edge.
    private func layoutBlur(in size: NSSize, inset: CGFloat) {
        let height = inset + StripView.bandHeight
        blur.frame = NSRect(x: 0, y: size.height - height, width: size.width, height: height)
        let mask = NSImage(size: NSSize(width: 1, height: height), flipped: false) { rect in
            NSGradient(colors: [.clear, .black, .black], atLocations: [0, 0.55, 1], colorSpace: .sRGB)?
                .draw(in: rect, angle: 90)
            return true
        }
        mask.resizingMode = .stretch
        blur.maskImage = mask
    }

    /// A menu-bar-only app has no menus, and text fields get ⌘X / ⌘C / ⌘V / ⌘A / ⌘Z from the
    /// Edit menu's shortcuts, so without this you can't paste into the Client ID box.
    private func buildMainMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        let main = NSMenu()
        main.addItem(NSMenuItem(title: "Radio Menu", action: nil, keyEquivalent: ""))
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuBarIcon.image()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let title: String
        if let c = player.current {
            let song = [player.songTitle, player.songArtist].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")
            title = song.isEmpty ? c.name : "\(c.name): \(song)"
        } else {
            title = "Radio off"
        }
        let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        menu.addItem(item("Open (hold \(keys.hotKeyLabel), or tap to keep open)", #selector(openFromMenu)))
        let off = item("Turn Off", #selector(turnOffFromMenu))
        off.isEnabled = player.current != nil
        menu.addItem(off)
        menu.addItem(.separator())
        if library.spotifyAccount.isConnected {
            if !library.spotifyAccount.canControlPlayback {
                menu.addItem(item("Reconnect Spotify to Play in the Background…", #selector(connectSpotify)))
            }
            menu.addItem(item("Disconnect Spotify", #selector(disconnectSpotify)))
        } else {
            menu.addItem(item("Connect Spotify…", #selector(connectSpotify)))
        }
        menu.addItem(item("Change Hotkey (\(keys.hotKeyLabel))…", #selector(changeHotkey)))
        menu.addItem(item("Edit Settings…", #selector(editSettings)))
        menu.addItem(item("Reload Settings", #selector(reloadSettings)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Radio Menu", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc private func openFromMenu() { DispatchQueue.main.async { self.show(sticky: true) } }
    @objc private func turnOffFromMenu() { player.turnOff() }
    @objc private func editSettings() { NSWorkspace.shared.open(Config.url) }
    @objc private func reloadSettings() { applyConfig() }

    // MARK: Hotkey recorder

    /// Records a new hotkey: press it while the dialog is up, then Save.
    @objc private func changeHotkey() {
        hide()
        hotKey = nil // so pressing the current shortcut doesn't open the strip
        let alert = NSAlert()
        alert.messageText = "Change Hotkey"
        alert.informativeText = """
        Press the shortcut you'll hold to open Radio Menu, then click Save.

        Use a key with ⌃, ⌥, ⇧ or ⌘ (like ⌃⌥R), or a function key on its own (like F5).
        """
        let shown = NSTextField(labelWithString: keys.hotKeyLabel)
        shown.font = .systemFont(ofSize: 30, weight: .semibold)
        shown.alignment = .center
        shown.frame = NSRect(x: 0, y: 0, width: 260, height: 42)
        alert.accessoryView = shown
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        var recorded: String?
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
            if mods.isEmpty && event.keyCode == UInt16(kVK_Escape) { return event } // Esc cancels
            guard let name = KeyBindings.name(for: Int(event.keyCode)) else { NSSound.beep(); return nil }
            let functionKey = name.hasPrefix("f") && Int(name.dropFirst()) != nil
            guard !mods.isEmpty || functionKey else {
                NSSound.beep() // a plain letter would stop you typing it anywhere else
                shown.stringValue = "Add ⌃ ⌥ ⇧ or ⌘"
                return nil
            }
            var parts: [String] = []
            if mods.contains(.control) { parts.append("ctrl") }
            if mods.contains(.option) { parts.append("option") }
            if mods.contains(.shift) { parts.append("shift") }
            if mods.contains(.command) { parts.append("cmd") }
            let spec = (parts + [name]).joined(separator: "+")
            recorded = spec
            shown.stringValue = KeyBindings.parseHotkey(spec)?.2 ?? spec
            return nil
        }
        NSApp.activate()
        let response = alert.runModal()
        if let monitor { NSEvent.removeMonitor(monitor) }
        if response == .alertFirstButtonReturn, let spec = recorded {
            do {
                try Config.set("hotkey", to: spec)
            } catch {
                showAlert("Couldn't save the hotkey", error.localizedDescription)
            }
        }
        applyConfig()
        if hotKey?.isRegistered == false {
            showAlert("\(keys.hotKeyLabel) is already taken",
                      "macOS or another app uses that shortcut. Choose Change Hotkey… in the menu bar to pick another.")
        }
    }

    // MARK: Spotify sign-in

    @objc private func connectSpotify() {
        hide()
        if config.spotifyClientId.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let id = askForClientID() else { return }
            do {
                try Config.setSpotifyClientID(id)
            } catch {
                showAlert("Couldn't save the Client ID", error.localizedDescription)
                return
            }
            applyConfig()
        }
        Task { @MainActor in
            do {
                try await self.library.spotifyAccount.connect()
                self.library.refreshSpotify()
                self.show(sticky: true, on: "spotify")
            } catch {
                log("spotify: \(error.localizedDescription)")
                self.showAlert("Couldn't connect Spotify", error.localizedDescription)
            }
        }
    }

    @objc private func disconnectSpotify() {
        library.spotifyAccount.disconnect()
        library.refreshSpotify()
    }

    /// Asks for the Client ID of the user's Spotify developer app. Nil if cancelled.
    private func askForClientID() -> String? {
        var typed = ""
        var problem = ""
        while true {
            let alert = NSAlert()
            alert.messageText = "Connect Spotify"
            alert.informativeText = """
            \(problem)Paste the Client ID of your Spotify developer app.

            To make one, click Open Dashboard, choose Create app, tick Web API, and add this Redirect URI:
            \(SpotifyAccount.redirectURI)

            Spotify only runs developer apps while the account that owns them has Premium.
            """
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            field.placeholderString = "Client ID"
            field.stringValue = typed
            alert.accessoryView = field
            alert.addButton(withTitle: "Connect")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Open Dashboard")
            alert.window.initialFirstResponder = field
            NSApp.activate()
            let response = alert.runModal()
            typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            switch response {
            case .alertFirstButtonReturn:
                if typed.range(of: "^[0-9a-zA-Z]{32}$", options: .regularExpression) != nil { return typed }
                problem = "That doesn't look like a Client ID (32 letters and numbers).\n\n"
            case .alertThirdButtonReturn:
                NSWorkspace.shared.open(SpotifyAccount.dashboardURL)
            default:
                return nil
            }
        }
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }

    // MARK: Hotkey

    private func hotKeyDown() {
        if model.isVisible {
            if model.sticky { playSelected(); hide() } // tap again to tune and close
            return                                      // ignore key-repeat while held
        }
        pressedAt = Date()
        show(sticky: false)
    }

    private func hotKeyUp() {
        guard model.isVisible, !model.sticky else { return }
        if Date().timeIntervalSince(pressedAt) < 0.25 {
            model.sticky = true
        } else {
            playSelected()
            hide()
        }
    }

    // MARK: Show / hide

    /// `on` opens a particular tab (by source id) instead of the one playing or last used.
    private func show(sticky: Bool, on sourceID: String? = nil) {
        guard !model.isVisible else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main!
        let inset = max(screen.frame.maxY - screen.visibleFrame.maxY, screen.safeAreaInsets.top)
        panel.setFrame(screen.frame, display: false)
        host.frame = panel.contentView!.bounds
        layoutBlur(in: screen.frame.size, inset: inset)
        host.rootView = makeView(topInset: inset)

        // Open on whatever is playing, otherwise where you left off.
        if let sourceID, let s = library.sources.firstIndex(where: { $0.id == sourceID }) {
            model.jump(source: s, position: model.remembered[sourceID] ?? 0)
        } else if let cur = player.current,
           let s = library.sources.firstIndex(where: { $0.channels.contains(cur) }),
           let p = library.sources[s].channels.firstIndex(of: cur) {
            model.jump(source: s, position: p)
        } else if let src = currentSource {
            model.jump(source: model.sourceIndex, position: model.remembered[src.id] ?? 0)
        }

        model.sticky = sticky
        spotifyWasFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.spotify.client"
        coolDown?.cancel()
        player.prewarm(library.sources.first { $0.id == "radio" }?.channels ?? [])
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }
        model.isVisible = true
        startMonitoring()
    }

    private func hide() {
        guard model.isVisible else { return }
        stopMonitoring()
        dwell?.cancel()
        rememberPosition()
        model.isVisible = false
        let cool = DispatchWorkItem { [weak self] in self?.player.prewarm([]) }
        coolDown = cool
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: cool)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.model.isVisible else { return }
            self.panel.orderOut(nil)
        })
    }

    // MARK: Navigation

    private var currentSource: SourceLibrary.Source? {
        library.sources.indices.contains(model.sourceIndex) ? library.sources[model.sourceIndex] : nil
    }

    private var selectedChannel: Channel? {
        guard let channels = currentSource?.channels, !channels.isEmpty else { return nil }
        return channels[StripModel.wrap(model.position, channels.count)]
    }

    private func step(_ delta: Int) {
        guard let n = currentSource?.channels.count, n > 0 else { return }
        model.position += delta
        scheduleAutoPlay()
    }

    private func switchSource(_ delta: Int) {
        let n = library.sources.count
        guard n > 1 else { return }
        dwell?.cancel()
        rememberPosition()
        let s = StripModel.wrap(model.sourceIndex + delta, n)
        let src = library.sources[s]
        let p = player.current.flatMap { src.channels.firstIndex(of: $0) } ?? model.remembered[src.id] ?? 0
        model.jump(source: s, position: p)
    }

    private func rememberPosition() {
        if let src = currentSource, !src.channels.isEmpty {
            model.remembered[src.id] = StripModel.wrap(model.position, src.channels.count)
        }
    }

    private func tapTile(_ v: Int) {
        model.position = v
        playSelected()
    }

    /// Resting on a tile for a moment starts it, so scrolling through feels like flipping stations.
    private func scheduleAutoPlay() {
        dwell?.cancel()
        guard config.autoPlayDelay > 0 else { return }
        let work = DispatchWorkItem { [weak self] in self?.playSelected() }
        dwell = work
        DispatchQueue.main.asyncAfter(deadline: .now() + config.autoPlayDelay, execute: work)
    }

    private func playSelected() {
        dwell?.cancel()
        if let ch = selectedChannel { player.play(ch) }
    }

    /// Return: turn the selected station on, or off if it's the one playing.
    private func toggleSelected() {
        dwell?.cancel()
        guard let ch = selectedChannel else { return }
        if ch == player.current {
            player.turnOff()
        } else {
            player.play(ch)
            if model.sticky { hide() }
        }
    }

    // MARK: Input while open

    private func startMonitoring() {
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    private func stopMonitoring() {
        if let m = eventMonitor { NSEvent.removeMonitor(m) }
        eventMonitor = nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .keyDown:
            let code = event.keyCode
            if keys.previous.contains(code) {
                step(-1)
            } else if keys.next.contains(code) {
                step(1)
            } else if keys.previousTab.contains(code) {
                switchSource(-1)
            } else if keys.nextTab.contains(code) {
                switchSource(1)
            } else if keys.toggle.contains(code) {
                toggleSelected()
            } else if keys.shuffle.contains(code) {
                player.toggleShuffle()
            } else if keys.close.contains(code) {
                hide()
            }
            return nil
        case .scrollWheel:
            handleScroll(event)
            return nil
        default:
            return event
        }
    }

    // MARK: Focus

    /// Telling Spotify to play can bring its window forward, which takes the keyboard away
    /// from the strip. When that happens, hide Spotify again and hand the keys back.
    private func watchForFocusThieves() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            if app.bundleIdentifier == "com.spotify.client", !self.spotifyWasFront,
               self.model.isVisible || self.player.spotifyBusy {
                log("spotify came forward; hiding it")
                app.hide()
            }
            if self.model.isVisible { self.reclaimKeys() }
        }
    }

    /// Makes the strip take the keyboard again (a few times, as apps settle after switching).
    private func reclaimKeys() {
        for delay in [0.0, 0.15, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.model.isVisible else { return }
                self.panel.orderFrontRegardless()
                self.panel.makeKey()
            }
        }
    }

    /// The ⏭ / ⏮ media keys: the next or previous station in the playing station's tab.
    private func flipStation(_ delta: Int) {
        guard let cur = player.current,
              let s = library.sources.firstIndex(where: { $0.channels.contains(cur) }),
              let i = library.sources[s].channels.firstIndex(of: cur) else { return }
        let channels = library.sources[s].channels
        player.play(channels[StripModel.wrap(i + delta, channels.count)])
        if model.isVisible, s == model.sourceIndex { model.position += delta }
    }

    /// Two-finger swipe left/right moves through tiles (like a carousel); up/down changes tab.
    /// A mouse wheel steps one tile per notch.
    private func handleScroll(_ e: NSEvent) {
        guard e.momentumPhase.isEmpty else { return } // ignore inertia so one swipe stays deliberate
        guard e.hasPreciseScrollingDeltas else {
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            if d != 0 { step(d > 0 ? -1 : 1) }
            return
        }
        if e.phase.contains(.began) || e.phase.contains(.mayBegin) {
            scrollX = 0
            scrollY = 0
            scrollAxis = 0
            tabSwitchedThisSwipe = false
        }
        // Finger direction (right / down = positive), whatever the natural-scrolling setting.
        let fx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
        let fy = e.isDirectionInvertedFromDevice ? e.scrollingDeltaY : -e.scrollingDeltaY
        if scrollAxis == 0 {
            if abs(fx) > abs(fy) + 1 { scrollAxis = 1 } else if abs(fy) > abs(fx) + 1 { scrollAxis = 2 }
        }
        if scrollAxis == 1 {
            let threshold: CGFloat = 38
            scrollX += fx
            while scrollX <= -threshold { step(1); scrollX += threshold }   // swipe left → next
            while scrollX >= threshold { step(-1); scrollX -= threshold }   // swipe right → previous
        } else if scrollAxis == 2, !tabSwitchedThisSwipe {
            scrollY += fy
            if abs(scrollY) > 60 {
                switchSource(scrollY < 0 ? 1 : -1)
                tabSwitchedThisSwipe = true
            }
        }
    }
}
