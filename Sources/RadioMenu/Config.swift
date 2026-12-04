import AppKit
import Carbon.HIToolbox

/// User settings, kept in ~/Library/Application Support/Radio Menu/config.json.
/// The Settings window edits them; the file can also be edited by hand.
struct Config: Codable, Equatable {
    /// Held on their own (no other key), so it takes no shortcut away from other apps.
    var hotkey = "ctrl+shift"
    var previousKeys = ["left", "a", "q"]
    var nextKeys = ["right", "d", "e"]
    var previousTabKeys = ["up"]
    var nextTabKeys = ["down"]
    /// Turns the selected station on, or off if it's playing.
    var toggleKeys = ["return", "space"]
    var shuffleKeys = ["s"]
    var closeKeys = ["escape"]
    /// Seconds resting on a tile before it starts playing. 0 = only on release / Return.
    var autoPlayDelay = 0.6
    var sources = ["leonida", "spotify", "radio", "streams"]
    /// Real stations for the Radio tab.
    var stations = LiveStations.defaults
    /// YouTube and Twitch live streams for the Streams tab.
    var streams = WebStream.defaults
    /// Show streams' video window. Off = audio only, with the player hidden.
    var streamVideo = true
    /// Client ID of your app at developer.spotify.com/dashboard; lets the Spotify tab list your playlists.
    var spotifyClientId = ""
    /// Extra Spotify links to show in the Spotify tab.
    var spotify: [String] = []
    /// How many of your most recently played playlists, albums and artists the Spotify tab shows. 0 = all.
    var spotifyLimit = 30

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? d.hotkey
        previousKeys = try c.decodeIfPresent([String].self, forKey: .previousKeys) ?? d.previousKeys
        nextKeys = try c.decodeIfPresent([String].self, forKey: .nextKeys) ?? d.nextKeys
        previousTabKeys = try c.decodeIfPresent([String].self, forKey: .previousTabKeys) ?? d.previousTabKeys
        nextTabKeys = try c.decodeIfPresent([String].self, forKey: .nextTabKeys) ?? d.nextTabKeys
        toggleKeys = try c.decodeIfPresent([String].self, forKey: .toggleKeys) ?? d.toggleKeys
        shuffleKeys = try c.decodeIfPresent([String].self, forKey: .shuffleKeys) ?? d.shuffleKeys
        closeKeys = try c.decodeIfPresent([String].self, forKey: .closeKeys) ?? d.closeKeys
        autoPlayDelay = try c.decodeIfPresent(Double.self, forKey: .autoPlayDelay) ?? d.autoPlayDelay
        sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? d.sources
        stations = try c.decodeIfPresent([LiveStations.Entry].self, forKey: .stations) ?? d.stations
        spotifyClientId = try c.decodeIfPresent(String.self, forKey: .spotifyClientId) ?? d.spotifyClientId
        spotify = try c.decodeIfPresent([String].self, forKey: .spotify) ?? d.spotify
        spotifyLimit = max(0, try c.decodeIfPresent(Int.self, forKey: .spotifyLimit) ?? d.spotifyLimit)
        streamVideo = try c.decodeIfPresent(Bool.self, forKey: .streamVideo) ?? d.streamVideo
        if let streams = try c.decodeIfPresent([WebStream.Entry].self, forKey: .streams) {
            self.streams = streams
        } else if !sources.contains("streams") {
            sources.append("streams") // settings from before there was a Streams tab
        }
    }

    private enum CodingKeys: String, CodingKey {
        case hotkey, previousKeys, nextKeys, previousTabKeys, nextTabKeys, toggleKeys, shuffleKeys, closeKeys
        case autoPlayDelay, sources, stations, streams, streamVideo, spotifyClientId, spotify, spotifyLimit
    }

    static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Radio Menu/config.json")

    static func load() -> Config {
        if !FileManager.default.fileExists(atPath: url.path) { try? Config().save() }
        guard let data = try? Data(contentsOf: url) else { return Config() }
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            log("config.json is invalid, using defaults: \(error)")
            return Config()
        }
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: Self.url, atomically: true, encoding: .utf8)
    }

    static func setSpotifyClientID(_ id: String) throws {
        var config = load()
        config.spotifyClientId = id
        try config.save()
    }

    /// The file, laid out to be readable: one setting per line, one station per line.
    var text: String {
        func j(_ value: Any) -> String {
            let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            return data.flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        }
        func object(_ fields: [(String, Any?)]) -> String {
            "{" + fields.compactMap { k, v in v.map { "\(j(k)): \(j($0))" } }.joined(separator: ", ") + "}"
        }
        func list(_ items: [String]) -> String {
            items.isEmpty ? "[]" : "[\n" + items.map { "    " + $0 }.joined(separator: ",\n") + "\n  ]"
        }
        let stationLines = stations.map { e in
            object([("name", e.name), ("frequency", e.frequency), ("city", e.city), ("stream", e.stream),
                    ("logo", e.logo), ("logoBackground", e.logoBackground), ("logoCrop", e.logoCrop),
                    ("nowPlaying", e.nowPlaying)])
        }
        let streamLines = streams.map { object([("name", $0.name), ("url", $0.url)]) }
        let lines: [(String, String)] = [
            ("hotkey", j(hotkey)), ("previousKeys", j(previousKeys)), ("nextKeys", j(nextKeys)),
            ("previousTabKeys", j(previousTabKeys)), ("nextTabKeys", j(nextTabKeys)), ("toggleKeys", j(toggleKeys)),
            ("shuffleKeys", j(shuffleKeys)), ("closeKeys", j(closeKeys)),
            ("autoPlayDelay", String(format: "%g", autoPlayDelay)), ("sources", j(sources)),
            ("stations", list(stationLines)), ("streams", list(streamLines)), ("streamVideo", streamVideo ? "true" : "false"),
            ("spotifyClientId", j(spotifyClientId)), ("spotify", j(spotify)), ("spotifyLimit", "\(spotifyLimit)"),
            ("_help", j(Self.helpText)),
        ]
        return "{\n" + lines.map { "  \(j($0.0)): \($0.1)" }.joined(separator: ",\n") + "\n}\n"
    }

    static let helpText = "Easiest to change in Radio Menu's Settings window (menu bar icon > Settings…). Editing by hand: choose Reload Settings afterwards. hotkey: a key with modifiers (\"ctrl+option+r\"), a function key (\"f5\"), or modifiers alone (\"ctrl+cmd\"). Key names: a-z, 0-9, left, right, up, down, tab, space, return, escape, delete, f1-f20, keypad0-keypad9, home, end, pageup, pagedown, and ` [ ] , . / ; ' - =. sources (in order on the strip): leonida, spotify, radio, streams. stations: name and stream link (direct, .pls or .m3u), plus optional frequency, city, logo, logoBackground (\"#RRGGBB\"), logoCrop ([x, y, width, height] as fractions) and nowPlaying (a spinitron.com/CALLSIGN page). streams: name and a YouTube or Twitch link. streamVideo: false plays streams as audio only. spotifyLimit: how many recently played items the Spotify tab shows (0 = all)."
}

