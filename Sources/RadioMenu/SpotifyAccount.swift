import AppKit
import CryptoKit
import Network
import SystemConfiguration

/// Signs in to the Spotify Web API, to list your playlists and to start playback on this
/// Mac's Spotify app through Spotify Connect (which never brings Spotify's window forward).
///
/// Authorization Code with PKCE, so there's no client secret to keep: the browser
/// sends the code back to a one-shot server on 127.0.0.1.
///
/// State is only touched on the main thread (sync callers are on main; async work is @MainActor).
final class SpotifyAccount {
    static let port: UInt16 = 43821
    static let redirectURI = "http://127.0.0.1:43821/callback"
    static let dashboardURL = URL(string: "https://developer.spotify.com/dashboard")!
    private static let scopes = "playlist-read-private playlist-read-collaborative "
        + "user-modify-playback-state user-read-playback-state user-read-recently-played"
    private static let tokenFile = Config.url.deletingLastPathComponent()
        .appendingPathComponent("spotify-token.json")

    enum Failure: LocalizedError {
        case noClientID, notConnected, cancelled, timedOut, badState, noDevice
        case denied(String), server(String), listener(String)

        var errorDescription: String? {
            switch self {
            case .noClientID: return "Add your Spotify Client ID first."
            case .notConnected: return "Spotify isn't connected."
            case .cancelled: return "Sign-in was cancelled."
            case .timedOut: return "Sign-in timed out. Try Connect Spotify… again."
            case .badState: return "The sign-in response didn't match. Try again."
            case .noDevice: return "Spotify on this Mac isn't showing up as a device yet."
            case .denied(let why): return "Spotify didn't allow access (\(why))."
            case .server(let why): return why
            case .listener(let why):
                return "Couldn't listen on 127.0.0.1:\(SpotifyAccount.port) for the sign-in callback (\(why))."
            }
        }
    }

    struct Playlist {
        let id: String
        let name: String
        let imageURL: URL?
        let total: Int?
        let owner: String?
    }

    private struct Saved: Codable {
        let clientID: String
        let refreshToken: String
        var scope: String?
    }

    private(set) var clientID = ""
    private var refreshToken: String?
    private var accessToken: String?
    private var expiresAt = Date.distantPast
    private var refreshing: Task<Void, Error>?
    private var login: CallbackServer?
    private var grantedScope = ""
    private var deviceID: String?

    var isConnected: Bool { !clientID.isEmpty && refreshToken != nil }
    /// Connected with permission to control playback (sign-ins from before this was added lack it).
    var canControlPlayback: Bool { isConnected && grantedScope.contains("user-modify-playback-state") }
    /// Connected with permission to see what you've played lately (added later, so older sign-ins lack it).
    var canReadHistory: Bool { isConnected && grantedScope.contains("user-read-recently-played") }

    func configure(clientID: String) {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id != self.clientID else { return }
        self.clientID = id
        accessToken = nil
        let saved = (try? Data(contentsOf: Self.tokenFile)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        refreshToken = saved?.clientID == id && !id.isEmpty ? saved?.refreshToken : nil
        grantedScope = refreshToken == nil ? "" : saved?.scope ?? ""
    }

    func disconnect() {
        login?.cancel()
        refreshToken = nil
        accessToken = nil
        grantedScope = ""
        deviceID = nil
        try? FileManager.default.removeItem(at: Self.tokenFile)
        log("spotify: disconnected")
    }

    // MARK: Sign-in

    /// Opens Spotify's consent page in the browser and waits for it to redirect back.
    @MainActor
    func connect() async throws {
        guard !clientID.isEmpty else { throw Failure.noClientID }
        login?.cancel()
        let verifier = Self.randomString(64)
        let challenge = Self.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomString(24)
        var q = URLComponents(string: "https://accounts.spotify.com/authorize")!
        q.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
        ]
        let authorizeURL = q.url!

        let server = CallbackServer(port: Self.port)
        login = server
        defer { if login === server { login = nil } }
        let params = try await server.waitForCallback(timeout: 300) {
            NSWorkspace.shared.open(authorizeURL)
        }
        if let error = params["error"] { throw Failure.denied(error) }
        guard params["state"] == state else { throw Failure.badState }
        guard let code = params["code"], !code.isEmpty else { throw Failure.denied("no code") }
        try await requestToken([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
            "client_id": clientID,
            "code_verifier": verifier,
        ])
        log("spotify: connected")
    }

