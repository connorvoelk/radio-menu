import AppKit
import WebKit

/// A YouTube or Twitch live stream from the Streams tab. They play in the site's own player,
/// in a small floating window: YouTube and Twitch only allow their streams to be shown that
/// way (the player has to stay visible), so these can't play as audio in the background.
enum WebStream: Equatable {
    case youtubeVideo(String)       // a video or live stream ID
    case youtubeChannel(String)     // "/@LofiGirl", "/channel/UC…": whatever it's streaming now
    case twitch(String)             // channel name

    /// One entry in config.json's "streams" list.
    struct Entry: Codable, Equatable, Identifiable {
        var name: String
        var url: String
        var id: String { url }
    }

    static let defaults = [Entry(name: "Lofi Girl", url: "https://www.youtube.com/@LofiGirl/live")]

    /// Reads a YouTube or Twitch link. Nil for anything else.
    init?(link: String) {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text.contains("://") ? text : "https://\(text)"), let host = url.host?.lowercased()
        else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        if host == "youtu.be", let id = path.first {
            self = .youtubeVideo(id)
        } else if host.hasSuffix("youtube.com") {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if path.first == "watch", let v = query.first(where: { $0.name == "v" })?.value {
                self = .youtubeVideo(v)
            } else if ["live", "embed", "shorts"].contains(path.first ?? ""), path.count >= 2 {
                self = .youtubeVideo(path[1])
            } else if let first = path.first, first.hasPrefix("@") {
                self = .youtubeChannel("/\(first)")
            } else if ["channel", "c", "user"].contains(path.first ?? ""), path.count >= 2 {
                self = .youtubeChannel("/\(path[0])/\(path[1])")
            } else {
                return nil
            }
        } else if host.hasSuffix("twitch.tv"), let name = path.first,
                  name.range(of: "^[A-Za-z0-9_]{2,25}$", options: .regularExpression) != nil,
                  !["directory", "videos", "search", "settings"].contains(name.lowercased()) {
            self = .twitch(name.lowercased())
        } else {
            return nil
        }
    }

    var site: String {
        switch self {
        case .youtubeVideo, .youtubeChannel: return "YouTube"
        case .twitch: return "Twitch"
        }
    }

    static func channels(from entries: [Entry]) -> [Channel] {
        entries.compactMap { e -> Channel? in
            guard let stream = WebStream(link: e.url) else {
                log("skipping stream \"\(e.name)\": not a YouTube or Twitch link")
                return nil
            }
            let colors = stream.site == "Twitch" ? [Channel.rgb(145, 70, 255), Channel.rgb(40, 10, 90)]
                                                  : [Channel.rgb(255, 40, 40), Channel.rgb(90, 0, 0)]
            return Channel(id: "web:\(e.url)", name: e.name, detail: "\(stream.site) live stream",
                           callsign: e.name.count <= 6 ? e.name.uppercased() : Channel.initials(e.name),
                           caption: stream.site.uppercased(), colors: colors, target: .web(stream))
        }
    }

    // MARK: Looking things up

    /// The video a YouTube channel is streaming right now (its /live page points at it).
    func liveVideoID() async -> String? {
        switch self {
        case .youtubeVideo(let id): return id
        case .twitch: return nil
        case .youtubeChannel(let path):
            guard let url = URL(string: "https://www.youtube.com\(path)/live") else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                             + "Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
            request.setValue("en", forHTTPHeaderField: "Accept-Language")
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let html = String(data: data, encoding: .utf8),
                  let r = html.range(of: #"<link rel="canonical" href="https://www\.youtube\.com/watch\?v=[A-Za-z0-9_-]+""#,
                                     options: .regularExpression)
            else { return nil }
            return String(html[r].split(separator: "=").last?.dropLast() ?? "")
        }
    }

    /// Title, channel and thumbnail, from YouTube's public oEmbed (or Twitch's preview image).
    struct Info {
        var title: String?
        var author: String?
        var image: NSImage?
    }

    func info() async -> Info {
        switch self {
        case .twitch(let name):
            let thumb = URL(string: "https://static-cdn.jtvnw.net/previews-ttv/live_user_\(name)-440x248.jpg")
            return Info(title: nil, author: name, image: await thumb.asyncMap { await LiveStations.image(at: $0) } ?? nil)
        case .youtubeVideo, .youtubeChannel:
            guard let id = await liveVideoID(),
                  var c = URLComponents(string: "https://www.youtube.com/oembed") else { return Info() }
            c.queryItems = [URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(id)"),
                            URLQueryItem(name: "format", value: "json")]
            guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return Info() }
            let thumb = (json["thumbnail_url"] as? String).flatMap(URL.init(string:))
            var image: NSImage?
            if let thumb { image = await LiveStations.image(at: thumb) }
            return Info(title: json["title"] as? String, author: json["author_name"] as? String, image: image)
        }
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async -> T) async -> T? {
        guard let self else { return nil }
        return await transform(self)
    }
}

