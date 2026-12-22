import AppKit

/// The shelf's glyphs from Paper's 16 pt SVGs (1 Shelf, 4 Search, 14d, 18a), drawn once as images. Template images take
/// the button's tint; the Hotbar mark keeps its colours.
enum ShelfGlyph {
    static let search = stroked(side: 16, width: 1.5) { path in
        path.addEllipse(in: CGRect(x: 2.25, y: 2.25, width: 9.5, height: 9.5))
        path.move(to: CGPoint(x: 10.5, y: 10.5))
        path.addLine(to: CGPoint(x: 14, y: 14))
    }

    static let field = stroked(side: 16, width: 1.6) { path in
        path.addEllipse(in: CGRect(x: 2.25, y: 2.25, width: 9.5, height: 9.5))
        path.move(to: CGPoint(x: 10.5, y: 10.5))
        path.addLine(to: CGPoint(x: 14, y: 14))
    }

    static let plus = stroked(side: 16, width: 1.5) { path in
        path.move(to: CGPoint(x: 8, y: 2.5))
        path.addLine(to: CGPoint(x: 8, y: 13.5))
        path.move(to: CGPoint(x: 2.5, y: 8))
        path.addLine(to: CGPoint(x: 13.5, y: 8))
    }

    static let filter = filterGlyph(side: 16, width: 1.5)
    /// The filter token's 12 pt glyph (Paper 14d).
    static let filterSmall = filterGlyph(side: 12, width: 1.8)

    static let gear = stroked(side: 16, width: 1.3) { path in
        let points: [(CGFloat, CGFloat)] = [
            (12.90, 6.27), (14.90, 6.82), (14.90, 9.18), (12.90, 9.73), (12.69, 10.24), (13.72, 12.04), (12.04, 13.72), (10.24, 12.69),
            (9.73, 12.90), (9.18, 14.90), (6.82, 14.90), (6.27, 12.90), (5.76, 12.69), (3.96, 13.72), (2.28, 12.04), (3.31, 10.24),
            (3.10, 9.73), (1.10, 9.18), (1.10, 6.82), (3.10, 6.27), (3.31, 5.76), (2.28, 3.96), (3.96, 2.28), (5.76, 3.31),
            (6.27, 3.10), (6.82, 1.10), (9.18, 1.10), (9.73, 3.10), (10.24, 3.31), (12.04, 2.28), (13.72, 3.96), (12.69, 5.76),
        ]
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        path.addEllipse(in: CGRect(x: 5.9, y: 5.9, width: 4.2, height: 4.2))
    }

    /// An × in a box of `side` points, from Paper's 8 pt clear glyph or 12 pt dismiss glyph.
    static func cross(side: CGFloat, viewBox: CGFloat, inset: CGFloat, width: CGFloat) -> NSImage {
        stroked(side: side, viewBox: viewBox, width: width) { path in
            path.move(to: CGPoint(x: inset, y: inset))
            path.addLine(to: CGPoint(x: viewBox - inset, y: viewBox - inset))
            path.move(to: CGPoint(x: viewBox - inset, y: inset))
            path.addLine(to: CGPoint(x: inset, y: viewBox - inset))
        }
    }

    /// Star on GitHub's 12 pt star, filled.
    static let star: NSImage = draw(side: 12, viewBox: 12, template: true) { context in
        let points: [(CGFloat, CGFloat)] = [(6, 1.2), (7.4, 4.1), (10.6, 4.5), (8.25, 6.7), (8.85, 9.85), (6, 8.3), (3.15, 9.85),
                                            (3.75, 6.7), (1.4, 4.5), (4.6, 4.1)]
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(NSColor.black.cgColor)
        context.setStrokeColor(NSColor.black.cgColor)
        context.setLineWidth(0.8)
        context.setLineJoin(.round)
        context.drawPath(using: .fillStroke)
    }

    /// The ask card's 20 pt Hotbar mark (Paper aNZA): Icon 16's four cards on a dark rounded tile.
    static let mark: NSImage = draw(side: 20, viewBox: 20, template: false) { context in
        let tile = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 20, height: 20), cornerWidth: 4.5, cornerHeight: 4.5, transform: nil)
        context.saveGState()
        context.addPath(tile)
        context.clip()
        let colors = [CGColor(srgbRed: 0.114, green: 0.114, blue: 0.114, alpha: 1), CGColor(srgbRed: 0.071, green: 0.071, blue: 0.071, alpha: 1)]
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 20), options: [])
        }
        context.scaleBy(x: 0.2, y: 0.2)
        let cards: [(CGFloat, Int)] = [(0, 0x8E3CF7), (-13, 0xE0428F), (-26, 0xFF6A3D), (-40, 0xFFC94D)]
        for (degrees, hex) in cards {
            context.saveGState()
            context.translateBy(x: 31, y: 81)
            context.rotate(by: degrees * .pi / 180)
            context.translateBy(x: -31, y: -81)
            context.addPath(CGPath(roundedRect: CGRect(x: 31, y: 49, width: 58, height: 32), cornerWidth: 9, cornerHeight: 9, transform: nil))
            context.setFillColor(CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                                         blue: CGFloat(hex & 0xFF) / 255, alpha: 1))
            context.setStrokeColor(CGColor(srgbRed: 0.086, green: 0.086, blue: 0.086, alpha: 1))
            context.setLineWidth(5)
            context.drawPath(using: .fillStroke)
            context.restoreGState()
        }
        context.restoreGState()
        context.addPath(CGPath(roundedRect: CGRect(x: 0.25, y: 0.25, width: 19.5, height: 19.5), cornerWidth: 4.25, cornerHeight: 4.25, transform: nil))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
        context.setLineWidth(0.5)
        context.strokePath()
    }

    private static func filterGlyph(side: CGFloat, width: CGFloat) -> NSImage {
        stroked(side: side, viewBox: 16, width: width) { path in
            for (from, to, y) in [(2.5, 13.5, 4.5), (4.5, 11.5, 8.0), (6.5, 9.5, 11.5)] as [(CGFloat, CGFloat, CGFloat)] {
                path.move(to: CGPoint(x: from, y: y))
                path.addLine(to: CGPoint(x: to, y: y))
            }
        }
    }

    private static func stroked(side: CGFloat, viewBox: CGFloat = 16, width: CGFloat, _ build: @escaping @Sendable (CGMutablePath) -> Void) -> NSImage {
        draw(side: side, viewBox: viewBox, template: true) { context in
            let path = CGMutablePath()
            build(path)
            context.addPath(path)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
        }
    }

    /// Draws in the SVG's y-down coordinates.
    private static func draw(side: CGFloat, viewBox: CGFloat, template: Bool, _ body: @escaping @Sendable (CGContext) -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: side / viewBox, y: side / viewBox)
            body(context)
            return true
        }
        image.isTemplate = template
        return image
    }
}
