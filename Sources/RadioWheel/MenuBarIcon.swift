import AppKit

/// The menu-bar icon: chunky headphones with a thick band and block ear cups.
/// It's a template image, so macOS draws it black on a light menu bar and white on a dark one.
enum MenuBarIcon {
    /// The glyph is drawn in a 100 × 110 box, y up.
    private static let glyph = NSSize(width: 100, height: 110)

    static func image(height: CGFloat = 15) -> NSImage {
        let width = (glyph.width * height / glyph.height).rounded(.up)
        let image = NSImage(size: NSSize(width: width + 2, height: 18), flipped: false) { rect in
            draw(in: NSRect(x: (rect.width - width) / 2, y: (rect.height - height) / 2, width: width, height: height),
                 color: .black)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Radio Wheel"
        return image
    }

    /// Draws the glyph scaled to fit `rect`'s height, centred horizontally.
    static func draw(in rect: NSRect, color: NSColor) {
        let scale = rect.height / glyph.height
        var transform = AffineTransform(scale: scale)
        transform.append(AffineTransform(translationByX: rect.midX - glyph.width * scale / 2, byY: rect.minY))
        color.setFill()
        for part in parts() {
            part.transform(using: transform)
            part.fill()
        }
    }

    /// Filled one at a time so overlaps never cancel out.
    private static func parts() -> [NSBezierPath] {
        // Headband: half a ring, outer radius 50 and 16 thick.
        let band = NSBezierPath()
        band.move(to: NSPoint(x: 100, y: 60))
        band.appendArc(withCenter: NSPoint(x: 50, y: 60), radius: 50, startAngle: 0, endAngle: 180)
        band.line(to: NSPoint(x: 16, y: 60))
        band.appendArc(withCenter: NSPoint(x: 50, y: 60), radius: 34, startAngle: 180, endAngle: 0, clockwise: true)
        band.close()
        return [
            band,
            // The band's ends running down into the cups.
            NSBezierPath(rect: NSRect(x: 0, y: 44, width: 16, height: 17)),
            NSBezierPath(rect: NSRect(x: 84, y: 44, width: 16, height: 17)),
            // Ear cups, flush with the outside of the band.
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 30, height: 49), xRadius: 6, yRadius: 6),
            NSBezierPath(roundedRect: NSRect(x: 70, y: 0, width: 30, height: 49), xRadius: 6, yRadius: 6),
        ]
    }
}