    // MARK: Web API

    /// Your playlists, including ones you follow.
    @MainActor
    func playlists() async throws -> [Playlist] {
        var next = URL(string: "https://api.spotify.com/v1/me/playlists?limit=50")
        var out: [Playlist] = []
        while let url = next, out.count < 1000 {
            let page = try await get(url)
            for case let item as [String: Any] in page["items"] as? [Any] ?? [] {
                guard let id = item["id"] as? String, let name = item["name"] as? String else { continue }
                // Pick the image closest to tile size (Spotify sends 640/300/60, or one unsized mosaic).
                let images = (item["images"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
                let best = images.min {
                    abs(($0["width"] as? Int ?? 300) - 300) < abs(($1["width"] as? Int ?? 300) - 300)
                }
                // Called "tracks" before February 2026 and "items" after.
                let counts = (item["items"] as? [String: Any]) ?? (item["tracks"] as? [String: Any])
                out.append(Playlist(id: id, name: name,
                                    imageURL: (best?["url"] as? String).flatMap(URL.init(string:)),
                                    total: counts?["total"] as? Int,
                                    owner: (item["owner"] as? [String: Any])?["display_name"] as? String))
            }
            next = (page["next"] as? String).flatMap(URL.init(string:))
        }
        return out
    }

    @MainActor
    private func get(_ url: URL, retried: Bool = false) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(try await validAccessToken())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, !retried {
            accessToken = nil
            return try await get(url, retried: true)
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200, let json else {
            let message = (json?["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
            if status == 403 {
                throw Failure.server("Spotify refused (\(message)). Developer apps only work while the account that "
                                     + "owns the app has Premium, and only for users added to the app.")
            }
            throw Failure.server("Spotify error: \(message)")
        }
        return json
    }

    // MARK: Playback (Spotify Connect)

    /// Starts `uri` (playlist / album / artist) on this Mac's Spotify app.
    /// `offset` picks the starting song; `waitForDevice` allows for Spotify having just launched.
    @MainActor
    /// Where a playlist was left: the song and how far into it.
    struct Position: Codable {
        let track: String
        let ms: Int
    }

    /// Starts a playlist on this Mac: from `resume` if given, else from song number `offset`.
    func play(_ uri: String, shuffle: Bool, offset: Int?, resume: Position?, waitForDevice: Bool) async throws {
        var device = try await thisMac(wait: waitForDevice)
        func body(resuming: Bool) -> [String: Any] {
            var b: [String: Any] = ["context_uri": uri]
            if resuming, let resume {
                b["offset"] = ["uri": resume.track]
                b["position_ms"] = resume.ms
            } else if let offset {
                b["offset"] = ["position": offset]
            }
            return b
        }
        var status = try await send("PUT", "me/player/play", query: ["device_id": device], body: body(resuming: true))
        if status == 404 { // device went away (Spotify restarted): look it up again
            deviceID = nil
            device = try await thisMac(wait: true)
            status = try await send("PUT", "me/player/play", query: ["device_id": device], body: body(resuming: true))
        }
        if !(200..<300).contains(status), resume != nil { // that song may have left the playlist
            status = try await send("PUT", "me/player/play", query: ["device_id": device], body: body(resuming: false))
        }
        guard (200..<300).contains(status) else { throw Failure.server("Spotify playback error (HTTP \(status))") }
        // Shuffle after starting: the first song is already picked, this shuffles the rest.
        _ = try? await send("PUT", "me/player/shuffle",
                            query: ["state": shuffle ? "true" : "false", "device_id": device])
    }

    /// What's playing right now: the playlist (context), the song, and how far into it.
    func playback() async throws -> (context: String?, position: Position?)? {
        let (status, data) = try await raw("me/player")
        guard status == 200, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let context = (json["context"] as? [String: Any])?["uri"] as? String
        guard let track = (json["item"] as? [String: Any])?["uri"] as? String else { return (context, nil) }
        return (context, Position(track: track, ms: json["progress_ms"] as? Int ?? 0))
    }

    /// What you've played lately (Spotify keeps the last 50 songs), newest first: each playlist,
    /// album or artist once, with when you last played from it. Plus whatever is playing now.
    func recentlyPlayed() async throws -> [(uri: String, at: Date)] {
        var out: [(uri: String, at: Date)] = []
        if let now = try await playback()?.context { out.append((now, Date())) }
        guard canReadHistory else { return out }
        let (status, data) = try await raw("me/player/recently-played?limit=50")
        guard status == 200, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            log("spotify: recently played: HTTP \(status)")
            return out
        }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        for case let item as [String: Any] in json["items"] as? [Any] ?? [] {
            guard let uri = (item["context"] as? [String: Any])?["uri"] as? String,
                  Spotify.uri(from: uri) != nil, // playlists, albums, artists and shows (not Liked Songs)
                  !out.contains(where: { $0.uri == uri }),
                  let text = item["played_at"] as? String, let at = precise.date(from: text) ?? plain.date(from: text)
            else { continue }
            out.append((uri, at))
        }
        return out
    }

    private func raw(_ path: String, retried: Bool = false) async throws -> (Int, Data) {
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/\(path)")!)
        request.setValue("Bearer \(try await validAccessToken())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, !retried {
            accessToken = nil
            return try await raw(path, retried: true)
        }
        return (status, data)
    }

    private func thisMac(wait: Bool) async throws -> String {
        if let deviceID { return deviceID }
        // Spotify names this Mac's device after the computer name (Host.current() can stall on DNS).
        let name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? ""
        for attempt in 0..<(wait ? 10 : 1) {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            let json = try await get(URL(string: "https://api.spotify.com/v1/me/player/devices")!)
            let devices = (json["devices"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
            let computers = devices.filter { ($0["type"] as? String)?.lowercased() == "computer" }
            let mine = computers.first { $0["name"] as? String == name } ?? (computers.count == 1 ? computers.first : nil)
            if let id = mine?["id"] as? String {
                deviceID = id
                return id
            }
        }
        throw Failure.noDevice
    }

    /// A Web API call that returns no body worth reading. Returns the HTTP status.
    @MainActor
    @discardableResult
    private func send(_ method: String, _ path: String, query: [String: String] = [:],
                      body: [String: Any]? = nil, retried: Bool = false) async throws -> Int {
        var q = URLComponents(string: "https://api.spotify.com/v1/\(path)")!
        q.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: q.url!)
        request.httpMethod = method
        request.setValue("Bearer \(try await validAccessToken())", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else {
            request.setValue("0", forHTTPHeaderField: "Content-Length")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, !retried {
            accessToken = nil
            return try await send(method, path, query: query, body: body, retried: true)
        }
        if !(200..<300).contains(status) {
            let message = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String } ?? ""
            log("spotify \(method) \(path): HTTP \(status) \(message)")
        }
        return status
    }

    @MainActor
    private func validAccessToken() async throws -> String {
        if let token = accessToken, Date() < expiresAt { return token }
        guard let refresh = refreshToken else { throw Failure.notConnected }
        // One refresh at a time: Spotify may rotate the refresh token, so a second
        // concurrent refresh with the old one would fail.
        if let pending = refreshing {
            try await pending.value
        } else {
            let task = Task { @MainActor in
                try await self.requestToken(["grant_type": "refresh_token", "refresh_token": refresh,
                                             "client_id": self.clientID])
            }
            refreshing = task
            defer { refreshing = nil }
            try await task.value
        }
        guard let token = accessToken else { throw Failure.notConnected }
        return token
    }

    @MainActor
    private func requestToken(_ form: [String: String]) async throws {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode(form).utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard status == 200, let access = json["access_token"] as? String else {
            let reason = json["error_description"] as? String ?? json["error"] as? String ?? "HTTP \(status)"
            if json["error"] as? String == "invalid_grant", form["grant_type"] == "refresh_token" {
                disconnect() // revoked or expired: ask to connect again
            }
            throw Failure.server("Spotify sign-in failed: \(reason)")
        }
        accessToken = access
        expiresAt = Date().addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60)
        if let scope = json["scope"] as? String { grantedScope = scope }
        if let refresh = json["refresh_token"] as? String { refreshToken = refresh }
        save()
    }

    private func save() {
        guard let refreshToken,
              let data = try? JSONEncoder().encode(Saved(clientID: clientID, refreshToken: refreshToken,
                                                        scope: grantedScope)) else { return }
        try? data.write(to: Self.tokenFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.tokenFile.path)
    }

    // MARK: Helpers

    static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in chars.randomElement(using: &rng)! })
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func formEncode(_ form: [String: String]) -> String {
        var allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        allowed.insert(charactersIn: "-._~")
        return form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }
}

/// One-shot HTTP server on 127.0.0.1 that waits for the browser to come back from Spotify.
/// All of its state lives on `queue`.
final class CallbackServer: @unchecked Sendable {
    private let port: UInt16
    private let queue = DispatchQueue(label: "radiomenu.spotify-login")
    private var listener: NWListener?
    private var continuation: CheckedContinuation<[String: String], Error>?

    init(port: UInt16) { self.port = port }

    /// Starts listening, calls `whenReady` on the main thread, and returns the callback's query parameters.
    func waitForCallback(timeout: TimeInterval, whenReady: @escaping () -> Void) async throws -> [String: String] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self else { return continuation.resume(throwing: SpotifyAccount.Failure.cancelled) }
                self.continuation = continuation
                do {
                    let params = NWParameters.tcp
                    params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback),
                                                             port: NWEndpoint.Port(rawValue: self.port)!)
                    params.allowLocalEndpointReuse = true
                    let listener = try NWListener(using: params)
                    listener.stateUpdateHandler = { [weak self] state in
                        switch state {
                        case .ready: DispatchQueue.main.async(execute: whenReady)
                        case .failed(let error):
                            self?.finish(.failure(SpotifyAccount.Failure.listener(error.localizedDescription)))
                        default: break
                        }
                    }
                    listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
                    self.listener = listener
                    listener.start(queue: self.queue)
                    self.queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                        self?.finish(.failure(SpotifyAccount.Failure.timedOut))
                    }
                } catch {
                    self.finish(.failure(SpotifyAccount.Failure.listener(error.localizedDescription)))
                }
            }
        }
    }

    func cancel() {
        queue.async { self.finish(.failure(SpotifyAccount.Failure.cancelled)) }
    }

    private func finish(_ result: Result<[String: String], Error>) {
        listener?.cancel()
        listener = nil
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            // "GET /callback?code=…&state=… HTTP/1.1"
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let target = request.split(separator: "\r\n").first?.split(separator: " ").dropFirst().first ?? ""
            guard let url = URLComponents(string: String(target)), url.path == "/callback",
                  self.continuation != nil else {
                Self.reply(connection, status: "404 Not Found", message: "Nothing here.")
                return
            }
            var params: [String: String] = [:]
            for item in url.queryItems ?? [] { params[item.name] = item.value ?? "" }
            Self.reply(connection, status: "200 OK",
                       message: params["code"] != nil
                           ? "Radio Menu is connected to Spotify. You can close this tab."
                           : "Spotify sign-in didn't finish. You can close this tab and try again.")
            self.finish(.success(params))
        }
    }

    private static func reply(_ connection: NWConnection, status: String, message: String) {
        let body = """
        <!doctype html><meta charset="utf-8"><title>Radio Menu</title>
        <body style="margin:0;height:100vh;display:grid;place-items:center;background:#111;color:#fff;
        font:600 20px -apple-system,system-ui,sans-serif">\(message)</body>
        """
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in connection.cancel() })
    }
}
