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

    @Test func aStripGrowsTheShelfUpwardAndKeepsTheRestInPlace() {
        let plain = bottom.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: nil, freeOrigin: nil)
        let tall = bottom.shelfFrame(size: shelf, strip: 56, placement: .dock(.centre), dockAnchor: nil, freeOrigin: nil)
        #expect(tall == CGRect(x: plain.minX, y: plain.minY, width: plain.width, height: plain.height + 56))
    }

    @Test func aStripThatWouldLeaveTheScreenMovesTheShelfDownJustEnough() {
        let left = DockBand(screen: laptop, visible: CGRect(x: 64, y: 0, width: 1448, height: 949), dock: hidden)
        let tall = left.shelfFrame(size: shelf, strip: 56, placement: .dock(.centre), dockAnchor: CGPoint(x: 30, y: 960), freeOrigin: nil)
        #expect(tall.maxY == 941)
        #expect(tall.height == 544)
    }

    @Test func centresOnTheEdgeMidpointWithNoAnchor() {
        #expect(bottom.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: nil, freeOrigin: nil) == CGRect(x: 444, y: 78, width: 624, height: 488))
    }

    @Test func centresOnTheDockClickAndSitsAboveTheBand() {
        #expect(bottom.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: CGPoint(x: 900.4, y: 20), freeOrigin: nil) == CGRect(x: 588, y: 78, width: 624, height: 488))
    }

    @Test func staysOnScreenNearAnEdge() {
        #expect(bottom.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: CGPoint(x: 10, y: 20), freeOrigin: nil).minX == 8)
        #expect(bottom.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: CGPoint(x: 1500, y: 20), freeOrigin: nil).maxX == 1504)
    }

    @Test func opensBesideASideDock() {
        let left = DockBand(screen: laptop, visible: CGRect(x: 64, y: 0, width: 1448, height: 949), dock: hidden)
        #expect(left.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: CGPoint(x: 30, y: 400), freeOrigin: nil) == CGRect(x: 72, y: 156, width: 624, height: 488))
        let right = DockBand(screen: laptop, visible: CGRect(x: 0, y: 0, width: 1450, height: 949), dock: hidden)
        #expect(right.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: CGPoint(x: 1490, y: 400), freeOrigin: nil) == CGRect(x: 818, y: 156, width: 624, height: 488))
    }

    @Test func keepsClearOfTheMenuBar() {
        let left = DockBand(screen: laptop, visible: CGRect(x: 64, y: 0, width: 1448, height: 949), dock: hidden)
        #expect(left.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: CGPoint(x: 30, y: 960), freeOrigin: nil).maxY == 941)
    }

    @Test func usesASavedAnchorFromAnotherEdgeAlongTheCurrentOne() {
        let saved = CGPoint(x: 1490, y: 300)
        #expect(bottom.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: saved, freeOrigin: nil).minY == 78)
        #expect(bottom.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: saved, freeOrigin: nil).maxX == 1504)
    }

    @Test func placesOnASecondaryScreenWithNegativeCoordinates() {
        let screen = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        let band = DockBand(screen: screen, visible: CGRect(x: -1920, y: -120, width: 1920, height: 1000), dock: hidden)
        let frame = band.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: CGPoint(x: -960, y: -180), freeOrigin: nil)
        #expect(frame == CGRect(x: -1272, y: -112, width: 624, height: 488))
        #expect(screen.contains(frame))
    }

    @Test func keepsTheBottomOnScreenWhenTheScreenIsTooShort() {
        let short = CGRect(x: 0, y: 0, width: 800, height: 500)
        let band = DockBand(screen: short, visible: CGRect(x: 0, y: 70, width: 800, height: 405), dock: hidden)
        #expect(band.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: nil, freeOrigin: nil).minY == 8)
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
        let frame = band.shelfFrame(size: shelf, placement: .dock(.centre), dockAnchor: c.click, freeOrigin: nil)
        #expect(band.edge == c.edge)
        #expect(band.contains(c.click))
        #expect(frame == c.frame)
        #expect(c.clearance(of: frame) == c.clearance)
        #expect(c.clearance(of: frame) >= DockBand.gap)
    }
}

