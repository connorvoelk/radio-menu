import AVFoundation
import Combine

func log(_ message: String) {
    print("[radio] \(message)")
    fflush(stdout)
}

/// Plays whichever tile was picked: a radio stream in-app, or a playlist in Spotify.
final class Player: ObservableObject {
    @Published private(set) var current: Channel?
    @Published private(set) var songTitle: String?
    @Published private(set) var songArtist: String?
    @Published private(set) var buffering = false
    /// Spotify stations start on a random song and keep shuffling. Remembered between launches.
    @Published private(set) var shuffle = UserDefaults.standard.object(forKey: "shuffle") as? Bool ?? true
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
        case .stream(let url, let feed):
            Task { await self.pauseApp(previous, unlessSameAs: channel) }
            stream.play(url)
            if let feed { poll(gen, every: 15) { await feed.current() } }
        case .spotify(let uri):
            Task { @MainActor in
                await self.pauseApp(previous, unlessSameAs: channel)
                guard gen == self.generation else { return }
                await Spotify.play(uri, shuffle: self.shuffle)
                guard gen == self.generation else { return } // flipped to another station meanwhile
                self.started()
                self.poll(gen, every: 4) { await AppleScript.nowPlaying(app: "Spotify") }
            }
        }
    }

    func toggleShuffle() {
        shuffle.toggle()
        UserDefaults.standard.set(shuffle, forKey: "shuffle")
        log("shuffle \(shuffle ? "on" : "off")")
        if case .spotify = current?.target {
            let on = shuffle
            Task { await Spotify.setShuffle(on) }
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

    /// Pause Spotify when leaving it for a stream (not needed when switching playlists).
    private func pauseApp(_ previous: Channel?, unlessSameAs next: Channel?) async {
        switch (previous?.target, next?.target) {
        case (.spotify, .spotify?): return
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

    /// Plays a stream URL, or each stream listed in a .pls / .m3u playlist until one works.
    func play(_ url: URL) {
        stop()
        let gen = generation
        waitingForStart = true
        Task { @MainActor in
            let urls = await self.resolver.streams(for: url)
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

/// Turns a station link into stream URLs: a direct stream as is, or the entries of a
/// .pls / .m3u playlist (stations often list several mirrors).
actor PlaylistResolver {
    private var cache: [URL: [URL]] = [:]

    func streams(for url: URL) async -> [URL] {
        let ext = url.pathExtension.lowercased()
        guard ["pls", "m3u"].contains(ext) else { return [url] }
        if let hit = cache[url] { return hit }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let text = String(data: data, encoding: .utf8) else { return [] }
        let urls = text.split(whereSeparator: \.isNewline).compactMap { line -> URL? in
            let l = line.trimmingCharacters(in: .whitespaces)
            if ext == "pls" {
                guard l.lowercased().hasPrefix("file"), let eq = l.firstIndex(of: "=") else { return nil }
                return URL(string: String(l[l.index(after: eq)...]))
            }
            return l.hasPrefix("#") || l.isEmpty ? nil : URL(string: l)
        }
        if !urls.isEmpty { cache[url] = urls }
        return urls
    }
}
