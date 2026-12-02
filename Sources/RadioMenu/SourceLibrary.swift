import AppKit

/// The tabs (Leonida Radio / Spotify / Radio) and the tiles in each.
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

    func configure(_ config: Config) {
        spotifyAccount.configure(clientID: config.spotifyClientId)
        spotifyLinks = Spotify.channels(from: config.spotify)
        spotifyError = nil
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
        if sources.contains(where: { $0.id == "radio" }) {
            let stations = config.stations
            Task { @MainActor in
                for (id, logo) in await LiveStations.logos(for: stations) { self.artwork[id] = logo }
            }
        }
        // Covers and titles for Spotify links are public lookups, so fetch them up front.
        if let leonida = sources.first(where: { $0.id == "leonida" }) { loadCovers(leonida.channels, rename: false) }
        if sources.contains(where: { $0.id == "spotify" }) && Spotify.isInstalled {
            loadCovers(spotifyLinks, rename: true)
            refreshSpotify()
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
