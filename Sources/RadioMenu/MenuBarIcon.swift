import AppKit
import SwiftUI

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
        color.setFill()
        for part in paths(in: rect) { part.fill() }
    }

    /// The glyph's parts, scaled to fit `rect`'s height and centred horizontally.
    static func paths(in rect: NSRect) -> [NSBezierPath] {
        let scale = rect.height / glyph.height
        var transform = AffineTransform(scale: scale)
        transform.append(AffineTransform(translationByX: rect.midX - glyph.width * scale / 2, byY: rect.minY))
        return parts().map { part in
            part.transform(using: transform)
            return part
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
    // Off-white with a little warmth, and two dark greys, as in the game's icon (and docs/icon.png).
    static let background = NSColor(srgbRed: 0.93, green: 0.92, blue: 0.91, alpha: 1)
    static let border = NSColor(srgbRed: 0.25, green: 0.25, blue: 0.26, alpha: 1)
    static let headphones = NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1)
    // On Apple's 1024-point icon grid: an 824-point square, its border, and the headphones.
    private static let square: CGFloat = 824, borderWidth: CGFloat = 46
    private static let glyphHeight: CGFloat = 430, glyphDrop: CGFloat = 6

    static func image(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            draw(in: rect)
            return true
        }
    }

    /// PNG at an exact pixel size, for the .icns.
    static func png(pixels: Int) -> Data? {
        // Drawn in sRGB, so the colors come out exactly as written above (not shifted to this Mac's display).
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        guard let image = cg.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Laid out on Apple's 1024-point icon grid (an 824-point rounded square, room for its shadow).
    static func draw(in rect: NSRect) {
        let k = rect.width / 1024
        let margin = (1024 - Self.square) / 2 * k
        let square = NSRect(x: rect.minX + margin, y: rect.minY + margin, width: Self.square * k, height: Self.square * k)
        let radius = 185 * k
        let shape = NSBezierPath(roundedRect: square, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = 18 * k
        shadow.shadowOffset = NSSize(width: 0, height: -10 * k)
        shadow.set()
        background.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        let line = borderWidth * k
        let ring = NSBezierPath(roundedRect: square.insetBy(dx: line / 2, dy: line / 2),
                                xRadius: radius - line / 2, yRadius: radius - line / 2)
        ring.lineWidth = line
        border.setStroke()
        ring.stroke()

        MenuBarIcon.draw(in: glyphRect(in: square, k: k), color: headphones)
    }

    private static func glyphRect(in square: NSRect, k: CGFloat) -> NSRect {
        let h = glyphHeight * k
        return NSRect(x: square.minX, y: square.midY - h / 2 - glyphDrop * k, width: square.width, height: h)
    }

    // MARK: Icon Composer

    /// macOS 26 and later draw every app icon in their own rounded shape, and in the dark icon style
    /// repaint an ordinary .icns dark. So build.sh also compiles this Icon Composer version of the same
    /// icon (with actool): its background stays light in every style, and its border's inner edge follows
    /// the system's shape, so the border is even all the way round.
    ///
    /// The system shape, measured from macOS's own rendering of an icon: a rounded square with Apple's
    /// continuous corners, filling the 1024-point canvas, corner radius 0.26 of its width.
    static func writeIconComposer(to document: URL) throws {
        let canvas: CGFloat = 1024
        let k = canvas / square // the canvas is the square itself, edge to edge
        let assets = document.appendingPathComponent("Assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

        // Border: everything outside the system shape inset by the border width (the system clips the rest).
        let outer = RoundedRectangle(cornerRadius: 0.26 * canvas, style: .continuous)
            .path(in: CGRect(x: 0, y: 0, width: canvas, height: canvas)).cgPath
        let inner = inset(outer, by: borderWidth * k, around: CGPoint(x: canvas / 2, y: canvas / 2))
        let ring = "M-16 -16H1040V1040H-16Z" + "M" + inner.map { String(format: "%.2f %.2f", $0.x, $0.y) }.joined(separator: "L") + "Z"
        try svg("<path fill-rule=\"evenodd\" fill=\"\(hex(border))\" d=\"\(ring)\"/>")
            .write(to: assets.appendingPathComponent("border.svg"), atomically: true, encoding: .utf8)

        // Headphones, where AppIcon.draw puts them (SVG's y runs down). One path per part, so overlaps
        // never cancel out.
        let glyph = MenuBarIcon.paths(in: glyphRect(in: NSRect(x: 0, y: 0, width: canvas, height: canvas), k: k))
            .map { "<path fill=\"\(hex(headphones))\" d=\"\(svgPathData($0.cgPath, height: canvas))\"/>" }.joined()
        try svg(glyph).write(to: assets.appendingPathComponent("headphones.svg"), atomically: true, encoding: .utf8)

        // The same colors in the default and dark styles, and no glass, highlights or shadows.
        // macOS dims an icon's background a little in the dark style (by about 2.5%, measured), so its
        // dark-style background is that much lighter, to come out as the same color.
        func fill(_ color: NSColor, darkStyleBoost: CGFloat = 1) -> String {
            func solid(_ boost: CGFloat) -> String {
                let c = color.usingColorSpace(.sRGB)!
                return String(format: "{ \"solid\" : \"srgb:%.5f,%.5f,%.5f,1.00000\" }", min(1, c.redComponent * boost),
                              min(1, c.greenComponent * boost), min(1, c.blueComponent * boost))
            }
            return "[ { \"value\" : \(solid(1)) }, { \"appearance\" : \"dark\", \"value\" : \(solid(darkStyleBoost)) } ]"
        }
        func layer(_ name: String, _ color: NSColor) -> String {
            "{ \"fill-specializations\" : \(fill(color)), \"glass\" : false, \"image-name\" : \"\(name).svg\", \"name\" : \"\(name)\" }"
        }
        let json = """
        {
          "fill-specializations" : \(fill(background, darkStyleBoost: 1.025)),
          "groups" : [
            {
              "layers" : [ \(layer("headphones", headphones)), \(layer("border", border)) ],
              "shadow" : { "kind" : "none", "opacity" : 0 },
              "specular" : false,
              "translucency" : { "enabled" : false, "value" : 0 }
            }
          ],
          "supported-platforms" : { "squares" : "shared" }
        }

        """
        try json.write(to: document.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
    }

    private static func svg(_ body: String) -> String {
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"0 0 1024 1024\">\(body)</svg>\n"
    }

    private static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB)!
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    /// A convex shape moved inward by `distance` everywhere along its edge (as a fine polygon).
    private static func inset(_ path: CGPath, by distance: CGFloat, around center: CGPoint) -> [CGPoint] {
        var points: [CGPoint] = []
        path.flattened(threshold: 0.05).applyWithBlock { element in
            let e = element.pointee
            if e.type == .moveToPoint || e.type == .addLineToPoint { points.append(e.points[0]) }
        }
        // Drop repeats, so every point has a direction to its neighbours.
        points = points.enumerated().filter { i, p in i == 0 || hypot(p.x - points[i - 1].x, p.y - points[i - 1].y) > 0.01 }.map(\.1)
        if let first = points.first, let last = points.last, hypot(first.x - last.x, first.y - last.y) < 0.01 { points.removeLast() }
        let n = points.count
        return points.indices.map { i in
            let a = points[(i + n - 1) % n], b = points[(i + 1) % n], p = points[i]
            var normal = CGPoint(x: -(b.y - a.y), y: b.x - a.x)
            let length = hypot(normal.x, normal.y)
            normal = CGPoint(x: normal.x / length, y: normal.y / length)
            if normal.x * (center.x - p.x) + normal.y * (center.y - p.y) < 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
            return CGPoint(x: p.x + normal.x * distance, y: p.y + normal.y * distance)
        }
    }

    /// SVG path data for a path drawn with y up in a canvas `height` tall.
    private static func svgPathData(_ path: CGPath, height: CGFloat) -> String {
        var d = ""
        func pt(_ p: CGPoint) -> String { String(format: "%.2f %.2f", p.x, height - p.y) }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint: d += "M" + pt(e.points[0])
            case .addLineToPoint: d += "L" + pt(e.points[0])
            case .addQuadCurveToPoint: d += "Q" + pt(e.points[0]) + " " + pt(e.points[1])
            case .addCurveToPoint: d += "C" + pt(e.points[0]) + " " + pt(e.points[1]) + " " + pt(e.points[2])
            case .closeSubpath: d += "Z"
            @unknown default: break
            }
        }
        return d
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
