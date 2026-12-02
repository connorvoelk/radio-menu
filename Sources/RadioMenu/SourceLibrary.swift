import AppKit

/// The tabs (Leonida Radio / Spotify / Radio / Streams) and the tiles in each.
final class SourceLibrary: ObservableObject {
    struct Source: Identifiable {
        let id: String
        let title: String
        var channels: [Channel]
        /// Shown in place of tiles when there are none.
        var status: String?
    }

    @Published var sources: [Source] = []
    @Published var artwork: [String: NSImage] = [:]
    let spotifyAccount = SpotifyAccount()

    // The Spotify tab: what you've played most recently, then the rest of your library (once connected),
    // cut to the number set in Settings, followed by any links from settings.
    private var spotifyMine: [Channel] = []
    private var spotifyLinks: [Channel] = []
    /// When you last played each playlist, album or artist, from Spotify's own history.
    private var spotifyRecent: [String: Date] = [:]
    /// Recently played things that aren't in your library (albums, artists, other people's playlists).
    private var spotifyExtras: [String: Channel] = [:]
    private var spotifyLookups = Set<String>()
    private var spotifyRecentAt = Date.distantPast
    private var spotifyLoading = false
    private var spotifyError: String?
    /// While the strip is open its tiles stay put; a new order waits until it closes.
    var holdSpotifyOrder = false {
        didSet { if !holdSpotifyOrder && spotifyPending { composeSpotify() } }
    }
    private var spotifyPending = false
    /// The settings last applied, so a change only reloads what it touches.
    private var applied: Config?