/// The small floating window streams play in: the site's own embedded player, always on top,
/// in the corner of the screen. Drag it anywhere, resize it, or close it to stop.
final class WebStreamPlayer: NSObject, WKScriptMessageHandler, NSWindowDelegate {
    var onPlaying: (() -> Void)?
    var onFailed: ((String) -> Void)?
    /// The window was closed (which turns the stream off).
    var onClosed: (() -> Void)?
    /// For testing: start streams silent.
    var muted = false
    /// For testing: log how far each video has played, every few seconds.
    var probe = false
    /// Off = audio only: the player keeps running in a window you can't see, and the page is told
    /// it's on screen so the site keeps playing. YouTube's and Twitch's rules ask apps to keep their
    /// player visible, so this is off unless you turn it on in Settings.
    var showsVideo = true {
        didSet { if oldValue != showsVideo { present() } }
    }

    private var panel: NSPanel?
    private var web: WKWebView?
    private var generation = 0
    private var closingOurselves = false
    /// Where the video window was before it was hidden, to put it back.
    private var shownFrame: NSRect?
    private static let frameName = "Radio Menu stream"

    func play(_ stream: WebStream, title: String) {
        generation += 1
        let gen = generation
        let panel = makePanel()
        panel.title = title
        Task { @MainActor in
            let page: String
            switch stream {
            case .twitch(let name):
                page = Self.twitchPage(name, muted: self.muted)
            case .youtubeVideo, .youtubeChannel:
                guard let id = await stream.liveVideoID() else {
                    guard gen == self.generation else { return }
                    self.onFailed?("Not live right now")
                    return
                }
                page = Self.youtubePage(id, muted: self.muted)
            }
            guard gen == self.generation, let web = self.web else { return }
            let scripts = web.configuration.userContentController
            scripts.removeAllUserScripts()
            if !self.showsVideo {
                scripts.addUserScript(WKUserScript(source: Self.alwaysOnScreen, injectionTime: .atDocumentStart,
                                                   forMainFrameOnly: false))
            }
            if self.probe {
                scripts.addUserScript(WKUserScript(source: Self.probeScript, injectionTime: .atDocumentEnd,
                                                   forMainFrameOnly: false))
            }
            self.present()
            web.loadHTMLString(page, baseURL: Self.origin)
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    func stop() {
        generation += 1
        web?.loadHTMLString("", baseURL: nil)
        closingOurselves = true
        panel?.orderOut(nil)
        closingOurselves = false
    }

    /// Pauses or resumes the video (the play/pause key).
    func togglePause() {
        web?.evaluateJavaScript("""
        if (window.yt && yt.getPlayerState) { yt.getPlayerState() === 1 ? yt.pauseVideo() : yt.playVideo() }
        else if (window.tw) { tw.isPaused() ? tw.play() : tw.pause() }
        """)
    }

    // MARK: Window

    private func makePanel() -> NSPanel {
        if let panel { return panel }
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(self, name: "radio")
        let web = WKWebView(frame: .zero, configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        self.web = web

        let size = NSSize(width: 400, height: 225)
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
        let area = screen.visibleFrame
        let panel = NSPanel(contentRect: NSRect(x: area.maxX - size.width - 20, y: area.minY + 20,
                                                width: size.width, height: size.height),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow, .hudWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentAspectRatio = size
        panel.contentMinSize = NSSize(width: 256, height: 144)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.contentView = web
        panel.setFrameAutosaveName(Self.frameName)
        self.panel = panel
        return panel
    }

    /// Shows the video window, or hides it while leaving it running (audio only).
    private func present() {
        guard let panel, let web else { return }
        // WebKit winds down pages in windows nobody can see. A hidden player has to keep going.
        if web.responds(to: NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")) {
            web.setValue(showsVideo, forKey: "windowOcclusionDetectionEnabled")
        }
        if showsVideo {
            if let shownFrame { panel.setFrame(shownFrame, display: false) }
            shownFrame = nil
            panel.setFrameAutosaveName(Self.frameName)
            panel.ignoresMouseEvents = false
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.alphaValue = 1
        } else {
            if shownFrame == nil { shownFrame = panel.frame }
            panel.setFrameAutosaveName("") // remember where the video window was, not the hidden one
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            // Big enough (in pixels) for full-resolution video. A smaller player makes Twitch step its
            // quality down mid-stream, and a hidden player can stall at that switch.
            let scale = panel.backingScaleFactor
            panel.setContentSize(NSSize(width: 1920 / scale, height: 1080 / scale))
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard !closingOurselves else { return }
        generation += 1
        web?.loadHTMLString("", baseURL: nil)
        onClosed?()
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String else { return }
        if text.hasPrefix("probe ") { log(text); return }
        switch text {
        case "playing":
            onPlaying?()
            if probe {
                web?.evaluateJavaScript("window.tw ? JSON.stringify(tw.getQualities().map(q => q.group + '/' + q.name)) : 'n/a'") { r, _ in
                    log("probe qualities \(r ?? "?")")
                }
            }
        case "offline": onFailed?("Not live right now")
        default:
            // YouTube's player error codes
            switch text {
            case "error 100": onFailed?("Video not found")
            case "error 101", "error 150", "error 152": onFailed?("Only plays on YouTube")
            case "error 2": onFailed?("Not a valid video link")
            default: if text.hasPrefix("error") { onFailed?("Can't play this stream (\(text))") }
            }
        }
    }

    // MARK: Pages

    /// For audio only: the page (and the player inside it) always hears that it's visible and focused.
    private static let alwaysOnScreen = """
    (() => {
      const pretend = (key, value) => {
        try { Object.defineProperty(document, key, { get: () => value, configurable: true }) } catch (e) {}
      };
      pretend('hidden', false); pretend('webkitHidden', false);
      pretend('visibilityState', 'visible'); pretend('webkitVisibilityState', 'visible');
      document.hasFocus = () => true;
      const swallow = e => { if (e.target === document || e.target === window) e.stopImmediatePropagation() };
      for (const type of ['visibilitychange', 'webkitvisibilitychange', 'blur']) window.addEventListener(type, swallow, true);
    })();
    """

    private static let probeScript = """
    setInterval(() => {
      const all = [...document.querySelectorAll('video')];
      if (all.length) webkit.messageHandlers.radio.postMessage('probe ' + location.host + ' ' + all.map(v =>
        't=' + v.currentTime.toFixed(1) + (v.paused ? ' paused' : '') + ' ' + v.videoWidth + 'x' + v.videoHeight).join(' | '));
    }, 4000);
    """

    /// YouTube wants embedded players to say which app they're in.
    private static let origin = URL(string: "https://local.radiomenu/")!

    private static func youtubePage(_ id: String, muted: Bool) -> String {
        """
        <html><body style="margin:0;background:#000;overflow:hidden">
        <div id="p"></div>
        <script src="https://www.youtube.com/iframe_api"></script>
        <script>
        function onYouTubeIframeAPIReady() {
          window.yt = new YT.Player('p', { width: '100%', height: '100%', videoId: '\(id)',
            playerVars: { autoplay: 1, playsinline: 1, mute: \(muted ? 1 : 0), origin: '\(origin.absoluteString.dropLast())' },
            events: {
              onReady: e => e.target.playVideo(),
              onStateChange: e => { if (e.data === 1) webkit.messageHandlers.radio.postMessage('playing') },
              onError: e => webkit.messageHandlers.radio.postMessage('error ' + e.data)
            } });
        }
        </script>
        <style>html,body,#p{width:100%;height:100%}</style>
        </body></html>
        """
    }

    private static func twitchPage(_ name: String, muted: Bool) -> String {
        """
        <html><body style="margin:0;background:#000;overflow:hidden">
        <div id="t" style="width:100%;height:100%"></div>
        <script src="https://player.twitch.tv/js/embed/v1.js"></script>
        <script>
        window.tw = new Twitch.Player('t', { channel: '\(name)', width: '100%', height: '100%',
          parent: ['\(origin.host!)'], autoplay: true, muted: \(muted) });
        tw.addEventListener(Twitch.Player.PLAYING, () => webkit.messageHandlers.radio.postMessage('playing'));
        tw.addEventListener(Twitch.Player.OFFLINE, () => webkit.messageHandlers.radio.postMessage('offline'));
        </script>
        <style>html,body{width:100%;height:100%}</style>
        </body></html>
        """
    }
}
