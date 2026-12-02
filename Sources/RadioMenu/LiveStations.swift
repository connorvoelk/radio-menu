import AppKit

/// The Radio tab: real radio stations' web streams, listed in settings.
enum LiveStations {
    /// One station in config.json's "stations" list.
    struct Entry: Codable, Equatable, Identifiable {
        var name: String
        var stream: String
        var frequency: String?
        var city: String?
        /// Link to the station's logo, for its tile.
        var logo: String?
        /// Tile color behind the logo ("#000000"). Without one, the logo fills the tile.
        var logoBackground: String?
        /// Part of the logo image to use: [x, y, width, height] as fractions from the top left.
        var logoCrop: [Double]?
        /// Where to find the song that's on: KEXP's site, or the station's Spinitron page
        /// (spinitron.com/CALLSIGN). Otherwise the song comes from the stream itself, if it sends it.
        var nowPlaying: String?

        var id: String { stream }
    }

    static let defaults = [
        Entry(name: "KEXP", stream: "https://kexp.streamguys1.com/kexp160.aac", frequency: "90.3", city: "Seattle",
              logo: "https://www.kexp.org/static/assets/img/KEXP_ios_safari_152px.png", logoBackground: "#000000",
              nowPlaying: "https://www.kexp.org"),
        Entry(name: "Dance 89.5", stream: "https://knhc-ice.streamguys1.com/live", frequency: "89.5",
              city: "Seattle (KNHC, formerly C89.5)",
              logo: "https://www.dance895.org/wp-content/uploads/2024/08/cropped-DANCE895_SiteIcon-1-192x192.png"),
        Entry(name: "KALX", stream: "https://stream.kalx.berkeley.edu:8443/kalx-128.mp3", frequency: "90.7",
              city: "Berkeley", logo: "https://www.kalx.berkeley.edu/wp-content/uploads/2023/07/kalx-logo.png",
              logoBackground: "#FFFFFF", logoCrop: [0, 0, 0.5, 1], nowPlaying: "https://spinitron.com/KALX/"),
    ]

    /// Independent, college and community stations to add from Settings. Every stream was
    /// checked to play; "nowPlaying" is set where the station publishes its playlist on Spinitron.
    /// Logos come from each station's site, or its Spinitron page where that one is clearer.
    struct Suggestion: Identifiable {
        let group: String
        let entry: Entry
        var id: String { entry.stream }
    }

