import AppKit
import AVFoundation
import Combine
import MediaPlayer

func log(_ message: String) {
    print("[radio] \(message)")
    fflush(stdout)
}

/// Plays whichever tile was picked: a radio stream in-app, a playlist in Spotify, or a
/// YouTube / Twitch stream in a small video window. Only one ever plays: starting one stops
/// the others, and if Spotify starts playing by itself (its own window) the rest turn off.
final class Player: ObservableObject {
    @Published private(set) var current: Channel?
    @Published private(set) var songTitle: String?
    @Published private(set) var songArtist: String?
    @Published private(set) var buffering = false
    /// Spotify stations start on a random song and keep shuffling. Remembered between launches.
    @Published private(set) var shuffle = UserDefaults.standard.object(forKey: "shuffle") as? Bool ?? true
    /// Test mode: run everything silently.
    var muted = false { didSet { stream.muted = muted; web.muted = muted } }
    /// Off: YouTube and Twitch streams play as audio only, with their player hidden.
    var showsStreamVideo: Bool {
        get { web.showsVideo }
        set { web.showsVideo = newValue }
    }
    /// For testing: log how far web streams have played.
    var probeStreams: Bool {
        get { web.probe }
        set { web.probe = newValue }
    }

    /// When connected with playback access, Spotify plays through Spotify Connect (no window).
    var spotifyAccount: SpotifyAccount?
    /// Station logos for the Now Playing widget.
    var artwork: (Channel) -> NSImage? = { _ in nil }
    /// The ⏭ / ⏮ media keys while a radio station is on.
    var onNextStation: (() -> Void)?
    var onPreviousStation: (() -> Void)?

    private let stream = StreamPlayer()
    private let web = WebStreamPlayer()
    private var generation = 0
    private var songTimer: Timer?
    /// The radio station that was on last, so the play key can bring it back.
    private var lastStream: Channel?
    /// Spotify commands run one after another, so a quick flip through playlists can't finish out of order.
    private var spotifyQueue: Task<Void, Never>?
    private var spotifyCommands = 0
    private var spotifySettledAt = Date.distantPast

    init() {
        stream.onPlaying = { [weak self] in self?.started() }
        stream.onFailed = { [weak self] in
            guard let self else { return }
            self.buffering = false
            self.songTitle = "Station unavailable"
            self.publishNowPlaying()
        }
        stream.onTitle = { [weak self] text in self?.streamAnnounced(text) }
        web.onPlaying = { [weak self] in self?.started() }
        web.onFailed = { [weak self] message in
            guard let self else { return }
            log("stream: \(message)")
            self.buffering = false
            self.songTitle = message
            self.songArtist = nil
        }
        web.onClosed = { [weak self] in
            if case .web = self?.current?.target { self?.turnOff() }
        }
        setUpMediaKeys()
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { [weak self] note in
            if note.userInfo?["Player State"] as? String == "Playing" { self?.spotifyStartedPlaying() }
        }
    }

    /// True while Radio Menu is telling Spotify what to do (and for a moment after), so Spotify
    /// coming forward or starting up then is ours, not the user's.
    var spotifyBusy: Bool { spotifyCommands > 0 || Date().timeIntervalSince(spotifySettledAt) < 3 }

    func play(_ channel: Channel) {
        guard channel != current else { return }
        let previous = current
        generation += 1
        let gen = generation
        current = channel
        // Spotify can take a moment to change playlist, and asked straight away it still names the old song.
        let shownBefore = isSpotify(previous) ? songTitle.map { (title: $0, artist: songArtist ?? "") } : nil
        songTitle = nil
        songArtist = nil
        buffering = true
        songTimer?.invalidate()
        log("play → \(channel.name)")
        leave(previous, for: channel)
        // Spotify playing on its own (started from its window, say) stops too: one thing at a time.
        // Muted test runs leave it alone.
        if previous == nil, !isSpotify(channel), !muted { spotify { await Spotify.pause() } }

        switch channel.target {
        case .stream(let url, let feed):
            lastStream = channel
            stream.play(url)
            publishNowPlaying()
            if let feed { poll(gen, every: 15) { await feed.current() } }
        case .spotify(let uri):
            Spotify.History.played(uri)
            clearNowPlaying() // Spotify takes the media keys from here
            spotify { [weak self] in
                guard let self, gen == self.generation else { return } // already flipped past it
                await Spotify.play(uri, shuffle: self.shuffle, account: self.spotifyAccount)
                guard gen == self.generation else {
                    // Moved on while Spotify was starting up: don't leave it playing under the radio.
                    if !self.isSpotify(self.current) { await Spotify.pause() }
                    return
                }
                self.started()
                let switchedAt = Date()
                self.poll(gen, every: 4, recheckAfter: shownBefore == nil ? nil : 1.5) {
                    guard let song = await AppleScript.nowPlaying(app: "Spotify") else { return nil }
                    // The previous playlist's song, reported before Spotify has switched: wait for the new one.
                    if let old = shownBefore, song.title == old.title, song.artist == old.artist,
                       Date().timeIntervalSince(switchedAt) < 6 { return nil }
                    return song
                }
            }
        case .web(let site):
            clearNowPlaying() // the site's player shows itself in Now Playing
            web.play(site, title: channel.name)
            Task { @MainActor in
                let info = await site.info()
                guard gen == self.generation, self.songTitle == nil else { return }
                self.songTitle = info.title ?? "Live on \(site.site)"
                self.songArtist = info.author
                log("now playing: \(info.author ?? "?") - \(info.title ?? "?")")
            }
        }
    }

