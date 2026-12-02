import AppKit

/// The headphones from the game's radio icon: a thick band and block ear cups, inside a
/// rounded square. The menu-bar version is a template image, so macOS draws it black on a
/// light menu bar and white on a dark one.
enum MenuBarIcon {
    /// The glyph is drawn in a 100 × 110 box, y up.
    private static let glyph = NSSize(width: 100, height: 110)

    static func image() -> NSImage {
        let box: CGFloat = 16, line: CGFloat = 1.5
        let image = NSImage(size: NSSize(width: box + 2, height: 18), flipped: false) { rect in
            let frame = NSRect(x: (rect.width - box) / 2, y: (rect.height - box) / 2, width: box, height: box)
            let border = NSBezierPath(roundedRect: frame.insetBy(dx: line / 2, dy: line / 2), xRadius: 4, yRadius: 4)
            border.lineWidth = line
            NSColor.black.setStroke()
            border.stroke()
            let h: CGFloat = 9
            draw(in: NSRect(x: frame.minX, y: frame.midY - h / 2, width: box, height: h), color: .black)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Radio Menu"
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

/// The app icon: dark headphones on a light rounded square with a dark border, like the game's.
enum AppIcon {
    static func image(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            draw(in: rect)
            return true
        }
    }

    /// PNG at an exact pixel size, for the .icns.
    static func png(pixels: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Laid out on Apple's 1024-point icon grid (an 824-point rounded square, room for its shadow).
    static func draw(in rect: NSRect) {
        let k = rect.width / 1024
        let square = NSRect(x: rect.minX + 100 * k, y: rect.minY + 100 * k, width: 824 * k, height: 824 * k)
        let radius = 185 * k
        let shape = NSBezierPath(roundedRect: square, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = 18 * k
        shadow.shadowOffset = NSSize(width: 0, height: -10 * k)
        shadow.set()
        NSColor(srgbRed: 0.93, green: 0.92, blue: 0.91, alpha: 1).setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        let line = 46 * k
        let border = NSBezierPath(roundedRect: square.insetBy(dx: line / 2, dy: line / 2),
                                  xRadius: radius - line / 2, yRadius: radius - line / 2)
        border.lineWidth = line
        NSColor(srgbRed: 0.25, green: 0.25, blue: 0.26, alpha: 1).setStroke()
        border.stroke()

        let h = 430 * k
        MenuBarIcon.draw(in: NSRect(x: square.minX, y: square.midY - h / 2 - 6 * k, width: square.width, height: h),
                         color: NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1))
    }

    /// Writes an .iconset folder (for `iconutil -c icns`).
    static func writeIconset(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
                try png(pixels: points * scale)?.write(to: folder.appendingPathComponent(name))
            }
        }
    }
}
