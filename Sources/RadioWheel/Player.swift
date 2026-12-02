import AVFoundation
import Combine

func log(_ message: String) {
    print("[radio] \(message)")
    fflush(stdout)
}

/// Plays whichever tile was picked: a radio stream in-app, or a playlist in Music/Spotify.
final class Player: ObservableObject {
    @Published private(set) var current: Channel?
    @Published private(set) var songTitle: String?
    @Published private(set) var songArtist: String?
    @Published private(set) var buffering = false
    /// Test mode: run everything silently.
    var muted = false { didSet { stream.muted = muted } }

    private let stream = StreamPlayer()
    private var generation = 0
    private var songTimer: Timer?

    init() {
        stream.onPlaying = { [weak self] in self?.started() }
        stream.onFailed = { [weak self] in
            guard let self else { return }
            self.buffering = false
            self.songTitle = "Station unavailable"
        }
    }

    func prefetch() { stream.prefetch(RadioStations.all) }

    func play(_ channel: Channel) {
        guard channel != current else { return }
        let previous = current
        generation += 1
        let gen = generation
        current = channel
        songTitle = nil
        songArtist = nil
        buffering = true
        songTimer?.invalidate()
        log("play → \(channel.name)")

        if case .stream = previous?.target { stream.stop() }

        switch channel.target {
        case .stream(let playlist, let feed):
            Task { await self.pauseApp(previous, unlessSameAs: channel) }
            stream.play(playlist: playlist)
            poll(gen, every: 20) { await SongFeed.current(feed) }
        case .appleMusic(let id):
            Task { @MainActor in
                await self.pauseApp(previous, unlessSameAs: channel)
                guard gen == self.generation else { return }
                await AppleMusic.play(id)
                guard gen == self.generation else { return } // flipped to another station meanwhile
                self.started()
                self.poll(gen, every: 4) { await AppleScript.nowPlaying(app: "Music") }
            }
        case .spotify(let uri):
            Task { @MainActor in
                await self.pauseApp(previous, unlessSameAs: channel)
                guard gen == self.generation else { return }
                await Spotify.play(uri)
                guard gen == self.generation else { return } // flipped to another station meanwhile
                self.started()
                self.poll(gen, every: 4) { await AppleScript.nowPlaying(app: "Spotify") }
            }
        }
    }

    func turnOff() {
        guard let previous = current else { return }
        generation += 1
        current = nil
        songTitle = nil
        songArtist = nil
        buffering = false
        songTimer?.invalidate()
        if case .stream = previous.target { stream.stop() }
        Task { await self.pauseApp(previous, unlessSameAs: nil) }
        log("off")
    }

    /// For snapshots only.
    func preview(_ channel: Channel, title: String? = nil, artist: String? = nil) {
        current = channel
        songTitle = title
        songArtist = artist
    }

    // MARK: Internals

    /// Pause Music/Spotify when leaving it (not needed when switching playlists within the same app).
    private func pauseApp(_ previous: Channel?, unlessSameAs next: Channel?) async {
        switch (previous?.target, next?.target) {
        case (.appleMusic, .appleMusic?), (.spotify, .spotify?): return
        case (.appleMusic, _): await AppleMusic.pause()
        case (.spotify, _): await Spotify.pause()
        default: return
        }
    }

    private func started() {
        guard buffering else { return }
        buffering = false
        log("playing")
    }

    private func poll(_ gen: Int, every seconds: TimeInterval,
                      _ fetch: @escaping () async -> (title: String, artist: String)?) {
        songTimer?.invalidate()
        let tick = { [weak self] in
            _ = Task { @MainActor in
                guard let song = await fetch(), let self, gen == self.generation else { return }
                guard song.title != self.songTitle || song.artist != self.songArtist else { return }
                self.songTitle = song.title
                self.songArtist = song.artist
                log("now playing: \(song.artist) - \(song.title)")
            }
        }
        tick()
        songTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in tick() }
    }
}

/// Internet radio over AVPlayer, trying each mirror in the station's playlist.
final class StreamPlayer {
    var onPlaying: (() -> Void)?
    var onFailed: (() -> Void)?
    var muted = false

    private let player = AVPlayer()
    private let resolver = PlaylistResolver()
    private var candidates: [URL] = []
    private var generation = 0
    private var waitingForStart = false
    private var itemStatus: NSKeyValueObservation?
    private var timeControl: NSKeyValueObservation?
    private var rampTimer: Timer?

    init() {
        timeControl = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            DispatchQueue.main.async { self?.statusChanged(status) }
        }
    }

    func prefetch(_ channels: [Channel]) {
        Task {
            for c in channels {
                if case .stream(let pls, _) = c.target { _ = await resolver.streams(for: pls) }
            }
        }
    }

    func play(playlist: URL) {
        stop()
        let gen = generation
        waitingForStart = true
        Task { @MainActor in
            let urls = await self.resolver.streams(for: playlist)
            guard gen == self.generation else { return }
            self.candidates = urls
            self.tryNext(gen)
        }
    }

    func stop() {
        generation += 1
        waitingForStart = false
        rampTimer?.invalidate()
        itemStatus = nil
        candidates = []
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func tryNext(_ gen: Int) {
        guard gen == generation else { return }
        guard !candidates.isEmpty else {
            log("no reachable stream")
            waitingForStart = false
            onFailed?()
            return
        }
        let url = candidates.removeFirst()
        log("connecting \(url.absoluteString)")
        let item = AVPlayerItem(url: url)
        itemStatus = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, gen == self.generation, item.status == .failed else { return }
                log("stream failed: \(item.error?.localizedDescription ?? "unknown")")
                self.tryNext(gen)
            }
        }
        player.volume = 0
        player.replaceCurrentItem(with: item)
        player.play()
    }

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        guard status == .playing, waitingForStart else { return }
        waitingForStart = false
        rampUp()
        onPlaying?()
    }

    private func rampUp() {
        rampTimer?.invalidate()
        let start = Date()
        rampTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let p = min(1, Date().timeIntervalSince(start) / 0.9)
            self.player.volume = self.muted ? 0 : Float(p * p)
            if p >= 1 { timer.invalidate() }
        }
    }
}

/// Resolves SomaFM .pls playlists into their stream URLs (several mirrors each).
actor PlaylistResolver {
    private var cache: [URL: [URL]] = [:]

    func streams(for playlist: URL) async -> [URL] {
        if let hit = cache[playlist] { return hit }
        guard let (data, _) = try? await URLSession.shared.data(from: playlist),
              let text = String(data: data, encoding: .utf8) else { return [] }
        let urls = text.split(whereSeparator: \.isNewline).compactMap { line -> URL? in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.lowercased().hasPrefix("file"), let eq = l.firstIndex(of: "=") else { return nil }
            return URL(string: String(l[l.index(after: eq)...]))
        }
        if !urls.isEmpty { cache[playlist] = urls }
        return urls
    }
}

/// SomaFM's public recent-songs feed; the first entry is what's on air.
enum SongFeed {
    private struct Feed: Decodable {
        struct Song: Decodable { let title: String; let artist: String }
        let songs: [Song]
    }

    static func current(_ channel: String) async -> (title: String, artist: String)? {
        guard let url = URL(string: "https://somafm.com/songs/\(channel).json"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let song = try? JSONDecoder().decode(Feed.self, from: data).songs.first else { return nil }
        return (song.title, song.artist)
    }
}
