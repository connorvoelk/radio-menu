import AppKit
import SwiftUI

setvbuf(stdout, nil, _IOLBF, 0)

let args = CommandLine.arguments

// `RadioMenu --snapshot out.png [--tab N] [--position N] [--off] [--covers]` renders the strip over a fake desktop and exits.
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    let position = args.firstIndex(of: "--position").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 0
    let tab = args.firstIndex(of: "--tab").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 0
    // Fetch covers off the main thread, then render on it, the same way the app draws.
    var covers: [String: NSImage] = [:]
    if args.contains("--covers") {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            covers = await fetchCovers(GTAStations.all)
            covers.merge(await LiveStations.logos(for: LiveStations.defaults)) { a, _ in a }
            done.signal()
        }
        done.wait()
    }
    MainActor.assumeIsolated {
        renderSnapshot(to: args[i + 1], tab: tab, position: position, playing: !args.contains("--off"), covers: covers)
    }
    exit(0)
}

// `RadioMenu --logo-sheet out.png` draws every built-in and suggested station's tile, to check the logos.
if let i = args.firstIndex(of: "--logo-sheet"), i + 1 < args.count {
    let entries = LiveStations.defaults + LiveStations.suggestions.map(\.entry)
    var logos: [String: NSImage] = [:]
    let done = DispatchSemaphore(value: 0)
    Task.detached { logos = await LiveStations.logos(for: entries); done.signal() }
    done.wait()
    let cols = 7, cell = 150, label = 22
    let rows = (entries.count + cols - 1) / cols, w = cols * cell, h = rows * (cell + label)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(white: 0.12, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    for (n, e) in entries.enumerated() {
        let x = CGFloat(n % cols * cell), y = CGFloat(h - (n / cols + 1) * (cell + label) + label)
        let box = NSRect(x: x + 8, y: y + 4, width: CGFloat(cell - 16), height: CGFloat(cell - 16))
        let id = LiveStations.streamURL(e).map(LiveStations.id(for:)) ?? ""
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).addClip()
        if let logo = logos[id] { logo.draw(in: box) } else { NSColor.systemRed.setFill(); box.fill() }
        NSGraphicsContext.restoreGraphicsState()
        (e.name as NSString).draw(at: NSPoint(x: x + 10, y: y - 19), withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white])
        if logos[id] == nil { print("no logo: \(e.name)") }
    }
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}

// `RadioMenu --icon-preview out.png` shows the menu-bar icon (actual size and 8×) on light and dark, and the app icon.
if let i = args.firstIndex(of: "--icon-preview"), i + 1 < args.count {
    let size = NSSize(width: 1000, height: 300)
    let menuIcon = MenuBarIcon.image()
    let preview = NSImage(size: size, flipped: false) { _ in
        for (x, bg, fg) in [(0.0, NSColor(white: 0.93, alpha: 1), NSColor.black), (300.0, NSColor(white: 0.13, alpha: 1), NSColor.white)] {
            bg.setFill()
            NSRect(x: x, y: 0, width: 300, height: 300).fill()
            // 8× enlargement of the template, tinted like the menu bar would.
            let big = NSImage(size: NSSize(width: 18 * 8, height: 18 * 8), flipped: false) { r in
                menuIcon.draw(in: r)
                fg.set()
                r.fill(using: .sourceAtop)
                return true
            }
            big.draw(in: NSRect(x: x + 78, y: 110, width: 144, height: 144))
            let small = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
                menuIcon.draw(in: r)
                fg.set()
                r.fill(using: .sourceAtop)
                return true
            }
            small.draw(in: NSRect(x: x + 141, y: 40, width: 18, height: 18))
        }
        NSColor(white: 0.6, alpha: 1).setFill()
        NSRect(x: 600, y: 0, width: 400, height: 300).fill()
        AppIcon.draw(in: NSRect(x: 650, y: 0, width: 300, height: 300))
        return true
    }
    if let cg = preview.cgImage(forProposedRect: nil, context: nil, hints: nil),
       let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: args[i + 1]))
        print("wrote \(args[i + 1])")
    }
    exit(0)
}

// `RadioMenu --icon-composer AppIcon.icon` writes the app icon as an Icon Composer document (for macOS 26
// and later; build.sh compiles it with actool).
if let i = args.firstIndex(of: "--icon-composer"), i + 1 < args.count {
    do {
        try AppIcon.writeIconComposer(to: URL(fileURLWithPath: args[i + 1]))
    } catch {
        print("couldn't write the icon: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

// `RadioMenu --iconset AppIcon.iconset [--png icon.png]` writes the app icon (build.sh turns it into an .icns).
if let i = args.firstIndex(of: "--iconset"), i + 1 < args.count {
    do {
        try AppIcon.writeIconset(to: URL(fileURLWithPath: args[i + 1]))
        if let j = args.firstIndex(of: "--png"), j + 1 < args.count {
            try AppIcon.png(pixels: 1024)?.write(to: URL(fileURLWithPath: args[j + 1]))
        }
    } catch {
        print("couldn't write the icon: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

// `RadioMenu --test-callback` waits for one Spotify sign-in callback on 127.0.0.1 and prints it.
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
func renderSnapshot(to path: String, tab: Int, position: Int, playing: Bool, covers: [String: NSImage]) {
    let model = StripModel()
    model.jump(source: tab, position: position)
    model.isVisible = true
    let library = SourceLibrary()
    library.sources = [
        .init(id: "leonida", title: "LEONIDA RADIO", channels: GTAStations.all),
        .init(id: "spotify", title: "SPOTIFY", channels: []),
        .init(id: "radio", title: "RADIO", channels: LiveStations.channels(from: LiveStations.defaults)),
    ]
    if CommandLine.arguments.contains("--one-source") { // the strip with a single source turned on
        library.sources = [library.sources[tab]]
        model.jump(source: 0, position: position)
    }
    library.artwork = covers
    let player = Player()
    if playing, library.sources.indices.contains(tab), !library.sources[tab].channels.isEmpty {
        let channels = library.sources[tab].channels
        player.preview(channels[StripModel.wrap(position, channels.count)])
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
