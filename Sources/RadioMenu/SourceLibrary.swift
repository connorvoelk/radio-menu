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

    // The Spotify tab is your library (once connected) followed by any links from settings.
    private var spotifyMine: [Channel] = []
    private var spotifyLinks: [Channel] = []
    private var spotifyLoading = false
    private var spotifyError: String?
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
        if Spotify.isInstalled { composeSpotify() }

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

    private func composeSpotify() {
        let mine = spotifyMine
        let channels = mine + spotifyLinks.filter { !mine.contains($0) }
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
            status = "CHOOSE CONNECT SPOTIFY… IN THE MENU BAR TO SEE YOUR PLAYLISTS"
        }
        update("spotify") {
            $0.channels = channels
            $0.status = status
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
