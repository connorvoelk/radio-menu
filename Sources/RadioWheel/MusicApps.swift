import AppKit

/// Runs AppleScript off the main thread, one script at a time, in call order.
enum AppleScript {
    struct Failure: Error {
        let code: Int
        let message: String
        /// The user hasn't allowed (or has denied) Automation access.
        var isPermissionDenied: Bool { code == -1743 }
    }

    private static let queue = DispatchQueue(label: "radiowheel.applescript")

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

/// Apple Music via the Music app's AppleScript dictionary.
enum AppleMusic {
    static func playlists() async -> Result<[Channel], AppleScript.Failure> {
        let script = """
        tell application "Music"
            set out to {}
            repeat with p in (every user playlist whose special kind is none)
                try
                    set n to count of tracks of p
                    if n > 0 then set end of out to (persistent ID of p) & tab & (name of p) & tab & (n as text)
                end try
            end repeat
        end tell
        set AppleScript's text item delimiters to linefeed
        return out as text
        """
        switch await AppleScript.run(script) {
        case .failure(let f):
            return .failure(f)
        case .success(let d):
            let lines = (d.stringValue ?? "").split(whereSeparator: \.isNewline)
            return .success(lines.compactMap { line in
                let parts = line.components(separatedBy: "\t")
                guard parts.count >= 3 else { return nil }
                let name = parts[1]
                return Channel(id: "music:\(parts[0])", name: name, detail: "Playlist · \(parts[2]) songs",
                               callsign: Channel.initials(name), caption: "", colors: Channel.palette(for: name),
                               target: .appleMusic(playlistID: parts[0]))
            })
        }
    }

    /// Cover art of the playlist's first track, if Music has it.
    static func artwork(for id: String) async -> NSImage? {
        let script = """
        tell application "Music"
            try
                set t to track 1 of (first user playlist whose persistent ID is "\(AppleScript.safe(id))")
                if (count of artworks of t) > 0 then return raw data of artwork 1 of t
            end try
        end tell
        return ""
        """
        guard case .success(let d) = await AppleScript.run(script) else { return nil }
        return NSImage(data: d.data)
    }

    static func play(_ id: String) async {
        _ = await AppleScript.run("""
        tell application "Music" to play (first user playlist whose persistent ID is "\(AppleScript.safe(id))")
        """)
    }

    static func pause() async {
        _ = await AppleScript.run("if application \"Music\" is running then tell application \"Music\" to pause")
    }
}

/// Spotify: playback through the desktop app's AppleScript, titles and covers from public oEmbed.
enum Spotify {
    static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil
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

    static func play(_ uri: String) async {
        guard isInstalled else { return }
        _ = await AppleScript.run("""
        if application "Spotify" is not running then
            tell application "Spotify" to launch
            delay 3
        end if
        tell application "Spotify" to play track "\(AppleScript.safe(uri))"
        """)
    }

    static func pause() async {
        guard isInstalled else { return }
        _ = await AppleScript.run("if application \"Spotify\" is running then tell application \"Spotify\" to pause")
    }
}
