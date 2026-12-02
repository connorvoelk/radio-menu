import AppKit

/// The Radio tab: real radio stations' web streams, listed in settings.
enum LiveStations {
    /// One entry in config.json's "stations" list.
    struct Entry: Decodable {
        let name: String
        let stream: String
        var frequency: String?
        var city: String?
        /// Link to the station's logo, for its tile.
        var logo: String?
        /// Tile color behind the logo ("#000000"). Without one, the logo fills the tile.
        var logoBackground: String?
        /// Part of the logo image to use: [x, y, width, height] as fractions from the top left.
        var logoCrop: [Double]?
    }

    static let defaults = [
        Entry(name: "KEXP", stream: "https://kexp.streamguys1.com/kexp160.aac", frequency: "90.3", city: "Seattle",
              logo: "https://www.kexp.org/static/assets/img/KEXP_ios_safari_152px.png", logoBackground: "#000000"),
        Entry(name: "Dance 89.5", stream: "https://knhc-ice.streamguys1.com/live", frequency: "89.5",
              city: "Seattle (KNHC, formerly C89.5)",
              logo: "https://www.dance895.org/wp-content/uploads/2024/08/cropped-DANCE895_SiteIcon-1-192x192.png"),
        Entry(name: "KALX", stream: "https://stream.kalx.berkeley.edu:8443/kalx-128.mp3", frequency: "90.7",
              city: "Berkeley", logo: "https://www.kalx.berkeley.edu/wp-content/uploads/2023/07/kalx-logo.png",
              logoBackground: "#FFFFFF", logoCrop: [0, 0, 0.5, 1]),
    ]

    /// The defaults, one station per line, for a new config.json.
    static var defaultsJSON: String {
        defaults.map { e in
            var fields = ["\"name\": \"\(e.name)\""]
            if let f = e.frequency { fields.append("\"frequency\": \"\(f)\"") }
            if let c = e.city { fields.append("\"city\": \"\(c)\"") }
            fields.append("\"stream\": \"\(e.stream)\"")
            if let l = e.logo { fields.append("\"logo\": \"\(l)\"") }
            if let b = e.logoBackground { fields.append("\"logoBackground\": \"\(b)\"") }
            if let c = e.logoCrop { fields.append("\"logoCrop\": [\(c.map { String(format: "%g", $0) }.joined(separator: ", "))]") }
            return "    {" + fields.joined(separator: ", ") + "}"
        }.joined(separator: ",\n")
    }

    static func channels(from entries: [Entry]) -> [Channel] {
        entries.compactMap { e -> Channel? in
            guard let url = streamURL(e) else {
                log("skipping station \"\(e.name)\": stream isn't a web link")
                return nil
            }
            let detail = [e.city, e.frequency.map { "\($0) FM" }].compactMap { $0 }.joined(separator: " · ")
            let feed: NowPlayingFeed? = url.host?.contains("kexp") == true ? .kexp : nil
            return Channel(id: "live:\(url.absoluteString)", name: e.name,
                           detail: detail.isEmpty ? "Live radio" : detail,
                           callsign: e.name.count <= 6 ? e.name.uppercased() : Channel.initials(e.name),
                           caption: e.frequency ?? "", colors: Channel.palette(for: e.name),
                           target: .stream(url: url, feed: feed))
        }
    }

    private static func streamURL(_ e: Entry) -> URL? {
        guard let url = URL(string: e.stream.trimmingCharacters(in: .whitespaces)),
              url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }

    /// Station logos made into square tiles, keyed by channel id. A station listed without a
    /// logo gets the built-in one if it's one of the defaults (same stream).
    static func logos(for entries: [Entry]) async -> [String: NSImage] {
        await withTaskGroup(of: (String, NSImage?).self) { group in
            for e in entries {
                guard let stream = streamURL(e) else { continue }
                let known = defaults.first { streamURL($0) == stream }
                guard let link = (e.logo ?? known?.logo).flatMap(URL.init(string:)) else { continue }
                let background = e.logo == nil ? known?.logoBackground : e.logoBackground
                let crop = e.logo == nil ? known?.logoCrop : e.logoCrop
                group.addTask {
                    guard let (data, _) = try? await URLSession.shared.data(from: link),
                          let image = NSImage(data: data) else {
                        log("couldn't load the logo for \(e.name)")
                        return ("", nil)
                    }
                    return ("live:\(stream.absoluteString)", tile(image, background: background, crop: crop))
                }
            }
            var out: [String: NSImage] = [:]
            for await (id, image) in group { if let image { out[id] = image } }
            return out
        }
    }

    /// A 300 × 300 tile: the logo centred on its background color, or filling the tile.
    static func tile(_ logo: NSImage, background: String?, crop: [Double]?) -> NSImage? {
        guard var cg = logo.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        if let c = crop, c.count == 4 {
            let w = Double(cg.width), h = Double(cg.height)
            let r = CGRect(x: c[0] * w, y: c[1] * h, width: c[2] * w, height: c[3] * h).integral
            if let cropped = cg.cropping(to: r) { cg = cropped }
        }
        let side: CGFloat = 300
        let size = CGSize(width: cg.width, height: cg.height)
        let fill = background.flatMap(color(hex:))
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.interpolationQuality = .high
            let scale: CGFloat
            if let fill {
                fill.setFill()
                rect.fill()
                scale = min(side * 0.76 / size.width, side * 0.76 / size.height) // fit, with a margin
            } else {
                scale = max(side / size.width, side / size.height)               // fill
            }
            let w = size.width * scale, h = size.height * scale
            ctx.draw(cg, in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
            return true
        }
    }

    private static func color(hex: String) -> NSColor? {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6, let v = UInt32(digits, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

/// Where to find out what a station is playing.
enum NowPlayingFeed: Equatable {
    case kexp

    /// (title, artist) on air now. Between songs, the show and its host.
    func current() async -> (title: String, artist: String)? {
        switch self {
        case .kexp: return await KEXP.current()
        }
    }
}

/// KEXP's public API: the latest play, or the show that's on during a break.
private enum KEXP {
    private struct Plays: Decodable {
        struct Play: Decodable {
            let play_type: String
            let song: String?
            let artist: String?
            let show_uri: String?
        }
        let results: [Play]
    }

    private struct Show: Decodable {
        let program_name: String?
        let host_names: [String]?
    }

    static func current() async -> (title: String, artist: String)? {
        guard let url = URL(string: "https://api.kexp.org/v2/plays/?limit=1&ordering=-airdate"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let play = try? JSONDecoder().decode(Plays.self, from: data).results.first else { return nil }
        if play.play_type == "trackplay", let song = play.song {
            return (song, play.artist ?? "")
        }
        guard let showURL = play.show_uri.flatMap(URL.init(string:)),
              let (showData, _) = try? await URLSession.shared.data(from: showURL),
              let show = try? JSONDecoder().decode(Show.self, from: showData),
              let program = show.program_name else { return nil }
        let hosts = (show.host_names ?? []).joined(separator: " & ")
        return (program, hosts.isEmpty ? "" : "with \(hosts)")
    }
}
