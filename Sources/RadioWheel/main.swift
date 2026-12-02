import AppKit
import SwiftUI

setvbuf(stdout, nil, _IOLBF, 0)

let args = CommandLine.arguments

// `RadioWheel --snapshot out.png [--position N] [--off] [--covers]` renders the strip over a fake desktop and exits.
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    let position = args.firstIndex(of: "--position").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 0
    // Fetch covers off the main thread, then render on it, the same way the app draws.
    var covers: [String: NSImage] = [:]
    if args.contains("--covers") {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            covers = await fetchCovers(GTAStations.all)
            done.signal()
        }
        done.wait()
    }
    MainActor.assumeIsolated {
        renderSnapshot(to: args[i + 1], position: position, playing: !args.contains("--off"), covers: covers)
    }
    exit(0)
}

// `RadioWheel --icon-preview out.png` draws the menu-bar icon large, on a light and a dark menu bar.
if let i = args.firstIndex(of: "--icon-preview"), i + 1 < args.count {
    let size = NSSize(width: 720, height: 260)
    let preview = NSImage(size: size, flipped: false) { _ in
        NSColor(white: 0.93, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 360, height: 260).fill()
        NSColor(white: 0.13, alpha: 1).setFill()
        NSRect(x: 360, y: 0, width: 360, height: 260).fill()
        MenuBarIcon.draw(in: NSRect(x: 0, y: 55, width: 360, height: 150), color: .black)
        MenuBarIcon.draw(in: NSRect(x: 360, y: 55, width: 360, height: 150), color: .white)
        return true
    }
    if let cg = preview.cgImage(forProposedRect: nil, context: nil, hints: nil),
       let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: args[i + 1]))
        print("wrote \(args[i + 1])")
    }
    exit(0)
}

// `RadioWheel --test-callback` waits for one Spotify sign-in callback on 127.0.0.1 and prints it.
if args.contains("--test-callback") {
    let server = CallbackServer(port: SpotifyAccount.port)
    Task {
        do {
            let params = try await server.waitForCallback(timeout: 30) { print("listening on \(SpotifyAccount.redirectURI)") }
            print("callback: \(params.sorted { $0.key < $1.key })")
        } catch {
            print("error: \(error.localizedDescription)")
        }
        exit(0)
    }
    dispatchMain()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

func fetchCovers(_ channels: [Channel]) async -> [String: NSImage] {
    await withTaskGroup(of: (String, NSImage?).self) { group in
        for ch in channels {
            guard case .spotify(let uri) = ch.target else { continue }
            group.addTask { (ch.id, await Spotify.lookup(uri)?.image) }
        }
        var out: [String: NSImage] = [:]
        for await (id, image) in group { out[id] = image }
        print("covers: \(out.count) of \(channels.count)")
        return out
    }
}

@MainActor
func renderSnapshot(to path: String, position: Int, playing: Bool, covers: [String: NSImage]) {
    let model = StripModel()
    model.jump(source: 0, position: position)
    model.isVisible = true
    let library = SourceLibrary()
    library.sources = [
        .init(id: "radio", title: "RADIO", channels: GTAStations.all, loaded: true),
        .init(id: "live", title: "LIVE RADIO", channels: RadioStations.all, loaded: true),
        .init(id: "applemusic", title: "APPLE MUSIC", channels: [], loaded: true),
        .init(id: "spotify", title: "SPOTIFY", channels: [], loaded: true),
    ]
    library.artwork = covers
    let player = Player()
    if playing {
        player.preview(GTAStations.all[StripModel.wrap(position, GTAStations.all.count)])
    }

    let inset: CGFloat = 33
    let band = inset + StripView.bandHeight
    let view = ZStack(alignment: .top) {
        FakeDesktop()
        FakeDesktop()
            .blur(radius: 26)
            .mask(alignment: .top) {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.45),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: band)
            }
        StripView(model: model, library: library, player: player, topInset: inset,
                  previousKey: "←", nextKey: "→")
    }
    .frame(width: 1512, height: 982)

    let renderer = ImageRenderer(content: view)
    renderer.scale = 1
    guard let cg = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
        print("snapshot failed")
        return
    }
    try? png.write(to: URL(fileURLWithPath: path))
    print("wrote \(path)")
}

/// Stand-in wallpaper and windows so the snapshot shows the strip over a real-looking screen.
struct FakeDesktop: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.98, green: 0.62, blue: 0.4),
                                    Color(red: 0.55, green: 0.25, blue: 0.55),
                                    Color(red: 0.1, green: 0.12, blue: 0.3)],
                           startPoint: .top, endPoint: .bottom)
            RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.96))
                .frame(width: 760, height: 600).offset(x: 120, y: 110)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<9, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.8))
                        .frame(width: CGFloat(420 + (i * 37) % 200), height: 12)
                }
            }
            .offset(x: 170, y: 190)
            RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.12, green: 0.13, blue: 0.16))
                .frame(width: 640, height: 430).offset(x: 760, y: 300)
            Rectangle().fill(Color.white.opacity(0.4)).frame(height: 33)
        }
        .frame(width: 1512, height: 982, alignment: .topLeading)
    }
}
