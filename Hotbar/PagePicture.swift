import AppKit
import HotbarCore

/// A page as a picture to paste into a post: its apps with their names, on the front card of the logo in the page's
/// color. Only what's passed in is drawn, never the screen.
nonisolated struct PagePicture: Sendable {
    struct App: Sendable {
        let name: String
        let path: String
    }

    let title: String
    let colorway: Colorway
    let apps: [App]

    private static let scale: CGFloat = 4

    /// What Save… suggests. A slash or colon would name a folder.
    var fileName: String { String(title.map { "/:".contains($0) ? "-" : $0 }.prefix(60)) + ".png" }

    /// Leaves out apps that aren't on disk. Nil when none are left.
    @concurrent
    func png() async -> Data? {
        let icons = apps.compactMap { app -> (name: String, image: NSImage)? in
            let path = URL(fileURLWithPath: app.path).resolvingSymlinksInPath().path
            return FileManager.default.fileExists(atPath: path) ? (app.name, NSWorkspace.shared.icon(forFile: path)) : nil
        }
        guard !icons.isEmpty else { return nil }
        let layout = PagePictureLayout(apps: icons.map(\.name)) { TextStyle(size: $1, weight: .medium).width($0) }
        let size = CGSize(width: PagePictureLayout.width, height: layout.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width * Self.scale), height: Int((size.height * Self.scale).rounded()),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: Self.scale, y: -Self.scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(icons.map(\.image), layout: layout, size: size, in: context)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { return nil }
        let picture = NSBitmapImageRep(cgImage: image)
        picture.size = size
        return picture.representation(using: .png, properties: [:])
    }

    private func draw(_ icons: [NSImage], layout: PagePictureLayout, size: CGSize, in context: CGContext) {
        let palette = IconColorway.palette(colorway)
        palette.tile.setFill()
        CGRect(origin: .zero, size: size).fill()
        for (index, color) in palette.cards.enumerated().reversed() {
            context.saveGState()
            context.translateBy(x: layout.card.minX, y: layout.card.maxY)
            context.rotate(by: CGFloat(index) * layout.fan * .pi / 180)
            context.translateBy(x: -layout.card.minX, y: -layout.card.maxY)
            let path = NSBezierPath(roundedRect: layout.card, xRadius: 30, yRadius: 30)
            path.lineWidth = 3.5
            color.setFill()
            path.fill()
            palette.tile.setStroke()
            path.stroke()
            context.restoreGState()
        }

        let ink = Self.ink(on: palette.cards[0])
        let heading = TextStyle(size: layout.titleSize, weight: .bold, tracking: -0.025)
        for line in PagePictureLayout.lines(title, limit: 1, fits: { heading.width($0) <= layout.titleWidth }) {
            heading.draw(line, at: layout.titleBaseline, color: ink, in: context)
        }
        let label = TextStyle(size: layout.nameSize, weight: .medium)
        for (index, icon) in icons.enumerated() {
            icon.draw(in: layout.icons[index], from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                           hints: [.interpolation: NSImageInterpolation.high.rawValue])
            for (line, text) in layout.names[index].enumerated() {
                label.draw(text, at: layout.nameBaseline(index, line: line), centered: true, color: ink, in: context)
            }
        }

        IconColorway.draw(colorway, in: layout.mark)
        TextStyle(size: PagePictureLayout.addressSize, weight: .semibold, tracking: -0.01)
            .draw("gethotbar.app", at: layout.addressBaseline, color: Self.ink(on: palette.tile).withAlphaComponent(0.8), in: context)
    }

    private static func ink(on color: NSColor) -> NSColor {
        let luminance = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
        return luminance > 0.5 ? NSColor(srgbRed: 18 / 255, green: 18 / 255, blue: 20 / 255, alpha: 1) : .white
    }
}

/// One line of the system font, placed by its baseline. `tracking` is a share of the size.
private nonisolated struct TextStyle {
    let size: CGFloat
    let weight: NSFont.Weight
    var tracking: CGFloat = 0

    func width(_ text: String) -> CGFloat { CTLineGetTypographicBounds(line(text), nil, nil, nil) }

    func draw(_ text: String, at baseline: CGPoint, centered: Bool = false, color: NSColor, in context: CGContext) {
        let line = line(text)
        context.setFillColor(color.cgColor)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let start = centered ? baseline.x - CTLineGetTypographicBounds(line, nil, nil, nil) / 2 : baseline.x
        context.textPosition = CGPoint(x: start, y: baseline.y)
        CTLineDraw(line, context)
    }

    private func line(_ text: String) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            NSAttributedString.Key(kCTTrackingAttributeName as String): size * tracking,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
    }
}