    static let suggestions: [Suggestion] = {
        func s(_ group: String, _ name: String, _ freq: String?, _ city: String, _ stream: String,
               logo: String? = nil, bg: String? = nil, crop: [Double]? = nil, spinitron: String? = nil) -> Suggestion {
            Suggestion(group: group, entry: Entry(name: name, stream: stream, frequency: freq, city: city, logo: logo,
                                                  logoBackground: bg, logoCrop: crop,
                                                  nowPlaying: spinitron.map { "https://spinitron.com/\($0)/" }))
        }
        let college = "College radio", community = "Public and community", online = "Independent online"
        return [
            s(college, "KXLU", "88.9", "Los Angeles (Loyola Marymount)", "https://kxlu.streamguys1.com/kxlu-hi",
              logo: "https://spinitron.com/images/Station/09/956-img_logo.225x225.png", spinitron: "KXLU"),
            s(college, "KDVS", "90.3", "Davis (UC Davis)", "https://listen.kdvs.org/stream",
              logo: "https://spinitron.com/images/Station/24/2423-img_logo.225x225.png", spinitron: "KDVS"),
            s(college, "WPRB", "103.3", "Princeton", "https://wprb.streamguys1.com/listen.mp3",
              logo: "https://spinitron.com/images/Station/18/1895-img_logo.225x225.png", bg: "#000000", spinitron: "WPRB"),
            s(college, "WHRB", "95.3", "Cambridge (Harvard)", "https://stream.whrb.org/whrb-mp3",
              logo: "https://spinitron.com/images/Station/13/1386-img_logo.225x225.png", bg: "#FFFFFF", spinitron: "WHRB"),
            s(college, "WNYU", "89.1", "New York (NYU)", "https://www.wnyu-ice-cast-relay.com/wnyu.mp3",
              logo: "https://wnyu.org/wnyuLogo.png", spinitron: "WNYU"),
            s(college, "WRCT", "88.3", "Pittsburgh (Carnegie Mellon)", "https://stream.wrct.org/wrct-hi.mp3",
              logo: "https://wrct.org/wp-content/themes/tabloid-chic/images/logo.png", bg: "#FFFFFF", spinitron: "WRCT"),
            s(college, "WMBR", "88.1", "Cambridge (MIT)", "https://wmbr.org:8002/hi",
              logo: "https://wmbr.org/images/wmbr_webicon128.png"),
            s(college, "KFJC", "89.7", "Los Altos Hills (Foothill College)", "https://netcast.kfjc.org/kfjc-128k-mp3",
              logo: "https://kfjc.org/static/images/logos/classic.color.gifs/classic.color.765x600.gif", bg: "#FFFFFF"),
            s(college, "WXYC", "89.3", "Chapel Hill (UNC)", "https://audio-mp3.ibiblio.org/wxyc.mp3",
              logo: "https://wxyc.org/apple-touch-icon.png"),
            s(college, "KZSU", "90.1", "Stanford", "https://kzsu-streams.stanford.edu/kzsu-1-128.mp3",
              logo: "https://kzsu.stanford.edu/webresources/kzsu_logo.png", bg: "#FFFFFF"),
            s(college, "WREK", "91.1", "Atlanta (Georgia Tech)", "https://streaming.wrek.org/main/128kb.mp3",
              logo: "https://www.wrek.org/wrekfontvector.svg", bg: "#FFFFFF"),
            s(community, "WFMU", "91.1", "Jersey City", "https://stream0.wfmu.org/freeform-128k",
              logo: "https://wfmu.org/images/wfmu_logo_94.gif", bg: "#FFFFFF"),
            s(community, "KBCS", "91.3", "Bellevue (Bellevue College)", "https://stream.pacificaservice.org:9000/kbcs",
              logo: "https://www.kbcs.fm/wp-content/uploads/2015/09/KBCS_logo_800x800_border.jpg", spinitron: "KBCS"),
            s(community, "KUTX", "98.9", "Austin", "https://streams.kut.org/4428_192.mp3",
              logo: "https://kutx-dot-org.s3.amazonaws.com/kutx2021/wp-content/uploads/2021/07/kutx989-logo.svg",
              bg: "#000000"),
            s(community, "KCRW Eclectic24", nil, "Santa Monica", "https://streams.kcrw.com/e24_mp3",
              logo: "https://images.ctfassets.net/2658fe8gbo8o/61jtbGA1TtGht0IkLelkim/"
                  + "3e9ce387a3d39d4414d221f9728b8049/Eclectic24_1080x1080.png?w=600&fm=png"),
            s(community, "WXPN", "88.5", "Philadelphia", "https://wxpnhi.xpn.org/xpnhi",
              logo: "https://xpn.org/wp-content/themes/astra-child/assets/images/wxpnSq150.jpg"),
            s(community, "The Current", "89.3", "Minneapolis", "https://current.stream.publicradio.org/current.aac",
              logo: "https://www.thecurrent.org/images/the-current-default-social-image.png",
              crop: [0.07, 0.07, 0.86, 0.86]),
            s(community, "KRCL", "90.9", "Salt Lake City", "https://stream.xmission.com/krcl-low",
              logo: "https://spinitron.com/images/Station/18/1854-img_logo.225x225.jpg", spinitron: "KRCL"),
            s(online, "NTS 1", nil, "London", "https://stream-relay-geo.ntslive.net/stream",
              logo: "https://www.nts.live/apple-touch-icon.png"),
            s(online, "NTS 2", nil, "London", "https://stream-relay-geo.ntslive.net/stream2",
              logo: "https://www.nts.live/apple-touch-icon.png"),
            s(online, "dublab", nil, "Los Angeles", "https://dublab.out.airtime.pro/dublab_a",
              logo: "https://www.dublab.com/assets/icons/apple-touch-icon-180x180.png"),
            s(online, "Radio Paradise", nil, "California", "https://stream.radioparadise.com/aac-320",
              logo: "https://radioparadise.com/apple-touch-icon.png"),
        ]
    }()

    static func channels(from entries: [Entry]) -> [Channel] {
        entries.compactMap { e -> Channel? in
            guard let url = streamURL(e) else {
                log("skipping station \"\(e.name)\": stream isn't a web link")
                return nil
            }
            return Channel(id: id(for: url), name: e.name, detail: detail(e),
                           callsign: e.name.count <= 6 ? e.name.uppercased() : Channel.initials(e.name),
                           caption: e.frequency ?? "", colors: Channel.palette(for: e.name),
                           target: .stream(url: url, feed: feed(for: e, stream: url)))
        }
    }

