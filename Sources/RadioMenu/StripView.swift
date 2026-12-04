import SwiftUI

/// The overlay: a row of station tiles across the top of the screen over a dark blur,
/// with source tabs on the left, a turn-on/off prompt on the right, and the
/// station / song / artist underneath.
struct StripView: View {
    @ObservedObject var model: StripModel
    @ObservedObject var library: SourceLibrary
    @ObservedObject var player: Player
    var topInset: CGFloat
    var previousKey: String
    var nextKey: String
    var toggleKey: String = "↩"
    var shuffleKey: String = "S"
    var onTapTile: (Int) -> Void = { _ in }
    var onTapOutside: () -> Void = {}

    static let tile: CGFloat = 86
    static let bigTile: CGFloat = 100
    static let gap: CGFloat = 12
    /// Height of the dark band below the menu bar; the blur fades out across its lower half.
    static let bandHeight: CGFloat = 330
    private static let rowWidth = bigTile + 4 * tile + 4 * gap
    private static let sideWidth: CGFloat = 210

    private var source: SourceLibrary.Source? {
        library.sources.indices.contains(model.sourceIndex) ? library.sources[model.sourceIndex] : nil
    }
    private var channels: [Channel] { source?.channels ?? [] }
    private var selected: Channel? {
        channels.isEmpty ? nil : channels[StripModel.wrap(model.position, channels.count)]
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Invisible catcher: while open, clicks anywhere below the band close the strip.
            Color.black.opacity(0.01)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTapOutside)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.82), location: 0),
                .init(color: .black.opacity(0.7), location: 0.4),
                .init(color: .black.opacity(0.42), location: 0.66),
                .init(color: .black.opacity(0.12), location: 0.86),
                .init(color: .black.opacity(0), location: 1),
            ], startPoint: .top, endPoint: .bottom)
                .frame(height: topInset + Self.bandHeight)
                .contentShape(Rectangle())
                .onTapGesture {}
            content
                .padding(.top, topInset + 28)
                .offset(y: model.isVisible ? 0 : -40)
                .opacity(model.isVisible ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: model.isVisible)
        .animation(.spring(response: 0.26, dampingFraction: 0.86), value: model.position)
    }

    private var content: some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                SourceTabs(titles: library.sources.map(\.title), active: model.sourceIndex)
                    .frame(width: Self.sideWidth, alignment: .trailing)
                // The tiles and their arrows fade in after a tab change; everything else changes at once.
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .opacity(channels.count > 1 ? 0.9 : 0.2)
                    .opacity(model.rowOpacity)
                tileRow
                    .frame(width: Self.rowWidth, height: Self.bigTile + 8)
                    .opacity(model.rowOpacity)
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .opacity(channels.count > 1 ? 0.9 : 0.2)
                    .opacity(model.rowOpacity)
                actionPrompt
                    .frame(width: Self.sideWidth, alignment: .leading)
            }
            positionBar
            info
                .frame(width: 560, height: 72, alignment: .top)
        }
        .shadow(color: .black.opacity(0.45), radius: 6)
    }

    // MARK: Tiles

    @ViewBuilder private var tileRow: some View {
        if channels.isEmpty {
            Text(source?.status ?? "NOTHING HERE YET")
                .font(.system(size: 14, weight: .bold).width(.condensed))
                .tracking(1)
                .multilineTextAlignment(.center)
                .opacity(0.75)
        } else {
            let n = channels.count
            let visible = Self.visibleRange(count: n)
            ZStack {
                ForEach(Array((model.position - 3)...(model.position + 3)), id: \.self) { v in
                    let k = v - model.position
                    let channel = channels[StripModel.wrap(v, n)]
                    TileView(channel: channel,
                             art: library.artwork[channel.id],
                             selected: k == 0,
                             onAir: channel == player.current)
                        .offset(x: Self.x(for: k))
                        .opacity(visible.contains(k) ? 1 : 0)
                        .zIndex(k == 0 ? 1 : 0)
                        .onTapGesture { onTapTile(v) }
                        .allowsHitTesting(visible.contains(k))
                }
            }
            .id(source?.id)
        }
    }

    /// Five tiles when there are enough; fewer without repeating any when the list is short.
    static func visibleRange(count n: Int) -> ClosedRange<Int> {
        n >= 5 ? -2...2 : -((n - 1) / 2)...(n / 2)
    }

    static func x(for k: Int) -> CGFloat {
        guard k != 0 else { return 0 }
        let d = bigTile / 2 + gap + tile / 2 + CGFloat(abs(k) - 1) * (tile + gap)
        return k > 0 ? d : -d
    }

    // MARK: Pieces

    /// Return toggles the selected station; the shuffle key toggles shuffle (Spotify stations only).
    private var actionPrompt: some View {
        let onAir = selected != nil && selected == player.current
        let canShuffle: Bool = {
            if case .spotify = selected?.target { return true }
            return false
        }()
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                KeyCap(text: toggleKey)
                Text(onAir ? "TURN OFF" : "TURN ON")
            }
            HStack(spacing: 8) {
                KeyCap(text: shuffleKey)
                Image(systemName: "shuffle")
                    .font(.system(size: 12, weight: .heavy))
                Text(player.shuffle ? "SHUFFLE ON" : "SHUFFLE OFF")
            }
            .opacity(canShuffle ? (player.shuffle ? 1 : 0.6) : 0.3)
        }
        .font(.system(size: 15, weight: .bold).width(.condensed))
    }

    private var positionBar: some View {
        let n = max(channels.count, 1)
        let track: CGFloat = 170
        let segment = max(10, track / CGFloat(n))
        let i = CGFloat(StripModel.wrap(model.position, n))
        let x = n > 1 ? i / CGFloat(n - 1) * (track - segment) : 0
        return HStack(spacing: 10) {
            KeyCap(text: previousKey)
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: track, height: 2)
                Rectangle().fill(Color.white).frame(width: segment, height: 4).offset(x: x)
            }
            .frame(width: track, alignment: .leading)
            KeyCap(text: nextKey)
        }
        .opacity(channels.isEmpty ? 0.3 : 1)
    }

    private var info: some View {
        VStack(spacing: 3) {
            if let ch = selected {
                Text(ch.name.uppercased())
                    .font(.system(size: 24, weight: .bold).width(.condensed))
                    .lineLimit(1)
                Group {
                    if ch == player.current {
                        if player.buffering {
                            Text("TUNING…")
                        } else {
                            Text((player.songTitle ?? "ON AIR").uppercased())
                            if let artist = player.songArtist, !artist.isEmpty {
                                Text(artist.uppercased())
                            }
                        }
                    } else if player.current == nil {
                        Text("OFF")
                    } else {
                        Text(ch.detail.uppercased()).opacity(0.65)
                    }
                }
                .font(.system(size: 15, weight: .semibold).width(.condensed))
                .lineLimit(1)
            }
        }
    }
}

