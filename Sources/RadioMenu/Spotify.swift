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

    /// Plays a playlist (or album / artist) on this Mac's Spotify app without showing it.
    /// When signed in, this goes through Spotify Connect, which never brings Spotify's window
    /// forward. Otherwise it scripts the Spotify app (which does pop up) and hides it again.
    /// With `shuffle`, playback starts on a random song and carries on shuffled.
    static func play(_ uri: String, shuffle: Bool, account: SpotifyAccount?) async {
        guard isInstalled else { return }
        let wasRunning = await MainActor.run { runningApp != nil }
        if !wasRunning { await launchInBackground() }

        if let account, account.canControlPlayback {
            let resume = Resume.position(for: uri)
            let count = shuffle && resume == nil ? await SongCounts.shared.count(for: uri) : nil
            let offset = count.flatMap { $0 > 0 ? Int.random(in: 0..<$0) : nil }
            do {
                if resume != nil { log("spotify: picking up where this playlist left off") }
                try await account.play(uri, shuffle: shuffle, offset: offset, resume: resume, waitForDevice: !wasRunning)
                if !wasRunning { await keepInBackground(hideAnyway: true) }
                return
            } catch {
                log("spotify: couldn't start through Spotify Connect (\(error.localizedDescription)); scripting the app instead")
            }
        }

        let wasFront = await MainActor.run { runningApp?.isActive == true }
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

    /// Notes the song (and how far into it) a playlist is on, so coming back to it picks up there.
    static func remember(_ uri: String, account: SpotifyAccount?) async {
        guard let account, account.canControlPlayback,
              let now = try? await account.playback(), now.context == uri, let position = now.position else { return }
        Resume.save(position, for: uri)
    }

    /// When Radio Menu last started each Spotify station, so the Spotify tab can list recent ones first
    /// (straight away, before Spotify's own history catches up).
    enum History {
        private static let key = "spotifyPlayed"

        static func all() -> [String: Date] {
            UserDefaults.standard.dictionary(forKey: key) as? [String: Date] ?? [:]
        }

        static func played(_ uri: String) {
            var all = all()
            all[uri] = Date()
            if all.count > 300, let oldest = all.min(by: { $0.value < $1.value })?.key { all.removeValue(forKey: oldest) }
            UserDefaults.standard.set(all, forKey: key)
        }
    }

    /// Where each playlist was left, kept between launches.
    enum Resume {
        private static let key = "spotifyResume"

        static func position(for uri: String) -> SpotifyAccount.Position? {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let all = try? JSONDecoder().decode([String: SpotifyAccount.Position].self, from: data) else { return nil }
            return all[uri]
        }

        static func save(_ position: SpotifyAccount.Position, for uri: String) {
            var all = (UserDefaults.standard.data(forKey: key))
                .flatMap { try? JSONDecoder().decode([String: SpotifyAccount.Position].self, from: $0) } ?? [:]
            all[uri] = position
            if all.count > 200 { all.removeValue(forKey: all.keys.first { $0 != uri }!) }
            UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: key)
        }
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

    static func playPause() async {
        guard isInstalled else { return }
        _ = await AppleScript.run("if application \"Spotify\" is running then tell application \"Spotify\" to playpause")
    }
}

/// How many songs a playlist or album has, for starting shuffle on a random one.
/// Your own playlists' counts come from the Web API; others from the public Spotify page.
actor SongCounts {
    static let shared = SongCounts()
    private var counts: [String: Int] = [:]

    func remember(_ count: Int, for uri: String) { counts[uri] = count }

    func count(for uri: String) async -> Int? {
        if let known = counts[uri] { return known }
        let p = uri.components(separatedBy: ":")
        guard p.count == 3, let url = URL(string: "https://open.spotify.com/\(p[1])/\(p[2])") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 4)
        request.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let html = String(data: data, encoding: .utf8),
              let r = html.range(of: #"music:song_count" content="\d+""#, options: .regularExpression),
              let n = Int(html[r].filter(\.isNumber)) else { return nil }
        counts[uri] = n
        return n
    }
}