    static func detail(_ e: Entry) -> String {
        let d = [e.city, e.frequency.map { "\($0) FM" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return d.isEmpty ? "Live radio" : d
    }

    static func id(for stream: URL) -> String { "live:\(stream.absoluteString)" }

    static func streamURL(_ e: Entry) -> URL? {
        guard let url = URL(string: e.stream.trimmingCharacters(in: .whitespaces)),
              url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }

    /// The station's playlist feed, if it has one. Stations from the defaults keep theirs.
    private static func feed(for e: Entry, stream: URL) -> NowPlayingFeed? {
        let known = defaults.first { streamURL($0) == stream }
        let page = (e.nowPlaying ?? known?.nowPlaying).flatMap { URL(string: $0) }
        if let host = page?.host ?? stream.host, host.contains("kexp") { return .kexp }
        if let page, page.host?.contains("spinitron") == true || page.host?.hasPrefix("programming.") == true {
            return .spinitron(page)
        }
        return nil
    }

    /// Station logos made into square tiles, keyed by channel id. A station listed without a
    /// logo gets the built-in one if it's one of the defaults or suggestions (same stream).
    static func logos(for entries: [Entry]) async -> [String: NSImage] {
        await withTaskGroup(of: (String, NSImage?).self) { group in
            for e in entries {
                guard let stream = streamURL(e) else { continue }
                let known = defaults.first { streamURL($0) == stream }
                    ?? suggestions.map(\.entry).first { streamURL($0) == stream }
                let source = e.logo == nil ? known : e
                guard let link = source?.logo.flatMap(URL.init(string:)) else { continue }
                let background = source?.logoBackground, crop = source?.logoCrop
                group.addTask {
                    guard let image = await image(at: link) else {
                        log("couldn't load the logo for \(e.name)")
                        return ("", nil)
                    }
                    return (id(for: stream), tile(image, background: background, crop: crop))
                }
            }
            var out: [String: NSImage] = [:]
            for await (id, image) in group { if let image { out[id] = image } }
            return out
        }
    }

    static func image(at url: URL) async -> NSImage? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Mozilla/5.0 (Macintosh) RadioMenu", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return NSImage(data: data)
    }

    /// A 300 × 300 tile: the logo centred on its background color, or filling the tile.
    /// Drawn into a real bitmap so it also works as Now Playing artwork.
    static func tile(_ logo: NSImage, background: String?, crop: [Double]?) -> NSImage? {
        var source = NSRect(origin: .zero, size: logo.size) // in the logo's own points, from the bottom left
        if let c = crop, c.count == 4 {
            let w = logo.size.width, h = logo.size.height
            source = NSRect(x: c[0] * w, y: (1 - c[1] - c[3]) * h, width: c[2] * w, height: c[3] * h)
        }
        guard source.width > 0, source.height > 0 else { return nil }
        let side = 300
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let size = source.size, s = CGFloat(side)
        let scale: CGFloat
        if let fill = background.flatMap(color(hex:)) {
            ctx.setFillColor(fill.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            scale = min(s * 0.76 / size.width, s * 0.76 / size.height) // fit, with a margin
        } else {
            ctx.setFillColor(NSColor.black.cgColor)                      // under any transparency
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            scale = max(s / size.width, s / size.height)                 // fill
        }
        let w = size.width * scale, h = size.height * scale
        // Drawing the image itself (not a bitmap of it) keeps SVG logos sharp at any size.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.current?.imageInterpolation = .high
        logo.draw(in: NSRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h), from: source,
                  operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let out = ctx.makeImage() else { return nil }
        return NSImage(cgImage: out, size: NSSize(width: side, height: side))
    }

    private static func color(hex: String) -> NSColor? {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6, let v = UInt32(digits, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// Splits the song a stream announces ("Artist - Title", or WFMU's `"Title" by Artist on Show`).
    static func song(fromStreamTitle raw: String) -> (title: String, artist: String)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasSuffix("-") else { return nil }
        if text.hasPrefix("\""), let by = text.range(of: "\" by ") {
            let title = String(text[text.index(after: text.startIndex)..<by.lowerBound])
            let rest = String(text[by.upperBound...])
            let artist = rest.components(separatedBy: " on ").first ?? rest
            return (title, artist)
        }
        if let dash = text.range(of: " - ") {
            let artist = text[..<dash.lowerBound].trimmingCharacters(in: .whitespaces)
            let title = text[dash.upperBound...].trimmingCharacters(in: .whitespaces)
            if !artist.isEmpty, !title.isEmpty { return (title, artist) }
        }
        return (text, "")
    }
}

/// Where to find out what a station is playing.
enum NowPlayingFeed: Equatable {
    case kexp
    case spinitron(URL)

    /// (title, artist) on air now. Between songs, the show and its host.
    func current() async -> (title: String, artist: String)? {
        switch self {
        case .kexp: return await KEXP.current()
        case .spinitron(let page): return await Spinitron.current(page)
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

/// Spinitron, where many college and community stations' DJs log each song as they play it.
/// The station's public page marks the newest song in the show that's on air.
private enum Spinitron {
    private struct Spin: Decodable {
        let a: String?   // artist
        let s: String?   // song
    }

    static func current(_ page: URL) async -> (title: String, artist: String)? {
        var request = URLRequest(url: page, timeoutInterval: 10)
        request.setValue("Mozilla/5.0 (Macintosh) RadioMenu", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let html = String(data: data, encoding: .utf8) else { return nil }
        let onAir = html.range(of: "onair").map { String(html[$0.lowerBound...]) } ?? html
        if let r = onAir.range(of: #"data-spin="[^"]+""#, options: .regularExpression) {
            let raw = String(onAir[r].dropFirst("data-spin=\"".count).dropLast())
            if let json = unescape(raw).data(using: .utf8),
               let spin = try? JSONDecoder().decode(Spin.self, from: json), let song = spin.s, !song.isEmpty {
                return (song, spin.a ?? "")
            }
        }
        // No songs logged yet this show: name the show and DJ.
        guard let show = text(in: onAir, after: "show-title") else { return nil }
        return (show, text(in: onAir, after: "dj-name") ?? "")
    }

    /// The text inside the element with this class, tags stripped.
    private static func text(in html: String, after cls: String) -> String? {
        guard let start = html.range(of: "class=\"\(cls)") else { return nil }
        let rest = html[start.upperBound...]
        guard let open = rest.firstIndex(of: ">") else { return nil }
        let inner = rest[rest.index(after: open)...]
        let close = inner.range(of: "</p>") ?? inner.range(of: "</h3>")
        let body = String(inner[..<(close?.lowerBound ?? inner.endIndex)])
        let plain = unescape(body.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return plain.isEmpty ? nil : plain
    }

    private static func unescape(_ s: String) -> String {
        var out = s
        for (entity, char) in [("&quot;", "\""), ("&#039;", "'"), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"),
                               ("&nbsp;", " "), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: entity, with: char)
        }
        return out
    }
}

/// Radio Browser (radio-browser.info): a free, open directory of radio stations' streams,
/// for finding a station to add in Settings.
enum RadioDirectory {
    struct Result: Identifiable {
        let id: String
        let entry: LiveStations.Entry
        let detail: String
    }

    private static var server: String?

    static func search(_ name: String) async -> [Result] {
        let q = name.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let host = await pickServer() else { return [] }
        var c = URLComponents(string: "https://\(host)/json/stations/search")!
        c.queryItems = [URLQueryItem(name: "name", value: q), URLQueryItem(name: "limit", value: "40"),
                        URLQueryItem(name: "hidebroken", value: "true"), URLQueryItem(name: "order", value: "clickcount"),
                        URLQueryItem(name: "reverse", value: "true")]
        guard let url = c.url,
              let (data, _) = try? await URLSession.shared.data(for: request(url)),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return rows.compactMap { r -> Result? in
            guard let name = (r["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  let stream = r["url_resolved"] as? String, stream.hasPrefix("http"), seen.insert(stream).inserted
            else { return nil }
            let place = [r["state"] as? String, r["country"] as? String].compactMap { $0 }.filter { !$0.isEmpty }
            let tags = (r["tags"] as? String ?? "").split(separator: ",").prefix(3).joined(separator: ", ")
            let codec = [r["codec"] as? String, (r["bitrate"] as? Int).flatMap { $0 > 0 ? "\($0)k" : nil }]
                .compactMap { $0 }.joined(separator: " ")
            let favicon = (r["favicon"] as? String).flatMap { $0.hasPrefix("https") ? $0 : nil }
            let entry = LiveStations.Entry(name: name, stream: stream, frequency: nil, city: place.first, logo: favicon)
            let detail = [place.joined(separator: ", "), tags, codec].filter { !$0.isEmpty }.joined(separator: " · ")
            return Result(id: stream, entry: entry, detail: detail)
        }
    }

    private static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 10)
        r.setValue("RadioMenu/0.2", forHTTPHeaderField: "User-Agent")
        return r
    }

    /// The directory runs on several mirrors; ask which are up and use one.
    private static func pickServer() async -> String? {
        if let server { return server }
        if let url = URL(string: "https://all.api.radio-browser.info/json/servers"),
           let (data, _) = try? await URLSession.shared.data(for: request(url)),
           let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
           let name = list.compactMap({ $0["name"] as? String }).randomElement() {
            server = name
            return name
        }
        return "de1.api.radio-browser.info"
    }
}
