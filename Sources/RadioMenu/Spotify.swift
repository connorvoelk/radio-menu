import AppKit

/// Runs AppleScript off the main thread, one script at a time, in call order.
enum AppleScript {
    struct Failure: Error {
        let code: Int
        let message: String
    }

    private static let queue = DispatchQueue(label: "radiomenu.applescript")

    static func run(_ source: String) async -> Result<NSAppleEventDescriptor, Failure> {
        await withCheckedContinuation { continuation in
            queue.async {
                var error: NSDictionary?
                guard let script = NSAppleScript(source: source) else {
                    continuation.resume(returning: .failure(Failure(code: 0, message: "bad script")))
                    return
                }
                let result = script.executeAndReturnError(&error)
                if let error {
                    let failure = Failure(code: error[NSAppleScript.errorNumber] as? Int ?? 0,
                                          message: error[NSAppleScript.errorMessage] as? String ?? "AppleScript error")
                    log("applescript \(failure.code): \(failure.message)")
                    continuation.resume(returning: .failure(failure))
                } else {
                    continuation.resume(returning: .success(result))
                }
            }
        }
    }

    /// Keeps IDs from breaking out of an AppleScript string literal.
    static func safe(_ s: String) -> String {
        s.filter { $0.isLetter || $0.isNumber || ":_-".contains($0) }
    }

    /// "title<TAB>artist" of whatever the app is playing, without launching it.
    static func nowPlaying(app: String) async -> (title: String, artist: String)? {
        let script = """
        if application "\(app)" is running then
            tell application "\(app)"
                if player state is playing then return (name of current track) & tab & (artist of current track)
            end tell
        end if
        return ""
        """
        guard case .success(let d) = await run(script), let text = d.stringValue, !text.isEmpty else { return nil }
        let parts = text.components(separatedBy: "\t")
        return (parts[0], parts.count > 1 ? parts[1] : "")
    }
}

/// Spotify: playback through the desktop app's AppleScript, titles and covers from public oEmbed.
enum Spotify {
    private static let bundleID = "com.spotify.client"

    static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    private static var runningApp: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    static func channels(from links: [String]) -> [Channel] {
        links.compactMap { link in
            guard let uri = uri(from: link) else {
                log("skipping Spotify link \(link)")
                return nil
            }
            let kind = uri.components(separatedBy: ":")[1].capitalized
            return Channel(id: uri, name: "Spotify \(kind)", detail: kind, callsign: "♪", caption: "",
                           colors: Channel.palette(for: uri), target: .spotify(uri: uri))
        }
    }

    /// "https://open.spotify.com/playlist/ID?si=…" or "spotify:playlist:ID" → "spotify:playlist:ID"
    static func uri(from link: String) -> String? {
        let s = link.trimmingCharacters(in: .whitespaces)
        let kinds = ["playlist", "album", "artist", "show"]
        if s.hasPrefix("spotify:") {
            let p = s.components(separatedBy: ":")
            return p.count == 3 && kinds.contains(p[1]) ? s : nil
        }
        guard let url = URL(string: s), url.host?.hasSuffix("spotify.com") == true else { return nil }
        let path = url.pathComponents.filter { $0 != "/" && !$0.hasPrefix("intl-") }
        guard path.count >= 2, kinds.contains(path[0]) else { return nil }
        return "spotify:\(path[0]):\(path[1])"
    }

    struct Info {
        let title: String
        let image: NSImage?
    }

    static func lookup(_ uri: String) async -> Info? {
        let p = uri.components(separatedBy: ":")
        guard p.count == 3, var q = URLComponents(string: "https://open.spotify.com/oembed") else { return nil }
        q.queryItems = [URLQueryItem(name: "url", value: "https://open.spotify.com/\(p[1])/\(p[2])")]
        guard let url = q.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = json["title"] as? String else { return nil }
        var image: NSImage?
        if let thumb = (json["thumbnail_url"] as? String).flatMap(URL.init(string:)),
           let (imgData, _) = try? await URLSession.shared.data(from: thumb) {
            image = NSImage(data: imgData)
        }
        return Info(title: title, image: image)
    }

    /// Plays a playlist (or album / artist) in the Spotify app, keeping its window out of the way.
    /// With `shuffle`, Spotify's shuffle is turned on and playback starts on a random song.
    static func play(_ uri: String, shuffle: Bool) async {
        guard isInstalled else { return }
        let (wasRunning, wasFront) = await MainActor.run { (runningApp != nil, runningApp?.isActive == true) }
        if !wasRunning { await launchInBackground() }
        let id = AppleScript.safe(uri)
        // Spotify always starts a playlist from its first song, even with shuffle on, so for a
        // random start: start it paused, skip once (shuffle picks the next song at random), play.
        _ = await AppleScript.run(shuffle ? """
        tell application "Spotify"
            set shuffling to true
            play track "\(id)"
            pause
            delay 0.4
            next track
            play
        end tell
        """ : """
        tell application "Spotify"
            set shuffling to false
            play track "\(id)"
        end tell
        """)
        if !wasFront { await keepInBackground(hideAnyway: !wasRunning) }
    }

    /// Turns Spotify's own shuffle on or off for what's playing now.
    static func setShuffle(_ on: Bool) async {
        guard isInstalled else { return }
        _ = await AppleScript.run(
            "if application \"Spotify\" is running then tell application \"Spotify\" to set shuffling to \(on)")
    }

    /// Starts Spotify hidden and waits until it can take commands.
    private static func launchInBackground() async {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = true
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
    }

    /// Spotify brings its window forward when told to play something; hide it again so
    /// whatever you were doing keeps the screen. Watches for a moment because it can come up late.
    @MainActor
    private static func keepInBackground(hideAnyway: Bool) async {
        for _ in 0..<20 {
            if let app = runningApp, app.isActive {
                app.hide()
                return
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if hideAnyway, let app = runningApp, !app.isHidden { app.hide() }
    }

    static func pause() async {
        guard isInstalled else { return }
        _ = await AppleScript.run("if application \"Spotify\" is running then tell application \"Spotify\" to pause")
    }
}
