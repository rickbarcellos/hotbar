import AppKit
import HotbarCore

/// One item's name for its label, and its icon rasterized at one backing scale: plain, and 20% darker for mouse-down.
nonisolated struct ShelfIcon: Sendable {
    let name: String
    let plain: CGImage
    let pressed: CGImage

    /// Reads and rasterizes every icon off the main actor, so `show()` never decodes an image.
    @concurrent
    static func render(_ apps: [AppRef], scale: CGFloat) async -> [ShelfIcon?] {
        let pixels = Int((ShelfLayout.icon * scale).rounded())
        return apps.map { render($0, pixels: pixels) }
    }

    private static func render(_ app: AppRef, pixels: Int) -> ShelfIcon? {
        let image = NSWorkspace.shared.icon(forFile: app.path)
        guard let plain = draw(pixels: pixels, { context, rect in
                  NSGraphicsContext.saveGraphicsState()
                  NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                  image.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
                  NSGraphicsContext.restoreGraphicsState()
              }),
              let pressed = draw(pixels: pixels, { context, rect in
                  context.draw(plain, in: rect)
                  context.setBlendMode(.sourceAtop)
                  context.setFillColor(CGColor(gray: 0, alpha: 0.2))
                  context.fill(rect)
              })
        else { return nil }
        return ShelfIcon(name: FileManager.default.displayName(atPath: app.path), plain: plain, pressed: pressed)
    }

    private static func draw(pixels: Int, _ body: (CGContext, CGRect) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        body(context, CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return context.makeImage()
    }
}
