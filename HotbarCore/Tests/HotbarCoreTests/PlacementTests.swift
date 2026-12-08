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
        Case(name: "hidden Dock uses its tile size", screen: laptop, visible: CGRect(x: 0, y: 0, width: 1512, height: 949),
             dock: DockPreferences(edge: .left, tileSize: 64), edge: .left, thickness: 80),
        Case(name: "hidden Dock never thinner than a 48 pt tile", screen: laptop, visible: CGRect(x: 0, y: 0, width: 1512, height: 949),
             dock: DockPreferences(edge: .bottom, tileSize: 16), edge: .bottom, thickness: 64),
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
