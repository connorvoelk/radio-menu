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

/// CGWindowListCreateImage, for the tab-switch test hook. It's looked up at run time because it's
/// deprecated in favor of ScreenCaptureKit, which would ask for screen-recording permission; this
/// only ever captures Radio Menu's own window, which needs none.
private let windowImage: (@convention(c) (CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption)
                          -> Unmanaged<CGImage>?)? = {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil } // RTLD_DEFAULT
    return unsafeBitCast(symbol, to: (@convention(c) (CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption)
                                      -> Unmanaged<CGImage>?).self)
}()

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let player = Player()
    let library = SourceLibrary()
    let model = StripModel()
    let updates = Updates()

    private var config = Config()
    private var keys = KeyBindings(Config())
    private var panel: OverlayPanel!
    private var blur: NSVisualEffectView!
    private var host: OverlayHostingView!
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var modifierHotKey: ModifierHotKey?
    private var settings: SettingsModel?
    private var settingsWindow: NSWindow?
    private var eventMonitor: Any?
    private var dwell: DispatchWorkItem?
    private var pressedAt = Date.distantPast
    /// Set when Return turns the selected station off: closing the strip then leaves it off,
    /// until you move to another tile.
    private var keepOff = false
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
            if args.contains("--audio-only") { player.showsStreamVideo = false }
            player.probeStreams = args.contains("--probe")
            let tab = args.firstIndex(of: "--tab").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "radio"
            if let k = args.firstIndex(of: "--link"), k + 1 < args.count, // test any stream link
               let channel = WebStream.channels(from: [.init(name: "Test", url: args[k + 1])]).first {
                player.play(channel)
            } else if let radio = library.sources.first(where: { $0.id == tab }), !radio.channels.isEmpty {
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
        } else if args.contains("--update-test") {
            updates.installForTest()
        } else if args.contains("--turn-off-test") {
            testTurnOff()
        } else if let i = args.firstIndex(of: "--settings-snapshot"), i + 1 < args.count {
            snapshotSettings(into: URL(fileURLWithPath: args[i + 1]))
        } else if args.contains("--open-settings") { // test hook: just the Settings window, no updates
            openSettings()
        } else if let i = args.firstIndex(of: "--tab-switch-frames"), i + 1 < args.count {
            recordTabSwitch(to: URL(fileURLWithPath: args[i + 1]))
        } else {
            updates.start()
            // Say hello on launch so it's obvious the app is running.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.show(sticky: true) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show(sticky: true)
        return false
    }

    /// Applies settings: as they change in the Settings window, or re-read from config.json.
    private func applyConfig(_ new: Config? = nil) {
        config = new ?? Config.load()
        let newKeys = KeyBindings(config)
        let hotkeyChanged = newKeys.hotKeyLabel != keys.hotKeyLabel || (hotKey == nil && modifierHotKey == nil)
        keys = newKeys
        if hotkeyChanged { registerHotkey(announceProblems: new != nil) }
        library.configure(config)
        player.showsStreamVideo = config.streamVideo
        model.sourceIndex = min(model.sourceIndex, max(library.sources.count - 1, 0))
        if new == nil { settings?.reload(config) }
        log("hotkey \(keys.hotKeyLabel), \(library.sources.map(\.title).joined(separator: " / "))")
    }

    private func registerHotkey(announceProblems: Bool = false) {
        hotKey = nil // unregister before re-registering
        modifierHotKey = nil
        if let code = keys.hotKeyCode {
            hotKey = HotKey(keyCode: code, modifiers: keys.hotKeyModifiers)
            hotKey?.onPress = { [weak self] in self?.hotKeyDown() }
            hotKey?.onRelease = { [weak self] in self?.hotKeyUp() }
            if hotKey?.isRegistered == false {
                log("hotkey \(keys.hotKeyLabel) is taken")
                if announceProblems {
                    showAlert("\(keys.hotKeyLabel) is already taken",
                              "macOS or another app uses that shortcut. Pick another in Settings.")
                }
            }
        } else {
            modifierHotKey = ModifierHotKey(flags: keys.hotKeyFlags)
            modifierHotKey?.onPress = { [weak self] in self?.hotKeyDown() }
            modifierHotKey?.onRelease = { [weak self] in self?.hotKeyUp() }
        }
    }

    /// While Settings records a new hotkey, the current one is switched off so it can be pressed.
    private func pauseHotkey(_ paused: Bool) {
        if paused {
            hotKey = nil
            modifierHotKey = nil
        } else {
            registerHotkey()
        }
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
        if let version = updates.waiting {
            menu.addItem(item("Update to Radio Menu \(version)…", #selector(checkForUpdates)))
        } else if updates.isAvailable {
            menu.addItem(item("Check for Updates…", #selector(checkForUpdates)))
        }
        let settingsItem = item("Settings…", #selector(openSettingsFromMenu))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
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
    @objc private func checkForUpdates() { hide(); updates.checkNow() }

    // MARK: Settings

    /// After the menu has closed: opened while it's still closing, macOS often won't let a menu-bar app come
    /// forward, and the window lands behind whatever app you were in.
    @objc private func openSettingsFromMenu() { DispatchQueue.main.async { self.openSettings() } }

    @objc private func openSettings() {
        hide()
        if let settings {
            settings.reload(config)
        } else {
            let m = SettingsModel(config: config, library: library, player: player, updates: updates)
            m.apply = { [weak self] c in self?.applyConfig(c) }
            m.connectSpotify = { [weak self] in self?.connectSpotify() }
            m.disconnectSpotify = { [weak self] in self?.disconnectSpotify() }
            m.setRecording = { [weak self] on in self?.pauseHotkey(on) }
            m.reloadFromFile = { [weak self] in self?.applyConfig() }
            settings = m
        }
        if settingsWindow == nil, let settings {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: settings)))
            w.title = "Radio Menu Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameAutosaveName("Radio Menu Settings")
            w.collectionBehavior.insert(.moveToActiveSpace) // come to this desktop, not the one it was last on
            settingsWindow = w
        }
        guard let w = settingsWindow else { return }
        if w.isMiniaturized { w.deminiaturize(nil) }
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless() // in front even if macOS turns down the activation
    }

    // MARK: Spotify sign-in

    /// Test hook: opens the strip, changes tab, and records the strip every 1/30 s
    /// (a contact sheet, plus how bright the tile row is in each frame, in the log). Plays nothing.
    private func recordTabSwitch(to sheetURL: URL) {
        show(sticky: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let inset = self.host.rootView.topInset
            let bounds = self.host.bounds
            let scale = self.panel.backingScaleFactor
            // The band with the strip in it, and the tile row inside that (points, from the top).
            let band = CGRect(x: bounds.midX - 520, y: 0, width: 1040, height: inset + 230)
            let row = CGRect(x: bounds.midX - 246, y: inset + 28, width: 492, height: 108)
            var frames: [CGImage] = []
            // To the Radio tab (its tiles are there from the start), or else the next one.
            let sources = self.library.sources
            let target = sources.firstIndex { $0.id == "radio" && !$0.channels.isEmpty }
                .flatMap { $0 == self.model.sourceIndex ? nil : $0 }
                ?? StripModel.wrap(self.model.sourceIndex + 1, sources.count)
            var start = CACurrentMediaTime() + 1
            Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { timer in
                if frames.count == 3 { // a few frames of the old tab first
                    start = CACurrentMediaTime()
                    self.model.switchTab(to: target, position: 0)
                }
                let t = CACurrentMediaTime() - start
                // What the window server shows for the strip's band. (Drawing the view ourselves takes
                // longer than a frame and holds up the animation.) An app may capture its own windows.
                let screen = self.panel.frame, top = NSScreen.screens[0].frame.maxY
                let area = CGRect(x: screen.minX + band.minX, y: top - screen.maxY + band.minY,
                                  width: band.width, height: band.height)
                guard let image = windowImage?(area, .optionIncludingWindow, CGWindowID(self.panel.windowNumber),
                                               [.boundsIgnoreFraming, .bestResolution])?.takeRetainedValue() else { return }
                frames.append(image)
                let px = { (r: CGRect) in CGRect(x: (r.minX - band.minX) * scale, y: (r.minY - band.minY) * scale,
                                                 width: r.width * scale, height: r.height * scale) }
                // Mean brightness of the tile row.
                var sum = 0.0, count = 0.0
                if let cells = image.cropping(to: px(row)), let ctx = CGContext(
                    data: nil, width: cells.width, height: cells.height, bitsPerComponent: 8, bytesPerRow: cells.width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    ctx.draw(cells, in: CGRect(x: 0, y: 0, width: cells.width, height: cells.height))
                    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
                    for k in stride(from: 0, to: cells.width * cells.height * 4, by: 4) {
                        sum += 0.299 * Double(p[k]) + 0.587 * Double(p[k + 1]) + 0.114 * Double(p[k + 2])
                        count += 1
                    }
                }
                log(String(format: "frame %02d  t=%+.3f  row=%.1f", frames.count - 1, t, sum / max(count, 1)))
                guard frames.count >= 28 else { return }
                timer.invalidate()
                // Four frames a row, half size.
                let w = frames[0].width / 2, h = frames[0].height / 2, cols = 4
                let rows = (frames.count + cols - 1) / cols
                if let sheet = CGContext(data: nil, width: w * cols, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    sheet.setFillColor(CGColor(gray: 0.25, alpha: 1))
                    sheet.fill(CGRect(x: 0, y: 0, width: w * cols, height: h * rows))
                    for (i, f) in frames.enumerated() {
                        sheet.draw(f, in: CGRect(x: (i % cols) * w, y: (rows - 1 - i / cols) * h, width: w, height: h))
                    }
                    if let out = sheet.makeImage() {
                        try? NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])?.write(to: sheetURL)
                    }
                }
                NSApp.terminate(nil)
            }
        }
    }

    /// Test hook (muted): turns a radio station off with Return, then closes the strip each way,
    /// and prints whether it stayed off. Moving to another tile first should still tune in.
    private func testTurnOff() {
        player.muted = true
        guard let radio = library.sources.firstIndex(where: { $0.id == "radio" }) else { return }
        let first = library.sources[radio].channels[0]
        var results: [String] = []
        func open(sticky: Bool) {
            player.play(first)
            show(sticky: sticky, on: "radio")
            model.jump(source: radio, position: 0)
            pressedAt = .distantPast
        }
        func report(_ name: String, expectOn: Bool) {
            let on = player.current != nil
            results.append("\(on == expectOn ? "PASS" : "FAIL")  \(name): \(on ? "playing \(player.current!.name)" : "off")")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            open(sticky: false); self.toggleSelected(); self.hotKeyUp()
            report("turn off, then let go of the hotkey", expectOn: false)
            open(sticky: true); self.toggleSelected(); self.hotKeyDown()
            report("turn off, then tap the hotkey again", expectOn: false)
            open(sticky: false); self.toggleSelected(); self.step(1); self.hotKeyUp()
            report("turn off, move to the next tile, then let go", expectOn: true)
            self.player.turnOff()
            results.forEach { print($0) }
            NSApp.terminate(nil)
        }
    }

    /// Test hook: opens Settings and saves a picture of each pane, then quits.
    private func snapshotSettings(into folder: URL) {
        openSettings()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func shoot(_ tab: Int) {
            guard tab < 5 else { NSApp.terminate(nil); return }
            settings?.tab = tab
            DispatchQueue.main.asyncAfter(deadline: .now() + (tab == 3 ? 4 : 1.5)) { // Radio loads logos
                func capture(_ name: String) {
                    guard let view = self.settingsWindow?.contentView?.superview,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: folder.appendingPathComponent("settings-\(name).png"))
                }
                capture("\(tab)")
                // Long panes: also capture further down.
                func scrollView(in v: NSView?) -> NSScrollView? {
                    guard let v else { return nil }
                    if let s = v as? NSScrollView, s.documentView?.frame.height ?? 0 > s.contentSize.height { return s }
                    return v.subviews.lazy.compactMap { scrollView(in: $0) }.first
                }
                if let scroll = scrollView(in: self.settingsWindow?.contentView),
                   let doc = scroll.documentView, doc.frame.height > scroll.contentSize.height + 50 {
                    let pages = min(6, Int(doc.frame.height / scroll.contentSize.height))
                    for page in 1...pages {
                        let y = min(CGFloat(page) * (scroll.contentSize.height - 60), doc.frame.height - scroll.contentSize.height)
                        doc.scroll(NSPoint(x: 0, y: doc.isFlipped ? y : doc.frame.height - scroll.contentSize.height - y))
                        scroll.layoutSubtreeIfNeeded()
                        capture("\(tab)-\(page)")
                    }
                }
                shoot(tab + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { shoot(0) }
    }

    @objc private func connectSpotify() {
        hide()
        guard !config.spotifyClientId.trimmingCharacters(in: .whitespaces).isEmpty else {
            openSettings() // the Client ID goes in Settings › Spotify
            return
        }
        Task { @MainActor in
            do {
                try await self.library.spotifyAccount.connect()
                self.library.refreshSpotify()
                self.settings?.refresh()
                if self.settingsWindow?.isVisible != true { self.show(sticky: true, on: "spotify") }
            } catch {
                log("spotify: \(error.localizedDescription)")
                self.showAlert("Couldn't connect Spotify", error.localizedDescription)
            }
        }
    }

    @objc private func disconnectSpotify() {
        library.spotifyAccount.disconnect()
        library.refreshSpotify()
        settings?.refresh()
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
            if model.sticky { tuneOnClose(); hide() } // tap again to tune and close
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
            tuneOnClose()
            hide()
        }
    }

    // MARK: Show / hide

    /// `on` opens a particular tab (by source id) instead of the one playing or last used.
    private func show(sticky: Bool, on sourceID: String? = nil) {
        guard !model.isVisible else { return }
        keepOff = false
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
        library.holdSpotifyOrder = true
        startMonitoring()
    }

    private func hide() {
        guard model.isVisible else { return }
        stopMonitoring()
        dwell?.cancel()
        rememberPosition()
        model.isVisible = false
        library.holdSpotifyOrder = false // reorder the Spotify tab now, out of sight
        library.refreshRecent()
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
        keepOff = false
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
        model.switchTab(to: s, position: p)
        keepOff = false
        scheduleAutoPlay() // changing tab tunes in too, after the same pause as browsing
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
        keepOff = false
        if let ch = selectedChannel { player.play(ch) }
    }

    /// Closing the strip keeps the selected station, unless you just turned it off.
    private func tuneOnClose() {
        if keepOff { dwell?.cancel() } else { playSelected() }
    }

    /// Return: turn the selected station on, or off if it's the one playing.
    private func toggleSelected() {
        dwell?.cancel()
        guard let ch = selectedChannel else { return }
        if ch == player.current {
            player.turnOff()
            keepOff = true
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
