#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

public enum DockEdge: String, Hashable, Sendable {
    case bottom, left, right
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

    /// The shelf's frame: centred on the anchor along the Dock edge, `gap` clear of the band, and kept on the screen.
    /// With no anchor it centres on the edge's midpoint.
    public func shelfFrame(size: CGSize, anchor: CGPoint?) -> CGRect {
        let anchor = anchor ?? CGPoint(x: screen.midX, y: screen.midY)
        let gap = Self.gap
        var origin: CGPoint
        switch edge {
        case .bottom:
            origin = CGPoint(x: anchor.x - size.width / 2, y: screen.minY + thickness + gap)
        case .left:
            origin = CGPoint(x: screen.minX + thickness + gap, y: anchor.y - size.height / 2)
        case .right:
            origin = CGPoint(x: screen.maxX - thickness - gap - size.width, y: anchor.y - size.height / 2)
        }
        origin.x = Self.clamp(origin.x, low: screen.minX + gap, high: screen.maxX - gap - size.width)
        origin.y = Self.clamp(origin.y, low: screen.minY + gap, high: visible.maxY - gap - size.height)
        return CGRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size)
    }

    /// Prefers `low` when the range is empty, so a screen too small for the shelf keeps its bottom-left corner visible.
    private static func clamp(_ value: CGFloat, low: CGFloat, high: CGFloat) -> CGFloat {
        max(low, min(value, high))
    }
}