// MARK: - Components

struct TileView: View {
    let channel: Channel
    let art: NSImage?
    let selected: Bool
    let onAir: Bool

    var body: some View {
        let size = selected ? StripView.bigTile : StripView.tile
        ZStack {
            if let art {
                Image(nsImage: art).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                TileArt(channel: channel)
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .brightness(selected ? 0 : -0.22)
        .overlay(Rectangle().strokeBorder(Color.white, lineWidth: 3).opacity(selected ? 1 : 0))
        .overlay(alignment: .topTrailing) {
            if onAir {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 9, weight: .bold))
                    .padding(4)
                    .background(Color.black.opacity(0.7))
                    .padding(selected ? 6 : 3)
            }
        }
        .shadow(color: .black.opacity(0.55), radius: selected ? 14 : 5, y: 4)
        .contentShape(Rectangle())
    }
}

/// Generated cover for things without artwork (the built-in stations, uncovered playlists).
struct TileArt: View {
    let channel: Channel

    var body: some View {
        ZStack {
            LinearGradient(colors: channel.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.28), .clear],
                           center: UnitPoint(x: 0.25, y: 0.15), startRadius: 0, endRadius: 70)
            VStack(spacing: 0) {
                Text(channel.callsign)
                    .font(.system(size: 27, weight: .black).width(.condensed))
                    .italic()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if !channel.caption.isEmpty {
                    Text(channel.caption)
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .opacity(0.85)
                }
            }
            .padding(6)
            .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
        }
        .foregroundStyle(.white)
    }
}

/// Vertical tab list joined by a rail; the active tab gets a ring with an up/down glyph (left out when there's only one).
struct SourceTabs: View {
    let titles: [String]
    let active: Int

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(titles.indices, id: \.self) { i in
                HStack(spacing: 10) {
                    Text(titles[i])
                        .font(.system(size: 13, weight: .bold).width(.condensed))
                        .tracking(0.5)
                        .opacity(i == active ? 1 : 0.5)
                    if titles.count > 1 { // with one source there's nothing to switch to
                        ZStack {
                            if i == active {
                                Circle().fill(Color.black.opacity(0.75))
                                Circle().stroke(Color.white, lineWidth: 1.5)
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.system(size: 8, weight: .heavy))
                            } else {
                                Circle().fill(Color.white).frame(width: 6, height: 6)
                            }
                        }
                        .frame(width: 20, height: 20)
                        .frame(width: 22, height: 22)
                    }
                }
            }
        }
        .background(alignment: .trailing) {
            if titles.count > 1 {
                Rectangle()
                    .fill(Color.white.opacity(0.8))
                    .frame(width: 1.5)
                    .padding(.vertical, 11)
                    .padding(.trailing, 10.25)
            }
        }
    }
}

struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .heavy))
            .foregroundStyle(.black)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 18)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.white))
    }
}
