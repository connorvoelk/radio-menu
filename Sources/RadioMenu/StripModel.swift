import SwiftUI

/// UI state for the top strip.
final class StripModel: ObservableObject {
    @Published var isVisible = false
    /// Sticky = opened by a tap or the menu; stays up until Return/Esc/click outside.
    @Published var sticky = false
    @Published var sourceIndex = 0
    /// Unwrapped, so scrolling past the end animates onward instead of rewinding.
    @Published var position = 0
    /// Last position per tab.
    var remembered: [String: Int] = [:]

    static func wrap(_ i: Int, _ n: Int) -> Int { n == 0 ? 0 : ((i % n) + n) % n }

    func jump(source: Int, position p: Int) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            sourceIndex = source
            position = p
        }
    }
}
