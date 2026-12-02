import SwiftUI

/// What a tile actually plays.
enum PlayTarget: Equatable {
    case stream(playlist: URL, feed: String)   // SomaFM .pls + its song feed id
    case appleMusic(playlistID: String)        // Music.app persistent ID
    case spotify(uri: String)                  // spotify:playlist:…
}

/// One tile in the strip.
struct Channel: Identifiable, Equatable {
    let id: String
    var name: String
    var detail: String
    var callsign: String   // big text on generated tile art
    var caption: String    // small text under it
    var colors: [Color]
    let target: PlayTarget

    static func == (a: Channel, b: Channel) -> Bool { a.id == b.id }

    static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(red: r / 255, green: g / 255, blue: b / 255)
    }

    /// A stable gradient for things that have no cover art.
    static func palette(for seed: String) -> [Color] {
        let pairs: [[Color]] = [
            [rgb(0, 210, 200), rgb(10, 80, 130)],
            [rgb(255, 60, 170), rgb(90, 30, 160)],
            [rgb(80, 220, 90), rgb(200, 160, 20)],
            [rgb(255, 140, 40), rgb(110, 55, 20)],
            [rgb(120, 110, 255), rgb(30, 20, 90)],
            [rgb(235, 40, 70), rgb(90, 10, 40)],
            [rgb(60, 160, 255), rgb(15, 40, 120)],
            [rgb(255, 215, 40), rgb(240, 60, 150)],
        ]
        let h = seed.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        return pairs[h % pairs.count]
    }

    static func initials(_ name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        let letters = words.prefix(3).compactMap(\.first)
        return letters.isEmpty ? "♪" : String(letters).uppercased()
    }
}

/// The Live Radio tab: made-up station brands over SomaFM's free, listener-supported streams.
enum RadioStations {
    static let all: [Channel] = [
        station("tide", "Low Tide FM", "98.1", "TIDE", "Downtempo & ambient", "Groove Salad", "groovesalad256",
                Channel.rgb(0, 210, 200), Channel.rgb(10, 80, 130)),
        station("rewind", "Rewind 80", "88.0", "RW80", "Synthpop & new wave", "Underground 80s", "u80s256",
                Channel.rgb(255, 60, 170), Channel.rgb(90, 30, 160)),
        station("hurricane", "Hurricane Sound", "101.9", "HRCN", "Reggae & dub", "Heavyweight Reggae", "reggae256",
                Channel.rgb(80, 220, 90), Channel.rgb(200, 160, 20)),
        station("swamp", "Swampland Radio", "92.3", "SWMP", "Americana & outlaw country", "Boot Liquor", "bootliquor320",
                Channel.rgb(255, 140, 40), Channel.rgb(110, 55, 20)),
        station("nite", "Night Shift", "94.7", "NITE", "Instrumental hip-hop", "Fluid", "fluid",
                Channel.rgb(120, 110, 255), Channel.rgb(30, 20, 90)),
        station("velvet", "The Velvet Room", "107.5", "VLVT", "Spy lounge & exotica", "Secret Agent", "secretagent",
                Channel.rgb(235, 40, 70), Channel.rgb(90, 10, 40)),
        station("overdrive", "Overdrive", "66.6", "OVR", "Metal", "Metal Detector", "metal",
                Channel.rgb(255, 70, 30), Channel.rgb(35, 35, 40)),
        station("blue", "Blue Hour", "89.3", "BLUE", "Jazz", "Sonic Universe", "sonicuniverse256",
                Channel.rgb(60, 160, 255), Channel.rgb(15, 40, 120)),
        station("pixel", "Pixel Pop", "103.3", "PXL", "Electropop & indie", "PopTron", "poptron",
                Channel.rgb(255, 215, 40), Channel.rgb(240, 60, 150)),
    ]

    private static func station(_ id: String, _ name: String, _ freq: String, _ call: String,
                                _ genre: String, _ somaName: String, _ pls: String,
                                _ a: Color, _ b: Color) -> Channel {
        var feed = pls
        while feed.last?.isNumber == true { feed.removeLast() }
        return Channel(id: "radio:\(id)", name: name, detail: "\(genre) · SomaFM \(somaName)",
                       callsign: call, caption: freq, colors: [a, b],
                       target: .stream(playlist: URL(string: "https://api.somafm.com/\(pls).pls")!, feed: feed))
    }
}

/// The GTA VI in-game music stations, as the playlists Spotify publishes for them
/// ("GTAVI Radio: …"; The Vault's comes from CircoLoco Records, who run that station).
/// Songs only: no DJs, ads or talk. Spotify keeps adding to them as more of the game's music comes out.
enum GTAStations {
    static let all: [Channel] = [
        gta("Flash FM", "FLASH", "", "37i9dQZF1DWW3zGGXBB1qW"),
        gta("Vice City FM", "VCFM", "", "37i9dQZF1DWX5C5DqVMcOk"),
        gta("VCRR", "VCRR", "", "37i9dQZF1DWURyzas9h4zm"),
        gta("V-Rock", "V-ROCK", "", "37i9dQZF1DXaWImNAzqnz6"),
        gta("Emotion 98.3", "EMO", "98.3", "37i9dQZF1DX1ZcUqIGOF7E"),
        gta("Honey FM", "HONEY", "", "37i9dQZF1DX2esb8L2ZuIN"),
        gta("Back Country Radio", "BCR", "", "37i9dQZF1DX6wHAaQgEaql"),
        gta("Cocoteo FM", "COCO", "", "37i9dQZF1DXbPiTvBXRA4K"),
        gta("Radio La Ola", "OLA", "", "37i9dQZF1DWXTWbz68EG90"),
        gta("Dirty South Classics", "DSC", "", "37i9dQZF1DXcsfnAtkn9GL"),
        gta("Stockyard FM", "STOCK", "", "37i9dQZF1DXdGIiMhKyPsA"),
        gta("The Chamber 106.6", "CHMBR", "106.6", "37i9dQZF1DWSRdro1ZJ0nG"),
        gta("CircoLoco Records Radio", "CIRCO", "", "37i9dQZF1DWSl1fPFVnb1Q"),
        gta("The Vault", "VAULT", "", "5KEL2YvOjdR2JXIH4LxrXD"),
        gta("AfroBank FM", "AFRO", "", "37i9dQZF1DXcGCMmxwmtXk"),
        gta("Radio On-U", "ON-U", "", "37i9dQZF1DWSsYu3Tj6uGn"),
        gta("Kaleidoscope FM", "KALEI", "", "37i9dQZF1DWWLeCsyejmsh"),
        gta("Worldwide FM", "WWFM", "", "37i9dQZF1DXaPd3e6CWiCG"),
        gta("Leonida Jazz", "JAZZ", "", "37i9dQZF1DX4fmN0DulRNZ"),
        gta("Gloriana Blues", "BLUES", "", "37i9dQZF1DX6B23dNssi5n"),
        gta("Symphony FM", "SYMPH", "", "37i9dQZF1DX5PWb8VgtRes"),
    ]

    private static func gta(_ name: String, _ call: String, _ caption: String, _ playlist: String) -> Channel {
        let uri = "spotify:playlist:\(playlist)"
        return Channel(id: uri, name: name, detail: "GTA VI station · Spotify", callsign: call, caption: caption,
                       colors: Channel.palette(for: name), target: .spotify(uri: uri))
    }
}