    /// Stops what was playing before, unless the next pick takes over the same player.
    /// Leaving a Spotify playlist notes where it was, so coming back picks up from there.
    private func leave(_ previous: Channel?, for next: Channel?) {
        guard let previous else { return }
        switch previous.target {
        case .stream:
            if case .stream = next?.target {} else { stream.stop() } // a new stream replaces it anyway
        case .spotify(let uri):
            let account = spotifyAccount
            let staysOnSpotify = isSpotify(next)
            spotify {
                await Spotify.remember(uri, account: account)
                if !staysOnSpotify { await Spotify.pause() }
            }
        case .web:
            if case .web = next?.target {} else { web.stop() }
        }
    }

    func toggleShuffle() {
        shuffle.toggle()
        UserDefaults.standard.set(shuffle, forKey: "shuffle")
        log("shuffle \(shuffle ? "on" : "off")")
        if isSpotify(current) {
            let on = shuffle
            spotify { await Spotify.setShuffle(on) }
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
        leave(previous, for: nil)
        if case .stream = previous.target { publishNowPlaying(paused: previous) } // the play key brings it back
        log("off")
    }

    /// Connects every station silently while the strip is open, so picking one starts at once.
    func prewarm(_ channels: [Channel]) {
        stream.prewarm(channels.compactMap {
            if case .stream(let url, _) = $0.target { return url }
            return nil
        })
    }

    /// For snapshots only.
    func preview(_ channel: Channel, title: String? = nil, artist: String? = nil) {
        current = channel
        songTitle = title
        songArtist = artist
    }

    // MARK: Spotify

    private func isSpotify(_ channel: Channel?) -> Bool {
        if case .spotify = channel?.target { return true }
        return false
    }

    /// Queues a Spotify command behind the ones already running.
    private func spotify(_ work: @escaping @MainActor () async -> Void) {
        let prior = spotifyQueue
        spotifyCommands += 1
        spotifyQueue = Task { @MainActor in
            await prior?.value
            await work()
            self.spotifyCommands -= 1
            self.spotifySettledAt = Date()
        }
    }

    /// Spotify says it's playing. If the radio is on, either Radio Menu's own late command
    /// caused it (pause Spotify again) or the user started Spotify (the radio steps aside).
    private func spotifyStartedPlaying() {
        guard let current, !isSpotify(current), !muted else { return }
        if spotifyBusy {
            log("spotify started under \(current.name); pausing it")
            spotify { await Spotify.pause() }
        } else {
            log("spotify started playing; turning \(current.name) off")
            turnOff()
        }
    }

    // MARK: Song titles from the stream

    /// A station without its own playlist feed may announce each song in the stream itself.
    private func streamAnnounced(_ text: String) {
        guard case .stream(_, let feed) = current?.target, feed == nil,
              let song = LiveStations.song(fromStreamTitle: text),
              song.title != songTitle || song.artist != songArtist else { return }
        songTitle = song.title
        songArtist = song.artist
        log("now playing: \(song.artist) - \(song.title)")
        publishNowPlaying()
    }

    // MARK: Media keys and Now Playing

    /// While a radio station is on, Radio Menu is the Mac's "Now Playing" app, so the
    /// play/pause key (and Control Center) pause the radio instead of starting Spotify.
    private func setUpMediaKeys() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping (Player) -> Bool) {
            command.isEnabled = true
            command.addTarget { [weak self] _ in
                guard let self else { return .commandFailed }
                var handled = false
                if Thread.isMainThread {
                    handled = action(self)
                } else {
                    DispatchQueue.main.sync { handled = action(self) }
                }
                return handled ? .success : .noActionableNowPlayingItem
            }
        }
        on(center.togglePlayPauseCommand) { $0.mediaToggle() }
        on(center.playCommand) { $0.mediaPlay() }
        on(center.pauseCommand) { $0.mediaPause() }
        on(center.stopCommand) { $0.mediaPause() }
        on(center.nextTrackCommand) { p in
            guard case .stream = p.current?.target, let next = p.onNextStation else { return false }
            next()
            return true
        }
        on(center.previousTrackCommand) { p in
            guard case .stream = p.current?.target, let previous = p.onPreviousStation else { return false }
            previous()
            return true
        }
    }

    private func mediaToggle() -> Bool {
        switch current?.target {
        case .stream: return mediaPause()
        case .spotify:
            spotify { await Spotify.playPause() }
            return true
        case .web:
            web.togglePause()
            return true
        case nil: return mediaPlay()
        }
    }

    private func mediaPlay() -> Bool {
        if current != nil { return true }
        guard let station = lastStream else { return false }
        log("play key → \(station.name)")
        play(station)
        return true
    }

    private func mediaPause() -> Bool {
        if case .web = current?.target {
            web.togglePause()
            return true
        }
        guard case .stream = current?.target else { return false }
        log("pause key")
        turnOff()
        return true
    }

    /// Shows the station (and song, when the station says) in Control Center.
    private func publishNowPlaying(paused: Channel? = nil) {
        guard let station = paused ?? current, case .stream = station.target else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: paused == nil ? (songTitle ?? station.name) : station.name,
            MPMediaItemPropertyArtist: paused == nil ? (songArtist.flatMap { $0.isEmpty ? nil : $0 } ?? station.detail)
                                                     : station.detail,
            MPMediaItemPropertyAlbumTitle: station.name,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: paused == nil ? 1.0 : 0.0,
        ]
        if let image = artwork(station) ?? Self.appArtwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = paused == nil ? .playing : .paused
    }

    /// Shown in Now Playing for a station without a logo.
    private static let appArtwork = AppIcon.png(pixels: 600).flatMap(NSImage.init(data:))

    private func clearNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }

    // MARK: Internals

    private func started() {
        guard buffering else { return }
        buffering = false
        log("playing")
        publishNowPlaying()
    }

    private func poll(_ gen: Int, every seconds: TimeInterval, recheckAfter: TimeInterval? = nil,
                      _ fetch: @escaping () async -> (title: String, artist: String)?) {
        songTimer?.invalidate()
        let tick = { [weak self] in
            _ = Task { @MainActor in
                guard let song = await fetch(), let self, gen == self.generation else { return }
                guard song.title != self.songTitle || song.artist != self.songArtist else { return }
                self.songTitle = song.title
                self.songArtist = song.artist
                log("now playing: \(song.artist) - \(song.title)")
                self.publishNowPlaying()
            }
        }
        tick()
        if let recheckAfter { DispatchQueue.main.asyncAfter(deadline: .now() + recheckAfter) { tick() } }
        songTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in tick() }
    }
}