/// The keys used while the strip is open, for listing in Settings.
enum KeyAction: String, CaseIterable, Identifiable {
    case previous, next, previousTab, nextTab, toggle, shuffle, close

    var id: String { rawValue }

    var title: String {
        switch self {
        case .previous: return "Previous station"
        case .next: return "Next station"
        case .previousTab: return "Previous tab"
        case .nextTab: return "Next tab"
        case .toggle: return "Turn on / off"
        case .shuffle: return "Shuffle"
        case .close: return "Close the strip"
        }
    }

    var keyPath: WritableKeyPath<Config, [String]> {
        switch self {
        case .previous: return \.previousKeys
        case .next: return \.nextKeys
        case .previousTab: return \.previousTabKeys
        case .nextTab: return \.nextTabKeys
        case .toggle: return \.toggleKeys
        case .shuffle: return \.shuffleKeys
        case .close: return \.closeKeys
        }
    }
}

/// Parsed key settings.
struct KeyBindings {
    struct Keys {
        let codes: Set<UInt16>
        /// The first key, as shown on the strip.
        let label: String

        func contains(_ code: UInt16) -> Bool { codes.contains(code) }
    }

    /// The hotkey: a key (with or without modifiers), or modifiers held on their own.
    var hotKeyCode: Int? = nil
    var hotKeyModifiers = controlKey | shiftKey
    var hotKeyFlags: NSEvent.ModifierFlags = [.control, .shift]
    var hotKeyLabel = "⌃⇧"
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
            (hotKeyCode, hotKeyModifiers, hotKeyFlags, hotKeyLabel) = hk
        } else {
            log("couldn't read hotkey \"\(config.hotkey)\", using ctrl+shift")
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

    /// The config name for a key code, for recording keys.
    static func name(for code: Int) -> String? {
        let preferred: Set<String> = ["return", "escape", "`"]
        return codes.filter { $0.value == code }.map(\.key)
            .min { (preferred.contains($0) ? 0 : 1, $0.count) < (preferred.contains($1) ? 0 : 1, $1.count) }
    }

    /// "ctrl+option+r", "f5" or "ctrl+cmd" → key code (nil for modifiers alone), Carbon modifiers,
    /// modifier flags and a label like "⌃⌥R".
    static func parseHotkey(_ spec: String) -> (Int?, Int, NSEvent.ModifierFlags, String)? {
        let parts = spec.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }
        var mods = 0
        var flags: NSEvent.ModifierFlags = []
        var code: Int?
        var keyName: String?
        for (i, part) in parts.enumerated() {
            switch part {
            case "ctrl", "control": mods |= controlKey; flags.insert(.control)
            case "option", "opt", "alt": mods |= optionKey; flags.insert(.option)
            case "shift": mods |= shiftKey; flags.insert(.shift)
            case "cmd", "command": mods |= cmdKey; flags.insert(.command)
            default:
                guard i == parts.count - 1, let c = codes[part] else { return nil }
                code = c
                keyName = part
            }
        }
        if code == nil && flags.count < 2 { return nil } // a single modifier alone would trigger all the time
        return (code, mods, flags, modifierLabel(flags) + (keyName.map(glyph) ?? ""))
    }

    /// "ctrl+option+…" in Apple's order, for writing a recorded hotkey.
    static func spec(flags: NSEvent.ModifierFlags, key: String?) -> String {
        var parts: [String] = []
        if flags.contains(.control) { parts.append("ctrl") }
        if flags.contains(.option) { parts.append("option") }
        if flags.contains(.shift) { parts.append("shift") }
        if flags.contains(.command) { parts.append("cmd") }
        if let key { parts.append(key) }
        return parts.joined(separator: "+")
    }

    static func modifierLabel(_ flags: NSEvent.ModifierFlags) -> String {
        (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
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

private extension NSEvent.ModifierFlags {
    var count: Int { ([.control, .option, .shift, .command] as [NSEvent.ModifierFlags]).filter { contains($0) }.count }
}