/// Every placement on Rick's two displays, with his auto-hiding Dock (66 pt tiles, so a 96 pt band) unless the display
/// pins one. The shelf stays 8 pt inside the screen: x 8...1104 and y 8...592 on the built-in, x -1912...-632 and
/// y -47...529 on the external.
struct PlacementSettingTests {
    struct Display: Sendable {
        let screen: CGRect
        let visible: CGRect
    }

    static let builtin = Display(screen: MeasuredDockTests.builtin, visible: MeasuredDockTests.builtinVisible)
    static let external = Display(screen: MeasuredDockTests.external, visible: MeasuredDockTests.external)
    static let builtinPinnedBottom = Display(screen: MeasuredDockTests.builtin, visible: CGRect(x: 0, y: 96, width: 1736, height: 992))
    static let builtinPinnedLeft = Display(screen: MeasuredDockTests.builtin, visible: CGRect(x: 96, y: 0, width: 1640, height: 1088))
    static let builtinPinnedRight = Display(screen: MeasuredDockTests.builtin, visible: CGRect(x: 0, y: 0, width: 1640, height: 1088))
    static let externalOnTheRight = Display(screen: CGRect(x: 1736, y: 0, width: 1920, height: 1080), visible: CGRect(x: 1736, y: 0, width: 1920, height: 1080))

    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let display: Display
        let edge: DockEdge
        let placement: Placement
        var dockAnchor: CGPoint?
        var freeOrigin: CGPoint?
        let origin: CGPoint
        var testDescription: String { name }
    }

    @Test(arguments: [
        Case(name: "built-in, bottom Dock, end", display: builtin, edge: .bottom, placement: .dock(.end),
             dockAnchor: CGPoint(x: 900, y: 40), origin: CGPoint(x: 900, y: 104)),
        Case(name: "built-in, bottom Dock, centre", display: builtin, edge: .bottom, placement: .dock(.centre),
             dockAnchor: CGPoint(x: 900, y: 40), origin: CGPoint(x: 588, y: 104)),
        Case(name: "built-in, bottom Dock, start", display: builtin, edge: .bottom, placement: .dock(.start),
             dockAnchor: CGPoint(x: 900, y: 40), origin: CGPoint(x: 276, y: 104)),
        Case(name: "built-in, bottom Dock, centre, shortcut before any Dock click", display: builtin, edge: .bottom,
             placement: .dock(.centre), origin: CGPoint(x: 556, y: 104)),
        Case(name: "built-in, bottom Dock, end, icon near the left edge", display: builtin, edge: .bottom, placement: .dock(.end),
             dockAnchor: CGPoint(x: 30, y: 40), origin: CGPoint(x: 30, y: 104)),
        Case(name: "built-in, bottom Dock, centre, icon near the left edge", display: builtin, edge: .bottom, placement: .dock(.centre),
             dockAnchor: CGPoint(x: 30, y: 40), origin: CGPoint(x: 8, y: 104)),
        Case(name: "built-in, bottom Dock, start, icon near the left edge", display: builtin, edge: .bottom, placement: .dock(.start),
             dockAnchor: CGPoint(x: 30, y: 40), origin: CGPoint(x: 8, y: 104)),
        Case(name: "built-in, bottom Dock, end, icon near the right edge", display: builtin, edge: .bottom, placement: .dock(.end),
             dockAnchor: CGPoint(x: 1710, y: 40), origin: CGPoint(x: 1104, y: 104)),
        Case(name: "built-in, bottom Dock, centre, icon near the right edge", display: builtin, edge: .bottom, placement: .dock(.centre),
             dockAnchor: CGPoint(x: 1710, y: 40), origin: CGPoint(x: 1104, y: 104)),
        Case(name: "built-in, bottom Dock, start, icon near the right edge", display: builtin, edge: .bottom, placement: .dock(.start),
             dockAnchor: CGPoint(x: 1710, y: 40), origin: CGPoint(x: 1086, y: 104)),

        Case(name: "external, bottom Dock, end", display: external, edge: .bottom, placement: .dock(.end),
             dockAnchor: CGPoint(x: -960, y: -20), origin: CGPoint(x: -960, y: 49)),
        Case(name: "external, bottom Dock, centre", display: external, edge: .bottom, placement: .dock(.centre),
             dockAnchor: CGPoint(x: -960, y: -20), origin: CGPoint(x: -1272, y: 49)),
        Case(name: "external, bottom Dock, start", display: external, edge: .bottom, placement: .dock(.start),
             dockAnchor: CGPoint(x: -960, y: -20), origin: CGPoint(x: -1584, y: 49)),
        Case(name: "external, bottom Dock, start, shortcut before any Dock click", display: external, edge: .bottom,
             placement: .dock(.start), origin: CGPoint(x: -1584, y: 49)),
        Case(name: "external, bottom Dock, end, icon near the left edge", display: external, edge: .bottom, placement: .dock(.end),
             dockAnchor: CGPoint(x: -1900, y: -20), origin: CGPoint(x: -1900, y: 49)),
        Case(name: "external, bottom Dock, centre, icon near the left edge", display: external, edge: .bottom, placement: .dock(.centre),
             dockAnchor: CGPoint(x: -1900, y: -20), origin: CGPoint(x: -1912, y: 49)),
        Case(name: "external, bottom Dock, start, icon near the left edge", display: external, edge: .bottom, placement: .dock(.start),
             dockAnchor: CGPoint(x: -1900, y: -20), origin: CGPoint(x: -1912, y: 49)),
        Case(name: "external, bottom Dock, end, icon near the right edge", display: external, edge: .bottom, placement: .dock(.end),
             dockAnchor: CGPoint(x: -20, y: -20), origin: CGPoint(x: -632, y: 49)),
        Case(name: "external, bottom Dock, centre, icon near the right edge", display: external, edge: .bottom, placement: .dock(.centre),
             dockAnchor: CGPoint(x: -20, y: -20), origin: CGPoint(x: -632, y: 49)),
        Case(name: "external, bottom Dock, start, icon near the right edge", display: external, edge: .bottom, placement: .dock(.start),
             dockAnchor: CGPoint(x: -20, y: -20), origin: CGPoint(x: -644, y: 49)),

        Case(name: "built-in, left Dock, end", display: builtin, edge: .left, placement: .dock(.end),
             dockAnchor: CGPoint(x: 30, y: 550), origin: CGPoint(x: 104, y: 62)),
        Case(name: "built-in, left Dock, centre", display: builtin, edge: .left, placement: .dock(.centre),
             dockAnchor: CGPoint(x: 30, y: 550), origin: CGPoint(x: 104, y: 306)),
        Case(name: "built-in, left Dock, start", display: builtin, edge: .left, placement: .dock(.start),
             dockAnchor: CGPoint(x: 30, y: 550), origin: CGPoint(x: 104, y: 550)),
        Case(name: "built-in, left Dock, end, icon near the top edge", display: builtin, edge: .left, placement: .dock(.end),
             dockAnchor: CGPoint(x: 30, y: 1050), origin: CGPoint(x: 104, y: 562)),
        Case(name: "built-in, left Dock, centre, icon near the top edge", display: builtin, edge: .left, placement: .dock(.centre),
             dockAnchor: CGPoint(x: 30, y: 1050), origin: CGPoint(x: 104, y: 592)),
        Case(name: "built-in, left Dock, start, icon near the top edge", display: builtin, edge: .left, placement: .dock(.start),
             dockAnchor: CGPoint(x: 30, y: 1050), origin: CGPoint(x: 104, y: 592)),
        Case(name: "built-in, left Dock, end, icon near the bottom edge", display: builtin, edge: .left, placement: .dock(.end),
             dockAnchor: CGPoint(x: 30, y: 40), origin: CGPoint(x: 104, y: 8)),
        Case(name: "built-in, left Dock, centre, icon near the bottom edge", display: builtin, edge: .left, placement: .dock(.centre),
             dockAnchor: CGPoint(x: 30, y: 40), origin: CGPoint(x: 104, y: 8)),
        Case(name: "built-in, left Dock, start, icon near the bottom edge", display: builtin, edge: .left, placement: .dock(.start),
             dockAnchor: CGPoint(x: 30, y: 40), origin: CGPoint(x: 104, y: 40)),

        Case(name: "external, left Dock, end", display: external, edge: .left, placement: .dock(.end),
             dockAnchor: CGPoint(x: -1890, y: 480), origin: CGPoint(x: -1816, y: -8)),
        Case(name: "external, left Dock, centre", display: external, edge: .left, placement: .dock(.centre),
             dockAnchor: CGPoint(x: -1890, y: 480), origin: CGPoint(x: -1816, y: 236)),
        Case(name: "external, left Dock, start", display: external, edge: .left, placement: .dock(.start),
             dockAnchor: CGPoint(x: -1890, y: 480), origin: CGPoint(x: -1816, y: 480)),
        Case(name: "external, left Dock, end, icon near the top edge", display: external, edge: .left, placement: .dock(.end),
             dockAnchor: CGPoint(x: -1890, y: 1000), origin: CGPoint(x: -1816, y: 512)),
        Case(name: "external, left Dock, start, icon near the top edge", display: external, edge: .left, placement: .dock(.start),
             dockAnchor: CGPoint(x: -1890, y: 1000), origin: CGPoint(x: -1816, y: 529)),
        Case(name: "external, left Dock, end, icon near the bottom edge", display: external, edge: .left, placement: .dock(.end),
             dockAnchor: CGPoint(x: -1890, y: -40), origin: CGPoint(x: -1816, y: -47)),
        Case(name: "external, left Dock, start, icon near the bottom edge", display: external, edge: .left, placement: .dock(.start),
             dockAnchor: CGPoint(x: -1890, y: -40), origin: CGPoint(x: -1816, y: -40)),

        Case(name: "built-in, right Dock, end", display: builtin, edge: .right, placement: .dock(.end),
             dockAnchor: CGPoint(x: 1706, y: 550), origin: CGPoint(x: 1008, y: 62)),
        Case(name: "built-in, right Dock, centre", display: builtin, edge: .right, placement: .dock(.centre),
             dockAnchor: CGPoint(x: 1706, y: 550), origin: CGPoint(x: 1008, y: 306)),
        Case(name: "built-in, right Dock, start", display: builtin, edge: .right, placement: .dock(.start),
             dockAnchor: CGPoint(x: 1706, y: 550), origin: CGPoint(x: 1008, y: 550)),
        Case(name: "built-in, right Dock, end, icon near the top edge", display: builtin, edge: .right, placement: .dock(.end),
             dockAnchor: CGPoint(x: 1706, y: 1050), origin: CGPoint(x: 1008, y: 562)),
        Case(name: "built-in, right Dock, centre, icon near the top edge", display: builtin, edge: .right, placement: .dock(.centre),
             dockAnchor: CGPoint(x: 1706, y: 1050), origin: CGPoint(x: 1008, y: 592)),
        Case(name: "built-in, right Dock, end, icon near the bottom edge", display: builtin, edge: .right, placement: .dock(.end),
             dockAnchor: CGPoint(x: 1706, y: 40), origin: CGPoint(x: 1008, y: 8)),
        Case(name: "built-in, right Dock, start, icon near the bottom edge", display: builtin, edge: .right, placement: .dock(.start),
             dockAnchor: CGPoint(x: 1706, y: 40), origin: CGPoint(x: 1008, y: 40)),

        Case(name: "external, right Dock, end", display: external, edge: .right, placement: .dock(.end),
             dockAnchor: CGPoint(x: -30, y: 480), origin: CGPoint(x: -728, y: -8)),
        Case(name: "external, right Dock, centre", display: external, edge: .right, placement: .dock(.centre),
             dockAnchor: CGPoint(x: -30, y: 480), origin: CGPoint(x: -728, y: 236)),
        Case(name: "external, right Dock, start", display: external, edge: .right, placement: .dock(.start),
             dockAnchor: CGPoint(x: -30, y: 480), origin: CGPoint(x: -728, y: 480)),
        Case(name: "external, right Dock, centre, icon near the top edge", display: external, edge: .right, placement: .dock(.centre),
             dockAnchor: CGPoint(x: -30, y: 1000), origin: CGPoint(x: -728, y: 529)),
        Case(name: "external, right Dock, centre, icon near the bottom edge", display: external, edge: .right, placement: .dock(.centre),
             dockAnchor: CGPoint(x: -30, y: -40), origin: CGPoint(x: -728, y: -47)),

        Case(name: "built-in, screen centre, auto-hiding Dock", display: builtin, edge: .bottom, placement: .screenCentre,
             origin: CGPoint(x: 556, y: 300)),
        Case(name: "built-in, screen centre ignores a Dock click", display: builtin, edge: .bottom, placement: .screenCentre,
             dockAnchor: CGPoint(x: 30, y: 40), origin: CGPoint(x: 556, y: 300)),
        Case(name: "built-in, screen centre above a pinned bottom Dock", display: builtinPinnedBottom, edge: .bottom,
             placement: .screenCentre, origin: CGPoint(x: 556, y: 348)),
        Case(name: "built-in, screen centre beside a pinned left Dock", display: builtinPinnedLeft, edge: .left,
             placement: .screenCentre, origin: CGPoint(x: 604, y: 300)),
        Case(name: "built-in, screen centre beside a pinned right Dock", display: builtinPinnedRight, edge: .right,
             placement: .screenCentre, origin: CGPoint(x: 508, y: 300)),
        Case(name: "external, screen centre", display: external, edge: .left, placement: .screenCentre,
             origin: CGPoint(x: -1272, y: 241)),

        Case(name: "built-in, free over a pinned bottom Dock", display: builtinPinnedBottom, edge: .bottom, placement: .free,
             freeOrigin: CGPoint(x: 300, y: 20), origin: CGPoint(x: 300, y: 20)),
        Case(name: "built-in, free over a pinned left Dock", display: builtinPinnedLeft, edge: .left, placement: .free,
             freeOrigin: CGPoint(x: 20, y: 300), origin: CGPoint(x: 20, y: 300)),
        Case(name: "built-in, free over a pinned right Dock", display: builtinPinnedRight, edge: .right, placement: .free,
             freeOrigin: CGPoint(x: 1100, y: 300), origin: CGPoint(x: 1100, y: 300)),
        Case(name: "built-in, free ignores a Dock click", display: builtin, edge: .bottom, placement: .free,
             dockAnchor: CGPoint(x: 30, y: 40), freeOrigin: CGPoint(x: 700, y: 500), origin: CGPoint(x: 700, y: 500)),
        Case(name: "built-in, free before the first drag centres", display: builtin, edge: .bottom, placement: .free,
             origin: CGPoint(x: 556, y: 300)),
        Case(name: "external, free origin is relative to the screen", display: external, edge: .bottom, placement: .free,
             freeOrigin: CGPoint(x: 400, y: 300), origin: CGPoint(x: -1520, y: 245)),
        Case(name: "external, free before the first drag centres", display: external, edge: .right, placement: .free,
             origin: CGPoint(x: -1272, y: 241)),
        Case(name: "external moved to the built-in's right keeps its free spot", display: externalOnTheRight, edge: .bottom,
             placement: .free, freeOrigin: CGPoint(x: 400, y: 300), origin: CGPoint(x: 2136, y: 300)),
        Case(name: "external, free origin from a 2560 × 1440 mode comes back on screen", display: external, edge: .bottom,
             placement: .free, freeOrigin: CGPoint(x: 1800, y: 900), origin: CGPoint(x: -632, y: 529)),
        Case(name: "built-in, free origin below and left of the screen comes back on screen", display: builtin, edge: .bottom,
             placement: .free, freeOrigin: CGPoint(x: -300, y: -100), origin: CGPoint(x: 8, y: 8)),
    ])
    func opensWhereTheSettingSays(_ c: Case) {
        let band = DockBand(screen: c.display.screen, visible: c.display.visible, dock: DockPreferences(edge: c.edge, tileSize: 66))
        let frame = band.shelfFrame(size: shelf, placement: c.placement, dockAnchor: c.dockAnchor, freeOrigin: c.freeOrigin)
        #expect(frame == CGRect(origin: c.origin, size: shelf))
        #expect(c.display.screen.contains(frame))
        #expect(frame.maxY <= c.display.visible.maxY)
    }
}
