import Carbon.HIToolbox
import Foundation

/// User settings, read from ~/Library/Application Support/Radio Menu/config.json.
struct Config: Decodable {
    var hotkey = "option+tab"
    var previousKeys = ["left", "a", "q"]
    var nextKeys = ["right", "d", "e"]
    var shuffleKeys = ["s"]
    /// Seconds resting on a tile before it starts playing. 0 = only on release / Return.
    var autoPlayDelay = 0.6
    var sources = ["leonida", "spotify", "radio"]
    /// Real stations for the Radio tab.
    var stations = LiveStations.defaults
    /// Client ID of your app at developer.spotify.com/dashboard; lets the Spotify tab list your playlists.
    var spotifyClientId = ""
    /// Extra Spotify links to show in the Spotify tab.
    var spotify: [String] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? d.hotkey
        previousKeys = try c.decodeIfPresent([String].self, forKey: .previousKeys) ?? d.previousKeys
        nextKeys = try c.decodeIfPresent([String].self, forKey: .nextKeys) ?? d.nextKeys
        shuffleKeys = try c.decodeIfPresent([String].self, forKey: .shuffleKeys) ?? d.shuffleKeys
        autoPlayDelay = try c.decodeIfPresent(Double.self, forKey: .autoPlayDelay) ?? d.autoPlayDelay
        sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? d.sources
        stations = try c.decodeIfPresent([LiveStations.Entry].self, forKey: .stations) ?? d.stations
        spotifyClientId = try c.decodeIfPresent(String.self, forKey: .spotifyClientId) ?? d.spotifyClientId
        spotify = try c.decodeIfPresent([String].self, forKey: .spotify) ?? d.spotify
    }

    private enum CodingKeys: String, CodingKey {
        case hotkey, previousKeys, nextKeys, shuffleKeys, autoPlayDelay, sources, stations, spotifyClientId, spotify
    }

    static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Radio Menu/config.json")

    static func load() -> Config {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? defaultFile.write(to: url, atomically: true, encoding: .utf8)
        }
        guard let data = try? Data(contentsOf: url) else { return Config() }
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            log("config.json is invalid, using defaults: \(error)")
            return Config()
        }
    }

    /// Saves the Spotify Client ID into config.json, keeping the rest of the file as written.
    static func setSpotifyClientID(_ id: String) throws {
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? defaultFile
        let entry = "\"spotifyClientId\": \"\(id)\""
        if let r = text.range(of: #""spotifyClientId"\s*:\s*"[^"]*""#, options: .regularExpression) {
            text.replaceSubrange(r, with: entry)
        } else if let brace = text.firstIndex(of: "{") {
            let rest = text[text.index(after: brace)...].trimmingCharacters(in: .whitespacesAndNewlines)
            text.insert(contentsOf: "\n  \(entry)" + (rest.hasPrefix("}") ? "" : ","), at: text.index(after: brace))
        } else {
            text = defaultFile.replacingOccurrences(of: "\"spotifyClientId\": \"\"", with: entry)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private static let defaultFile = """
    {
      "hotkey": "option+tab",
      "previousKeys": ["left", "a", "q"],
      "nextKeys": ["right", "d", "e"],
      "shuffleKeys": ["s"],
      "autoPlayDelay": 0.6,
      "sources": ["leonida", "spotify", "radio"],
      "stations": [
        {"name": "KEXP", "frequency": "90.3", "city": "Seattle", "stream": "https://kexp.streamguys1.com/kexp160.aac"}
      ],
      "spotifyClientId": "",
      "spotify": [],
      "_help": "Hold the hotkey to open, release to tune; tap it to keep the strip open. Return turns the selected station on or off. Key names: a-z, 0-9, left, right, up, down, tab, space, return, escape, delete, f1-f12, and ` [ ] , . / ; ' - =. Hotkey modifiers: cmd, option, ctrl, shift. Tabs (sources), in any order: leonida (the GTA VI stations, played in Spotify), spotify (your playlists), radio (real stations). stations: the Radio tab, each with a name and a stream link (a direct stream, .pls or .m3u), plus optional frequency and city. spotifyClientId: from developer.spotify.com/dashboard (or use Connect Spotify… in the menu) so the Spotify tab shows your playlists. spotify: extra playlist/album/artist links for the Spotify tab (Share > Copy link). Use Reload Settings in the menu bar after editing."
    }

    """
}

/// Parsed key settings.
struct KeyBindings {
    var hotKeyCode = kVK_Tab
    var hotKeyModifiers = optionKey
    var hotKeyLabel = "⌥⇥"
    var previous: Set<UInt16> = [UInt16(kVK_LeftArrow)]
    var next: Set<UInt16> = [UInt16(kVK_RightArrow)]
    var shuffle: Set<UInt16> = [UInt16(kVK_ANSI_S)]
    var previousLabel = "←"
    var nextLabel = "→"
    var shuffleLabel = "S"

    init(_ config: Config) {
        if let hk = Self.parseHotkey(config.hotkey) {
            (hotKeyCode, hotKeyModifiers, hotKeyLabel) = hk
        } else {
            log("couldn't read hotkey \"\(config.hotkey)\", using option+tab")
        }
        let prev = config.previousKeys.compactMap { Self.codes[$0.lowercased()] }
        let nxt = config.nextKeys.compactMap { Self.codes[$0.lowercased()] }
        if !prev.isEmpty { previous = Set(prev.map(UInt16.init)); previousLabel = Self.glyph(config.previousKeys[0]) }
        if !nxt.isEmpty { next = Set(nxt.map(UInt16.init)); nextLabel = Self.glyph(config.nextKeys[0]) }
        let shuf = config.shuffleKeys.compactMap { Self.codes[$0.lowercased()] }
        if !shuf.isEmpty { shuffle = Set(shuf.map(UInt16.init)); shuffleLabel = Self.glyph(config.shuffleKeys[0]) }
    }

    static func parseHotkey(_ spec: String) -> (Int, Int, String)? {
        let parts = spec.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let keyName = parts.last, let code = codes[keyName] else { return nil }
        var mods = 0
        var label = ""
        for m in parts.dropLast() {
            switch m {
            case "ctrl", "control": mods |= controlKey; label += "⌃"
            case "option", "opt", "alt": mods |= optionKey; label += "⌥"
            case "shift": mods |= shiftKey; label += "⇧"
            case "cmd", "command": mods |= cmdKey; label += "⌘"
            default: return nil
            }
        }
        return (code, mods, label + glyph(keyName))
    }

    static func glyph(_ name: String) -> String {
        switch name.lowercased() {
        case "left": return "←"
        case "right": return "→"
        case "up": return "↑"
        case "down": return "↓"
        case "tab": return "⇥"
        case "return", "enter": return "↩"
        case "space": return "Space"
        case "escape", "esc": return "Esc"
        case "delete": return "⌫"
        default: return name.uppercased()
        }
    }

    static let codes: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
        "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
        "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
        "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
        "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
        "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
        "tab": kVK_Tab, "space": kVK_Space, "return": kVK_Return, "enter": kVK_Return,
        "escape": kVK_Escape, "esc": kVK_Escape, "delete": kVK_Delete,
        "`": kVK_ANSI_Grave, "grave": kVK_ANSI_Grave, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
        ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, ";": kVK_ANSI_Semicolon,
        "'": kVK_ANSI_Quote, "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "\\": kVK_ANSI_Backslash,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
        "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
    ]
}
