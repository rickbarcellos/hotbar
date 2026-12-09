#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

public enum DockEdge: String, Hashable, Sendable {
    case bottom, left, right
}

/// Where the shelf opens, for both the Dock click and the shortcut. `.dock(.centre)` is the recommended setting.
public enum Placement: Hashable, Sendable {
    case dock(DockAlignment)
    case screenCentre
    case free
}

/// The side of the Dock icon the shelf sits on: start is left of it on a bottom Dock and above it on a side Dock,
/// so Settings labels start Left or Top and end Right or Bottom.
public enum DockAlignment: Hashable, Sendable {
    case start, centre, end

    /// The share of the shelf's length on the start side of the icon.
    var lead: CGFloat {
        switch self {
        case .start: 1
        case .centre: 0.5
        case .end: 0
        }
    }
}

/// The Dock's own settings. Placement reads them only when the Dock auto-hides,
/// because a hidden Dock doesn't shrink the screen's visible frame.
public struct DockPreferences: Hashable, Sendable {
    public var edge: DockEdge
    public var tileSize: CGFloat

    public init(edge: DockEdge = .bottom, tileSize: CGFloat = 64) {
        self.edge = edge
        self.tileSize = tileSize
    }

    /// macOS 27's revealed Dock: the tiles plus 10 pt of padding on each side, floating 10 pt off the screen edge.
    /// A Dock too long for its screen shrinks its tiles, so this can run thick, never thin.
    var estimatedThickness: CGFloat { tileSize + 30 }
}

/// The strip along one screen edge that the Dock occupies, in AppKit screen coordinates.
public struct DockBand: Sendable {
    public static let gap: CGFloat = 8

    public let edge: DockEdge
    public let thickness: CGFloat
    public let screen: CGRect
    public let visible: CGRect

    /// The thickness is the space a Dock that doesn't auto-hide reserves in `visible`. An auto-hiding Dock reserves none,
    /// and no API reports its shown size without Accessibility access, so it comes from the Dock's preferences.
    public init(screen: CGRect, visible: CGRect, dock: DockPreferences) {
        self.screen = screen
        self.visible = visible
        let bottom = visible.minY - screen.minY
        let left = visible.minX - screen.minX
        let right = screen.maxX - visible.maxX
        if bottom > 1 {
            (edge, thickness) = (.bottom, bottom)
        } else if left > 1 {
            (edge, thickness) = (.left, left)
        } else if right > 1 {
            (edge, thickness) = (.right, right)
        } else {
            (edge, thickness) = (dock.edge, dock.estimatedThickness)
        }
    }

    public func contains(_ point: CGPoint) -> Bool {
        guard point.x >= screen.minX, point.x <= screen.maxX, point.y >= screen.minY, point.y <= screen.maxY else {
            return false
        }
        switch edge {
        case .bottom: return point.y <= screen.minY + thickness
        case .left: return point.x <= screen.minX + thickness
        case .right: return point.x >= screen.maxX - thickness
        }
    }

    /// The shelf's frame on this screen, kept `gap` inside the screen and below the menu bar.
    /// - `dock` opens `gap` clear of the band, aligned to `dockAnchor`, the last Dock click on this screen, or to the
    ///   edge's midpoint when there is none.
    /// - `screenCentre` centres on the visible frame.
    /// - `free` opens at `freeOrigin`, relative to the screen's bottom-left corner so it follows the display when the
    ///   arrangement changes, or centres like `screenCentre` before the first drag.
    /// - `strip` adds a strip of that height above the header (Paper 18a): the shelf grows upward and keeps its header,
    ///   grid and dots where they would be without it, moving down only as far as the screen needs.
    public func shelfFrame(size: CGSize, strip: CGFloat = 0, placement: Placement, dockAnchor: CGPoint?, freeOrigin: CGPoint?) -> CGRect {
        let frame = baseFrame(size: size, placement: placement, dockAnchor: dockAnchor, freeOrigin: freeOrigin)
        guard strip > 0 else { return frame }
        let height = size.height + strip
        let y = Self.clamp(frame.minY, low: screen.minY + Self.gap, high: visible.maxY - Self.gap - height)
        return CGRect(x: frame.minX, y: y.rounded(), width: size.width, height: height)
    }

    private func baseFrame(size: CGSize, placement: Placement, dockAnchor: CGPoint?, freeOrigin: CGPoint?) -> CGRect {
        let centred = CGPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        let origin: CGPoint
        switch placement {
        case let .dock(alignment):
            origin = dockOrigin(size: size, alignment: alignment, anchor: dockAnchor ?? CGPoint(x: screen.midX, y: screen.midY))
        case .screenCentre:
            origin = centred
        case .free:
            origin = freeOrigin.map { CGPoint(x: screen.minX + $0.x, y: screen.minY + $0.y) } ?? centred
        }
        let gap = Self.gap
        let x = Self.clamp(origin.x, low: screen.minX + gap, high: screen.maxX - gap - size.width)
        let y = Self.clamp(origin.y, low: screen.minY + gap, high: visible.maxY - gap - size.height)
        return CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size)
    }

    private func dockOrigin(size: CGSize, alignment: DockAlignment, anchor: CGPoint) -> CGPoint {
        let gap = Self.gap
        let top = anchor.y + alignment.lead * size.height
        switch edge {
        case .bottom:
            return CGPoint(x: anchor.x - alignment.lead * size.width, y: screen.minY + thickness + gap)
        case .left:
            return CGPoint(x: screen.minX + thickness + gap, y: top - size.height)
        case .right:
            return CGPoint(x: screen.maxX - thickness - gap - size.width, y: top - size.height)
        }
    }

    /// Prefers `low` when the range is empty, so a screen too small for the shelf keeps its bottom-left corner visible.
    private static func clamp(_ value: CGFloat, low: CGFloat, high: CGFloat) -> CGFloat {
        max(low, min(value, high))
    }
}
