import Carbon.HIToolbox
import Foundation

/// User settings, read from ~/Library/Application Support/Radio Menu/config.json.
struct Config: Decodable {
    var hotkey = "option+tab"
    var previousKeys = ["left", "a", "q"]
    var nextKeys = ["right", "d", "e"]
    var shuffleKeys = ["s"]
    var previousTabKeys = ["up"]
    var nextTabKeys = ["down"]
    /// Turns the selected station on, or off if it's playing.
    var toggleKeys = ["return", "space"]
    var closeKeys = ["escape"]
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
        previousTabKeys = try c.decodeIfPresent([String].self, forKey: .previousTabKeys) ?? d.previousTabKeys
        nextTabKeys = try c.decodeIfPresent([String].self, forKey: .nextTabKeys) ?? d.nextTabKeys
        toggleKeys = try c.decodeIfPresent([String].self, forKey: .toggleKeys) ?? d.toggleKeys
        closeKeys = try c.decodeIfPresent([String].self, forKey: .closeKeys) ?? d.closeKeys
        autoPlayDelay = try c.decodeIfPresent(Double.self, forKey: .autoPlayDelay) ?? d.autoPlayDelay
        sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? d.sources
        stations = try c.decodeIfPresent([LiveStations.Entry].self, forKey: .stations) ?? d.stations
        spotifyClientId = try c.decodeIfPresent(String.self, forKey: .spotifyClientId) ?? d.spotifyClientId
        spotify = try c.decodeIfPresent([String].self, forKey: .spotify) ?? d.spotify
    }

    private enum CodingKeys: String, CodingKey {
        case hotkey, previousKeys, nextKeys, shuffleKeys, previousTabKeys, nextTabKeys, toggleKeys, closeKeys
        case autoPlayDelay, sources, stations, spotifyClientId, spotify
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
    static func setSpotifyClientID(_ id: String) throws { try set("spotifyClientId", to: id) }

    /// Writes one text setting into config.json, keeping the rest of the file as written.
    static func set(_ key: String, to value: String) throws {
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? defaultFile
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let entry = "\"\(key)\": \"\(escaped)\""
        if let r = text.range(of: #""\#(key)"\s*:\s*"(\\.|[^"\\])*""#, options: .regularExpression) {
            text.replaceSubrange(r, with: entry)
        } else if let brace = text.firstIndex(of: "{") {
            let rest = text[text.index(after: brace)...].trimmingCharacters(in: .whitespacesAndNewlines)
            text.insert(contentsOf: "\n  \(entry)" + (rest.hasPrefix("}") ? "" : ","), at: text.index(after: brace))
        } else {
            text = defaultFile
            try set(key, to: value) // fall back on a fresh file
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private static let defaultFile = """
    {
      "hotkey": "option+tab",
      "previousKeys": ["left", "a", "q"],
      "nextKeys": ["right", "d", "e"],
      "previousTabKeys": ["up"],
      "nextTabKeys": ["down"],
      "toggleKeys": ["return", "space"],
      "shuffleKeys": ["s"],
      "closeKeys": ["escape"],
      "autoPlayDelay": 0.6,
      "sources": ["leonida", "spotify", "radio"],
      "stations": [
    \(LiveStations.defaultsJSON)
      ],
      "spotifyClientId": "",
      "spotify": [],
      "_help": "\(helpText)"
    }

    """

    static let helpText = "Hold the hotkey to open, release to tune; tap it to keep the strip open (Change Hotkey… in the menu records a new one). Keys while open: previousKeys / nextKeys move through stations, previousTabKeys / nextTabKeys change tab, toggleKeys turn the selected station on or off, shuffleKeys toggle shuffle, closeKeys close the strip. Key names: a-z, 0-9, left, right, up, down, tab, space, return, escape, delete, f1-f20, keypad0-keypad9, and ` [ ] , . / ; ' - =. Hotkey modifiers: cmd, option, ctrl, shift (or none, e.g. \\\"f5\\\"). Tabs (sources), in any order: leonida (the GTA VI stations, played in Spotify), spotify (your playlists), radio (real stations). stations: the Radio tab, each with a name and a stream link (a direct stream, .pls or .m3u), plus optional frequency, city, logo (image link), logoBackground (\\\"#RRGGBB\\\") and logoCrop ([x, y, width, height] as fractions). spotifyClientId: from developer.spotify.com/dashboard (or use Connect Spotify… in the menu). spotify: extra playlist/album/artist links for the Spotify tab (Share > Copy link). Use Reload Settings in the menu bar after editing."
}

/// Parsed key settings.
struct KeyBindings {
    struct Keys {
        let codes: Set<UInt16>
        /// The first key, as shown on the strip.
        let label: String

        func contains(_ code: UInt16) -> Bool { codes.contains(code) }
    }

    var hotKeyCode = kVK_Tab
    var hotKeyModifiers = optionKey
    var hotKeyLabel = "⌥⇥"
    var previous: Keys
    var next: Keys
    var previousTab: Keys
    var nextTab: Keys
    var toggle: Keys
    var shuffle: Keys
    var close: Keys
    var previousLabel: String { previous.label }
    var nextLabel: String { next.label }
    var toggleLabel: String { toggle.label }
    var shuffleLabel: String { shuffle.label }

    init(_ config: Config) {
        if let hk = Self.parseHotkey(config.hotkey) {
            (hotKeyCode, hotKeyModifiers, hotKeyLabel) = hk
        } else {
            log("couldn't read hotkey \"\(config.hotkey)\", using option+tab")
        }
        let d = Config()
        previous = Self.keys(config.previousKeys, "previousKeys", or: d.previousKeys)
        next = Self.keys(config.nextKeys, "nextKeys", or: d.nextKeys)
        previousTab = Self.keys(config.previousTabKeys, "previousTabKeys", or: d.previousTabKeys)
        nextTab = Self.keys(config.nextTabKeys, "nextTabKeys", or: d.nextTabKeys)
        toggle = Self.keys(config.toggleKeys, "toggleKeys", or: d.toggleKeys)
        shuffle = Self.keys(config.shuffleKeys, "shuffleKeys", or: d.shuffleKeys)
        close = Self.keys(config.closeKeys, "closeKeys", or: d.closeKeys)
    }

    private static func keys(_ names: [String], _ setting: String, or fallback: [String]) -> Keys {
        let known = names.filter { codes[$0.lowercased()] != nil }
        for bad in names where codes[bad.lowercased()] == nil { log("\(setting): unknown key \"\(bad)\"") }
        let use = known.isEmpty ? fallback : known
        var set = Set(use.compactMap { codes[$0.lowercased()] }.map(UInt16.init))
        if set.contains(UInt16(kVK_Return)) { set.insert(UInt16(kVK_ANSI_KeypadEnter)) } // the other Return key
        return Keys(codes: set, label: glyph(use[0]))
    }

    /// The config name for a key code, for recording a new hotkey.
    static func name(for code: Int) -> String? {
        let preferred: Set<String> = ["return", "escape", "`"]
        return codes.filter { $0.value == code }.map(\.key)
            .min { (preferred.contains($0) ? 0 : 1, $0.count) < (preferred.contains($1) ? 0 : 1, $1.count) }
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
        case "forwarddelete": return "⌦"
        case "keypadenter": return "⌤"
        case "home": return "↖"
        case "end": return "↘"
        case "pageup": return "⇞"
        case "pagedown": return "⇟"
        case let n where n.hasPrefix("keypad"): return String(n.dropFirst(6))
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
        "f13": kVK_F13, "f14": kVK_F14, "f15": kVK_F15, "f16": kVK_F16, "f17": kVK_F17, "f18": kVK_F18,
        "f19": kVK_F19, "f20": kVK_F20,
        "keypad0": kVK_ANSI_Keypad0, "keypad1": kVK_ANSI_Keypad1, "keypad2": kVK_ANSI_Keypad2,
        "keypad3": kVK_ANSI_Keypad3, "keypad4": kVK_ANSI_Keypad4, "keypad5": kVK_ANSI_Keypad5,
        "keypad6": kVK_ANSI_Keypad6, "keypad7": kVK_ANSI_Keypad7, "keypad8": kVK_ANSI_Keypad8,
        "keypad9": kVK_ANSI_Keypad9, "keypadenter": kVK_ANSI_KeypadEnter, "forwarddelete": kVK_ForwardDelete,
        "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
    ]
}
