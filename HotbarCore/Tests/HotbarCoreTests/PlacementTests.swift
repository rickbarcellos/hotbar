#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif
import Testing
import HotbarCore

private let shelf = CGSize(width: 624, height: 488)
private let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let bottomDock = CGRect(x: 0, y: 70, width: 1512, height: 879)
private let hidden = DockPreferences(edge: .bottom, tileSize: 48)

struct DockBandTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let screen: CGRect
        let visible: CGRect
        let dock: DockPreferences
        let edge: DockEdge
        let thickness: CGFloat
        var testDescription: String { name }
    }

    @Test(arguments: [
        Case(name: "bottom Dock", screen: laptop, visible: bottomDock, dock: hidden, edge: .bottom, thickness: 70),
        Case(name: "left Dock", screen: laptop, visible: CGRect(x: 64, y: 0, width: 1448, height: 949), dock: hidden, edge: .left, thickness: 64),
        Case(name: "right Dock", screen: laptop, visible: CGRect(x: 0, y: 0, width: 1450, height: 949), dock: hidden, edge: .right, thickness: 62),
        Case(name: "hidden Dock estimated from its tile size", screen: laptop, visible: CGRect(x: 0, y: 0, width: 1512, height: 949),
             dock: DockPreferences(edge: .left, tileSize: 64), edge: .left, thickness: 94),
        Case(name: "hidden Dock with the smallest tiles", screen: laptop, visible: CGRect(x: 0, y: 0, width: 1512, height: 949),
             dock: DockPreferences(edge: .bottom, tileSize: 16), edge: .bottom, thickness: 46),
        Case(name: "secondary screen left of the main one", screen: CGRect(x: -1920, y: -200, width: 1920, height: 1080),
             visible: CGRect(x: -1920, y: -120, width: 1920, height: 1000), dock: hidden, edge: .bottom, thickness: 80),
    ])
    func findsTheDockEdge(_ c: Case) {
        let band = DockBand(screen: c.screen, visible: c.visible, dock: c.dock)
        #expect(band.edge == c.edge)
        #expect(band.thickness == c.thickness)
    }

    @Test func containsOnlyPointsInTheStripOnThisScreen() {
        let band = DockBand(screen: laptop, visible: bottomDock, dock: hidden)
        #expect(band.contains(CGPoint(x: 700, y: 30)))
        #expect(band.contains(CGPoint(x: 0, y: 0)))
        #expect(band.contains(CGPoint(x: 1512, y: 70)))
        #expect(!band.contains(CGPoint(x: 700, y: 71)))
        #expect(!band.contains(CGPoint(x: 1600, y: 30)))
        #expect(!band.contains(CGPoint(x: 700, y: -5)))
    }

    @Test func rightBandContainsTheRightEdgeOnly() {
        let band = DockBand(screen: laptop, visible: CGRect(x: 0, y: 0, width: 1450, height: 949), dock: hidden)
        #expect(band.contains(CGPoint(x: 1480, y: 500)))
        #expect(!band.contains(CGPoint(x: 1440, y: 500)))
    }
}

struct ShelfFrameTests {
    let bottom = DockBand(screen: laptop, visible: bottomDock, dock: hidden)

    @Test func centresOnTheEdgeMidpointWithNoAnchor() {
        #expect(bottom.shelfFrame(size: shelf, anchor: nil) == CGRect(x: 444, y: 78, width: 624, height: 488))
    }

    @Test func centresOnTheDockClickAndSitsAboveTheBand() {
        #expect(bottom.shelfFrame(size: shelf, anchor: CGPoint(x: 900.4, y: 20)) == CGRect(x: 588, y: 78, width: 624, height: 488))
    }

    @Test func staysOnScreenNearAnEdge() {
        #expect(bottom.shelfFrame(size: shelf, anchor: CGPoint(x: 10, y: 20)).minX == 8)
        #expect(bottom.shelfFrame(size: shelf, anchor: CGPoint(x: 1500, y: 20)).maxX == 1504)
    }

    @Test func opensBesideASideDock() {
        let left = DockBand(screen: laptop, visible: CGRect(x: 64, y: 0, width: 1448, height: 949), dock: hidden)
        #expect(left.shelfFrame(size: shelf, anchor: CGPoint(x: 30, y: 400)) == CGRect(x: 72, y: 156, width: 624, height: 488))
        let right = DockBand(screen: laptop, visible: CGRect(x: 0, y: 0, width: 1450, height: 949), dock: hidden)
        #expect(right.shelfFrame(size: shelf, anchor: CGPoint(x: 1490, y: 400)) == CGRect(x: 818, y: 156, width: 624, height: 488))
    }