/// Internet radio over AVPlayer, trying each mirror in the station's playlist.
/// While the strip is open, every station is connected silently in the background ("warm"),
/// so picking one starts it right away instead of after a few seconds of buffering.
final class StreamPlayer {
    var onPlaying: (() -> Void)?
    var onFailed: (() -> Void)?
    /// The song the playing stream announces ("Artist - Title"), for stations that send it.
    var onTitle: ((String) -> Void)?
    var muted = false {
        didSet { if active != nil, !waitingForStart, rampTimer?.isValid != true { active?.player.volume = muted ? 0 : 1 } }
    }

    private var active: Tuner?
    private var activeURL: URL?
    private var warm: [URL: Tuner] = [:]
    private var warmGeneration = 0
    private var keepWarm = false
    private let resolver = PlaylistResolver()
    private var candidates: [URL] = []
    private var generation = 0
    private var waitingForStart = false
    private var itemStatus: NSKeyValueObservation?
    private var clock: (player: AVPlayer, token: Any)?
    private var rampTimer: Timer?

    /// Plays a stream URL, or each stream listed in a .pls / .m3u playlist until one works.
    func play(_ url: URL) {
        stop()
        let gen = generation
        waitingForStart = true
        activeURL = url
        if let ready = warm.removeValue(forKey: url) {
            log("tuning \(url.absoluteString) (already connected)")
            attach(ready, gen) { [weak self] in self?.connect(url, gen) }
        } else {
            connect(url, gen)
        }
    }

