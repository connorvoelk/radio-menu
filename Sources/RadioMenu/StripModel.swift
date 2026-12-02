import SwiftUI

/// UI state for the top strip.
final class StripModel: ObservableObject {
    @Published var isVisible = false
    /// Sticky = opened by a tap or the menu; stays up until Return/Esc/click outside.
    @Published var sticky = false
    @Published var sourceIndex = 0
    /// Unwrapped, so scrolling past the end animates onward instead of rewinding.
    @Published var position = 0
    /// How much of the tile row shows. Changing tab hides it at once, then fades the new tiles in.
    @Published var rowOpacity = 1.0
    /// Last position per tab.
    var remembered: [String: Int] = [:]
    private var pendingFade: DispatchWorkItem?

    // Changing section in GTA VI's radio, measured frame by frame from gameplay footage: the section
    // marker jumps, the old tiles vanish in a single frame, the row stays empty for about a tenth of
    // a second, then the new tiles fade in place: half-way in under 0.1 s, settled by about 0.4 s.
    static let fadeDelay = 0.1
    static let fadeIn = Animation.timingCurve(0.33, 1, 0.68, 1, duration: 0.4) // ease-out cubic

    static func wrap(_ i: Int, _ n: Int) -> Int { n == 0 ? 0 : ((i % n) + n) % n }

    /// Moves straight to a tab and tile, without animating (when the strip opens).
    func jump(source: Int, position p: Int) {
        pendingFade?.cancel()
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            sourceIndex = source
            position = p
            rowOpacity = 1
        }
    }

    /// Changes tab the way GTA VI's radio changes section (see above).
    func switchTab(to source: Int, position p: Int) {
        pendingFade?.cancel()
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            sourceIndex = source
            position = p
            rowOpacity = 0
        }
        // A later run of the main loop, so SwiftUI draws the empty row before the fade starts.
        let fade = DispatchWorkItem { [weak self] in
            withAnimation(Self.fadeIn) { self?.rowOpacity = 1 }
        }
        pendingFade = fade
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fadeDelay, execute: fade)
    }
}