    func configure(_ config: Config) {
        let old = applied
        applied = config
        spotifyAccount.configure(clientID: config.spotifyClientId)
        let linksChanged = old?.spotify != config.spotify
        if linksChanged { spotifyLinks = Spotify.channels(from: config.spotify) }
        sources = config.sources.compactMap { kind -> Source? in
            switch kind.lowercased().filter({ $0.isLetter || $0.isNumber }) {
            case "leonida", "leonidaradio", "gta", "gtavi", "gta6":
                guard Spotify.isInstalled else {
                    return Source(id: "leonida", title: "LEONIDA RADIO", channels: [],
                                  status: "THE GTA VI STATIONS PLAY IN SPOTIFY. INSTALL THE SPOTIFY APP")
                }
                return Source(id: "leonida", title: "LEONIDA RADIO", channels: GTAStations.all)
            case "radio", "live", "liveradio":
                let stations = LiveStations.channels(from: config.stations)
                return Source(id: "radio", title: "RADIO", channels: stations,
                              status: stations.isEmpty ? "ADD STATIONS IN SETTINGS" : nil)
            case "streams", "stream", "youtube", "twitch":
                let streams = WebStream.channels(from: config.streams)
                return Source(id: "streams", title: "STREAMS", channels: streams,
                              status: streams.isEmpty ? "ADD YOUTUBE OR TWITCH STREAMS IN SETTINGS" : nil)
            case "spotify":
                guard Spotify.isInstalled else {
                    return Source(id: "spotify", title: "SPOTIFY", channels: [], status: "SPOTIFY APP NOT INSTALLED")
                }
                return Source(id: "spotify", title: "SPOTIFY", channels: [])
            default:
                log("unknown source \"\(kind)\" in config")
                return nil
            }
        }
        if sources.isEmpty {
            sources = [Source(id: "radio", title: "RADIO", channels: LiveStations.channels(from: config.stations))]
        }
        if Spotify.isInstalled { composeSpotify(force: true) }

        // Logos for stations that are new or changed.
        let newStations = config.stations.filter { !(old?.stations.contains($0) ?? false) }
        if !newStations.isEmpty {
            Task { @MainActor in
                for (id, logo) in await LiveStations.logos(for: newStations) { self.artwork[id] = logo }
            }
        }
        // Thumbnails for new streams.
        for entry in config.streams where !(old?.streams.contains { $0.url == entry.url } ?? false) {
            guard let stream = WebStream(link: entry.url) else { continue }
            Task { @MainActor in
                if let image = await stream.info().image { self.artwork["web:\(entry.url)"] = image }
            }
        }
        if old == nil {
            // Each new song in Spotify is a chance to catch up on what you've been playing there.
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
            ) { [weak self] _ in self?.refreshRecent() }
        }
        // Covers and titles for Spotify links are public lookups, so fetch them up front.
        if old == nil, let leonida = sources.first(where: { $0.id == "leonida" }) {
            loadCovers(leonida.channels, rename: false)
        }
        if sources.contains(where: { $0.id == "spotify" }) && Spotify.isInstalled {
            if linksChanged { loadCovers(spotifyLinks, rename: true) }
            if old == nil || old?.spotifyClientId != config.spotifyClientId { refreshSpotify() }
        }
    }

    private func update(_ id: String, _ change: (inout Source) -> Void) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        change(&sources[i])
    }

    // MARK: Spotify

    /// Reloads your playlists from the Web API (if connected) and rebuilds the Spotify tab.
    func refreshSpotify() {
        guard sources.contains(where: { $0.id == "spotify" }), Spotify.isInstalled else { return }
        guard spotifyAccount.isConnected else {
            spotifyMine = []
            composeSpotify()
            return
        }
        spotifyLoading = true
        composeSpotify()
        Task { @MainActor in
            do {
                let lists = try await self.spotifyAccount.playlists()
                log("spotify: \(lists.count) playlists in your library")
                for p in lists { if let n = p.total { await SongCounts.shared.remember(n, for: "spotify:playlist:\(p.id)") } }
                self.spotifyMine = lists.map { p in
                    let uri = "spotify:playlist:\(p.id)"
                    let detail = p.total.map { "Playlist · \($0) songs" } ?? p.owner.map { "Playlist · \($0)" } ?? "Playlist"
                    return Channel(id: uri, name: p.name, detail: detail, callsign: Channel.initials(p.name),
                                   caption: "", colors: Channel.palette(for: p.name), target: .spotify(uri: uri))
                }
                self.spotifyError = nil
                self.spotifyLoading = false
                self.composeSpotify()
                self.refreshRecent(force: true)
                for p in lists {
                    let id = "spotify:playlist:\(p.id)"
                    guard self.artwork[id] == nil, let url = p.imageURL,
                          let (data, _) = try? await URLSession.shared.data(from: url),
                          let image = NSImage(data: data) else { continue }
                    self.artwork[id] = image
                }
            } catch {
                log("spotify: \(error.localizedDescription)")
                self.spotifyError = error.localizedDescription
                self.spotifyLoading = false
                self.composeSpotify()
            }
        }
    }

    /// Catches up with what you've played in Spotify (at most every half minute unless forced).
    func refreshRecent(force: Bool = false) {
        guard spotifyAccount.isConnected, sources.contains(where: { $0.id == "spotify" }),
              force || Date().timeIntervalSince(spotifyRecentAt) > 30 else { return }
        spotifyRecentAt = Date()
        Task { @MainActor in
            guard let recent = try? await self.spotifyAccount.recentlyPlayed() else { return }
            for (uri, at) in recent where at > self.spotifyRecent[uri] ?? .distantPast { self.spotifyRecent[uri] = at }
            self.composeSpotify()
        }
    }

    /// Everything played lately, newest first: Radio Menu's own picks and Spotify's history together.
    private func recentURIs() -> [String] {
        var when = Spotify.History.all()
        for (uri, at) in spotifyRecent where at > when[uri] ?? .distantPast { when[uri] = at }
        // The GTA VI playlists have their own tab.
        let elsewhere = sources.contains { $0.id == "leonida" } ? Set(GTAStations.all.map(\.id)) : []
        return when.filter { !elsewhere.contains($0.key) }.sorted { $0.value > $1.value }.map(\.key)
    }

    private func composeSpotify(force: Bool = false) {
        let showing = sources.first { $0.id == "spotify" }?.channels ?? []
        if holdSpotifyOrder && !force && !showing.isEmpty {
            spotifyPending = true
            return
        }
        spotifyPending = false
        let limit = applied?.spotifyLimit ?? 30
        let known = Dictionary((spotifyMine + spotifyLinks).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let recentIDs = recentURIs()
        if spotifyAccount.isConnected && !spotifyMine.isEmpty {
            lookUpExtras(recentIDs.filter { known[$0] == nil }.prefix(limit > 0 ? limit : 50))
        }
        var mine: [Channel] = []
        var used = Set<String>()
        for id in recentIDs {
            guard let ch = spotifyMine.isEmpty ? nil : known[id] ?? spotifyExtras[id], used.insert(id).inserted else { continue }
            mine.append(ch)
        }
        let recentCount = mine.count
        for ch in spotifyMine where used.insert(ch.id).inserted { mine.append(ch) }
        if limit > 0 && mine.count > limit { mine = Array(mine.prefix(limit)) }
        let channels = mine + spotifyLinks.filter { !mine.contains($0) }
        if channels.map(\.id) != showing.map(\.id), !spotifyMine.isEmpty {
            log("spotify tab: \(mine.count) of \(spotifyMine.count + spotifyExtras.count), "
                + "\(min(recentCount, mine.count)) played recently: \(mine.prefix(3).map(\.name).joined(separator: ", "))")
        }
        let status: String?
        if !channels.isEmpty {
            status = nil
        } else if spotifyLoading {
            status = "LOADING YOUR PLAYLISTS…"
        } else if let spotifyError {
            status = spotifyError.uppercased()
        } else if spotifyAccount.isConnected {
            status = "NO PLAYLISTS IN YOUR SPOTIFY LIBRARY YET"
        } else {
            status = "CONNECT SPOTIFY IN SETTINGS TO SEE YOUR PLAYLISTS"
        }
        update("spotify") {
            $0.channels = channels
            $0.status = status
        }
    }

    /// Names and covers for recently played things outside your library, from Spotify's public oEmbed.
    private func lookUpExtras<S: Sequence>(_ uris: S) where S.Element == String {
        for uri in uris where spotifyLookups.insert(uri).inserted {
            Task { @MainActor in
                guard let info = await Spotify.lookup(uri) else { return }
                let kind = uri.components(separatedBy: ":")[1].capitalized
                self.spotifyExtras[uri] = Channel(id: uri, name: info.title, detail: kind,
                                                  callsign: Channel.initials(info.title), caption: "",
                                                  colors: Channel.palette(for: info.title), target: .spotify(uri: uri))
                if let image = info.image, self.artwork[uri] == nil { self.artwork[uri] = image }
                self.composeSpotify()
            }
        }
    }

    /// Cover art (and, for links from settings, the real title) from Spotify's public oEmbed.
    private func loadCovers(_ channels: [Channel], rename: Bool) {
        for ch in channels {
            guard case .spotify(let uri) = ch.target, rename || artwork[ch.id] == nil else { continue }
            Task { @MainActor in
                guard let info = await Spotify.lookup(uri) else { log("spotify lookup failed: \(uri)"); return }
                log("spotify: \(info.title)\(info.image == nil ? "" : " (cover)")")
                if rename, let i = self.spotifyLinks.firstIndex(of: ch) {
                    self.spotifyLinks[i].name = info.title
                    self.spotifyLinks[i].callsign = Channel.initials(info.title)
                    self.spotifyLinks[i].colors = Channel.palette(for: info.title)
                    self.composeSpotify()
                }
                if let image = info.image { self.artwork[ch.id] = image }
            }
        }
    }
}