    func stop() {
        generation += 1
        waitingForStart = false
        rampTimer?.invalidate()
        itemStatus = nil
        stopClock()
        candidates = []
        if let t = active {
            t.onTitle = nil
            // Still browsing? Keep it connected in case you flip back.
            if keepWarm, let url = activeURL, t.player.timeControlStatus == .playing {
                t.player.volume = 0
                warm[url] = t
            } else {
                t.discard()
            }
        }
        active = nil
        activeURL = nil
    }

    /// Keeps these stations connected (silently); an empty list lets them all go.
    func prewarm(_ urls: [URL]) {
        warmGeneration += 1
        let gen = warmGeneration
        keepWarm = !urls.isEmpty
        for (url, t) in warm where !urls.contains(url) {
            t.discard()
            warm[url] = nil
        }
        for url in urls where warm[url] == nil && url != activeURL {
            Task { @MainActor in
                guard let first = await self.resolver.streams(for: url).first,
                      gen == self.warmGeneration, self.warm[url] == nil, self.activeURL != url else { return }
                let t = Tuner(first)
                t.player.volume = 0
                t.player.play()
                self.warm[url] = t
            }
        }
    }

    private func connect(_ url: URL, _ gen: Int) {
        Task { @MainActor in
            let urls = await self.resolver.streams(for: url)
            guard gen == self.generation else { return }
            self.candidates = urls
            self.tryNext(gen)
        }
    }

    private func tryNext(_ gen: Int) {
        guard gen == generation else { return }
        if let failed = active {
            failed.discard()
            active = nil
        }
        guard !candidates.isEmpty else {
            log("no reachable stream")
            waitingForStart = false
            onFailed?()
            return
        }
        let url = candidates.removeFirst()
        log("connecting \(url.absoluteString)")
        attach(Tuner(url), gen) { [weak self] in self?.tryNext(gen) }
    }

    /// Makes `t` the audible player: fades it in as soon as it's playing (now, if it was warm).
    private func attach(_ t: Tuner, _ gen: Int, onFailure: @escaping () -> Void) {
        active = t
        let p = t.player
        p.volume = 0
        t.onTitle = { [weak self] text in self?.onTitle?(text) }
        if let title = t.title { onTitle?(title) } // a warm stream already said what's on
        itemStatus = p.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, gen == self.generation, item.status == .failed else { return }
                log("stream failed: \(item.error?.localizedDescription ?? "unknown")")
                onFailure()
            }
        }
        // It's on air once its clock moves (a warm one already has); "playing" alone can come
        // before any sound does.
        stopClock()
        let token = p.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) {
            [weak self] time in
            guard let self, gen == self.generation, time.seconds > 0.05 else { return }
            self.stopClock()
            self.audible()
        }
        clock = (p, token)
        p.play()
    }

    private func stopClock() {
        if let clock { clock.player.removeTimeObserver(clock.token) }
        clock = nil
    }

    private func audible() {
        guard waitingForStart else { return }
        waitingForStart = false
        rampUp()
        onPlaying?()
    }

    private func rampUp() {
        rampTimer?.invalidate()
        let start = Date()
        rampTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self, let p = self.active?.player else { timer.invalidate(); return }
            let t = min(1, Date().timeIntervalSince(start) / 0.6)
            p.volume = self.muted ? 0 : Float(t * t)
            if t >= 1 { timer.invalidate() }
        }
    }
}

/// One connected stream, listening for the song titles stations put in their streams
/// ("icy/StreamTitle"). (Turning off automaticallyWaitsToMinimizeStalling would seem faster,
/// but these Icecast streams then never start at all; connecting ahead of time is what helps.)
private final class Tuner: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    let player = AVPlayer()
    private(set) var title: String?
    var onTitle: ((String) -> Void)?

    init(_ url: URL) {
        super.init()
        let item = AVPlayerItem(url: url)
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(self, queue: .main)
        item.add(output)
        player.replaceCurrentItem(with: item)
    }

    func metadataOutput(_ output: AVPlayerItemMetadataOutput, didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        for item in groups.flatMap(\.items) where item.identifier?.rawValue == "icy/StreamTitle" {
            Task { @MainActor in
                guard let text = try? await item.load(.stringValue), text != self.title else { return }
                self.title = text
                self.onTitle?(text)
            }
        }
    }

    func discard() {
        onTitle = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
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
