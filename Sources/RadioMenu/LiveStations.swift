import Foundation

/// The Live Radio tab: real radio stations' web streams, listed in settings (KEXP by default).
enum LiveStations {
    /// One entry in config.json's "stations" list.
    struct Entry: Decodable {
        let name: String
        let stream: String
        var frequency: String?
        var city: String?
    }

    static let defaults = [
        Entry(name: "KEXP", stream: "https://kexp.streamguys1.com/kexp160.aac", frequency: "90.3", city: "Seattle"),
    ]

    static func channels(from entries: [Entry]) -> [Channel] {
        entries.compactMap { e -> Channel? in
            guard let url = URL(string: e.stream.trimmingCharacters(in: .whitespaces)), url.scheme?.hasPrefix("http") == true else {
                log("skipping station \"\(e.name)\": stream isn't a web link")
                return nil
            }
            let detail = [e.city, e.frequency.map { "\($0) FM" }].compactMap { $0 }.joined(separator: " · ")
            let feed: NowPlayingFeed? = url.host?.contains("kexp") == true ? .kexp : nil
            return Channel(id: "live:\(url.absoluteString)", name: e.name,
                           detail: detail.isEmpty ? "Live radio" : detail,
                           callsign: e.name.count <= 6 ? e.name.uppercased() : Channel.initials(e.name),
                           caption: e.frequency ?? "", colors: Channel.palette(for: e.name),
                           target: .stream(url: url, feed: feed))
        }
    }
}

/// Where to find out what a station is playing.
enum NowPlayingFeed: Equatable {
    case kexp

    /// (title, artist) on air now. Between songs, the show and its host.
    func current() async -> (title: String, artist: String)? {
        switch self {
        case .kexp: return await KEXP.current()
        }
    }
}

/// KEXP's public API: the latest play, or the show that's on during a break.
private enum KEXP {
    private struct Plays: Decodable {
        struct Play: Decodable {
            let play_type: String
            let song: String?
            let artist: String?
            let show_uri: String?
        }
        let results: [Play]
    }

    private struct Show: Decodable {
        let program_name: String?
        let host_names: [String]?
    }

    static func current() async -> (title: String, artist: String)? {
        guard let url = URL(string: "https://api.kexp.org/v2/plays/?limit=1&ordering=-airdate"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let play = try? JSONDecoder().decode(Plays.self, from: data).results.first else { return nil }
        if play.play_type == "trackplay", let song = play.song {
            return (song, play.artist ?? "")
        }
        guard let showURL = play.show_uri.flatMap(URL.init(string:)),
              let (showData, _) = try? await URLSession.shared.data(from: showURL),
              let show = try? JSONDecoder().decode(Show.self, from: showData),
              let program = show.program_name else { return nil }
        let hosts = (show.host_names ?? []).joined(separator: " & ")
        return (program, hosts.isEmpty ? "" : "with \(hosts)")
    }
}
