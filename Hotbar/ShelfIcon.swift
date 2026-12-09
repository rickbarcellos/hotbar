import AppKit
import HotbarCore

/// One item's name for its label, and its icon rasterized at one backing scale: plain, 20% darker for mouse-down, and
/// grey at 35% for an app that isn't on disk (Paper 16).
nonisolated struct ShelfIcon: Sendable {
    let name: String
    let plain: CGImage
    let pressed: CGImage
    let dimmed: CGImage

    /// Reads and rasterizes every icon off the main actor, so `show()` never decodes an image. An app that isn't on disk
    /// gets the generic app icon.
    @concurrent
    static func render(_ apps: [AppRef], scale: CGFloat) async -> [ShelfIcon?] {
        let pixels = Int((ShelfLayout.icon * scale).rounded())
        return apps.map { render($0, pixels: pixels) }
    }

    /// Follows a symlink first (macOS 27's /Applications/Safari.app is one), so the icon carries no alias arrow.
    private static func render(_ app: AppRef, pixels: Int) -> ShelfIcon? {
        let path = URL(fileURLWithPath: app.path).resolvingSymlinksInPath().path
        let image = FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : NSWorkspace.shared.icon(for: .applicationBundle)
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
              }),
              let grey = draw(pixels: pixels, { context, rect in
                  context.draw(plain, in: rect)
                  context.setBlendMode(.saturation)
                  context.setFillColor(CGColor(gray: 0.5, alpha: 1))
                  context.fill(rect)
                  context.setBlendMode(.destinationIn)
                  context.draw(plain, in: rect)
              }),
              let dimmed = draw(pixels: pixels, { context, rect in
                  context.setAlpha(0.35)
                  context.draw(grey, in: rect)
              })
        else { return nil }
        let name = FileManager.default.displayName(atPath: path)
        return ShelfIcon(name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, plain: plain, pressed: pressed, dimmed: dimmed)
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

/// Which apps aren't on disk, and what the popover offers for each (DESIGN.md, Missing app). Off the main actor: a stat
/// per app, and a LaunchServices lookup only for the missing ones.
nonisolated enum Presence {
    @concurrent
    static func check(_ apps: [AppRef]) async -> [String: Relink] {
        var missing: [String: Relink] = [:]
        for app in apps where missing[app.path] == nil && !FileManager.default.fileExists(atPath: app.path) {
            missing[app.path] = relink(app)
        }
        return missing
    }

    static func relink(_ app: AppRef) -> Relink {
        let copies = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.bundleID)
            .map(\.path).filter { FileManager.default.fileExists(atPath: $0) }
        return Relink(missing: app, copies: copies)
    }
}
