import AppKit

/// The tabs (Radio / Live Radio / Apple Music / Spotify) and the tiles in each.
final class SourceLibrary: ObservableObject {
    struct Source: Identifiable {
        let id: String
        let title: String
        var channels: [Channel]
        /// Shown in place of tiles when there are none.
        var status: String?
        var loaded = false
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
            case "radio", "gta", "gtavi", "gta6":
                guard Spotify.isInstalled else {
                    return Source(id: "radio", title: "RADIO", channels: [],
                                  status: "THE GTA VI STATIONS PLAY IN SPOTIFY. INSTALL THE SPOTIFY APP", loaded: true)
                }
                return Source(id: "radio", title: "RADIO", channels: GTAStations.all, loaded: true)
            case "live", "liveradio", "somafm":
                return Source(id: "live", title: "LIVE RADIO", channels: RadioStations.all, loaded: true)
            case "applemusic", "music":
                return Source(id: "applemusic", title: "APPLE MUSIC", channels: [], status: "LOADING YOUR PLAYLISTS…")
            case "spotify":
                guard Spotify.isInstalled else {
                    return Source(id: "spotify", title: "SPOTIFY", channels: [], status: "SPOTIFY APP NOT INSTALLED", loaded: true)
                }
                return Source(id: "spotify", title: "SPOTIFY", channels: [], loaded: true)
            default:
                log("unknown source \"\(kind)\" in config")
                return nil
            }
        }
        if sources.isEmpty {
            sources = [Source(id: "live", title: "LIVE RADIO", channels: RadioStations.all, loaded: true)]
        }
        // Covers and titles for Spotify links are public lookups, so fetch them up front.
        if let radio = sources.first(where: { $0.id == "radio" }) { loadCovers(radio.channels, rename: false) }
        if sources.contains(where: { $0.id == "spotify" }) && Spotify.isInstalled {
            loadCovers(spotifyLinks, rename: true)
            refreshSpotify()
        }
    }

    /// Called when a tab is shown. Apple Music loads lazily because asking it launches Music.
    func activate(_ index: Int) {
        guard sources.indices.contains(index), !sources[index].loaded else { return }
        if sources[index].id == "applemusic" { loadAppleMusic() }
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

    // MARK: Apple Music

    private func loadAppleMusic() {
        update("applemusic") { $0.loaded = true; $0.status = "LOADING YOUR PLAYLISTS…" }
        Task { @MainActor in
            switch await AppleMusic.playlists() {
            case .success(let list):
                self.update("applemusic") {
                    $0.channels = list
                    $0.status = list.isEmpty ? "NO PLAYLISTS IN MUSIC YET" : nil
                }
                for ch in list {
                    guard case .appleMusic(let pid) = ch.target, let img = await AppleMusic.artwork(for: pid) else { continue }
                    self.artwork[ch.id] = img
                }
            case .failure(let f):
                self.update("applemusic") {
                    $0.loaded = false
                    $0.status = f.isPermissionDenied
                        ? "ALLOW ACCESS: SYSTEM SETTINGS › PRIVACY & SECURITY › AUTOMATION"
                        : "COULDN'T READ MUSIC (\(f.code))"
                }
            }
        }
    }
}