    @Test func keepsClearOfTheMenuBar() {
        let left = DockBand(screen: laptop, visible: CGRect(x: 64, y: 0, width: 1448, height: 949), dock: hidden)
        #expect(left.shelfFrame(size: shelf, anchor: CGPoint(x: 30, y: 960)).maxY == 941)
    }

    @Test func usesASavedAnchorFromAnotherEdgeAlongTheCurrentOne() {
        let saved = CGPoint(x: 1490, y: 300)
        #expect(bottom.shelfFrame(size: shelf, anchor: saved).minY == 78)
        #expect(bottom.shelfFrame(size: shelf, anchor: saved).maxX == 1504)
    }

    @Test func placesOnASecondaryScreenWithNegativeCoordinates() {
        let screen = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        let band = DockBand(screen: screen, visible: CGRect(x: -1920, y: -120, width: 1920, height: 1000), dock: hidden)
        let frame = band.shelfFrame(size: shelf, anchor: CGPoint(x: -960, y: -180))
        #expect(frame == CGRect(x: -1272, y: -112, width: 624, height: 488))
        #expect(screen.contains(frame))
    }

    @Test func keepsTheBottomOnScreenWhenTheScreenIsTooShort() {
        let short = CGRect(x: 0, y: 0, width: 800, height: 500)
        let band = DockBand(screen: short, visible: CGRect(x: 0, y: 70, width: 800, height: 405), dock: hidden)
        #expect(band.shelfFrame(size: shelf, anchor: nil).minY == 8)
    }
}

/// Rick's Mac on macOS 27 (E2E run of 8 December 2026): the built-in display, a 1080p external to its left, and an
/// auto-hiding Dock with 66 pt tiles. `dock` is the Dock's AX list frame while shown, in AppKit coordinates. The external's
/// bottom Dock is full size (66 + 20 pt list, 10 pt off the edge); the others shrank their tiles to fit the screen.
struct MeasuredDockTests {
    static let builtin = CGRect(x: 0, y: 0, width: 1736, height: 1133)
    static let builtinVisible = CGRect(x: 0, y: 0, width: 1736, height: 1088)
    static let external = CGRect(x: -1920, y: -55, width: 1920, height: 1080)

    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let screen: CGRect
        let visible: CGRect
        let edge: DockEdge
        let dock: CGRect
        let click: CGPoint
        let frame: CGRect
        let clearance: CGFloat
        var testDescription: String { name }

        func clearance(of shelf: CGRect) -> CGFloat {
            switch edge {
            case .bottom: shelf.minY - dock.maxY
            case .left: shelf.minX - dock.maxX
            case .right: dock.minX - shelf.maxX
            }
        }
    }

    @Test(arguments: [
        Case(name: "external, bottom Dock: 86 pt list, 10 pt off the edge", screen: external, visible: external, edge: .bottom,
             dock: CGRect(x: -1837, y: -45, width: 1749, height: 86), click: CGPoint(x: -258.2, y: -10),
             frame: CGRect(x: -632, y: 49, width: 624, height: 488), clearance: 8),
        Case(name: "built-in, bottom Dock: 83 pt list, 10 pt off the edge", screen: builtin, visible: builtinVisible, edge: .bottom,
             dock: CGRect(x: 16, y: 10, width: 1699, height: 83), click: CGPoint(x: 1542.9, y: 56.5),
             frame: CGRect(x: 1104, y: 104, width: 624, height: 488), clearance: 11),
        Case(name: "external, left Dock", screen: external, visible: external, edge: .left,
             dock: CGRect(x: -1910, y: -95, width: 53, height: 1143), click: CGPoint(x: -1885, y: 60),
             frame: CGRect(x: -1816, y: -47, width: 624, height: 488), clearance: 41),
        Case(name: "built-in, right Dock", screen: builtin, visible: builtinVisible, edge: .right,
             dock: CGRect(x: 1672, y: -36, width: 54, height: 1173), click: CGPoint(x: 1700, y: 119.3),
             frame: CGRect(x: 1008, y: 8, width: 624, height: 488), clearance: 40),
    ])
    func clearsTheShownAutoHidingDock(_ c: Case) {
        let band = DockBand(screen: c.screen, visible: c.visible, dock: DockPreferences(edge: c.edge, tileSize: 66))
        let frame = band.shelfFrame(size: shelf, anchor: c.click)
        #expect(band.edge == c.edge)
        #expect(band.contains(c.click))
        #expect(frame == c.frame)
        #expect(c.clearance(of: frame) == c.clearance)
        #expect(c.clearance(of: frame) >= DockBand.gap)
    }
}
