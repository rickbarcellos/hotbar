import Foundation
import HotbarCore
import Testing

struct TrayLayoutTests {
    @Test(arguments: StayOpen.allCases)
    func dismissal(_ mode: StayOpen) {
        #expect(Dismissal.outsideClick(inDockBand: false, at: 0).keepsFileCard(in: mode) == (mode != .untilClicked))
        #expect(Dismissal.pointerLeft.keepsFileCard(in: mode) == (mode == .whilePointerInside))
        #expect(Dismissal.launch.keepsFileCard(in: mode) == (mode == .standard))
        for reason in [Dismissal.sameTrigger, .esc, .outsideClick(inDockBand: true, at: 0)] {
            #expect(!reason.keepsFileCard(in: mode))
        }
    }

    @Test(arguments: [CGFloat(0), 136, 272, 273, 369, 544])
    func sameFileUnderThePointer(drop: CGFloat) {
        for (clear, hint): (CGFloat, CGFloat) in [(58, 76), (70, 125)] {
            let layout = TrayLayout(dropX: drop, clearWidth: clear, hintWidth: hint)
            let row = CGRect(x: 300, y: 240, width: 544, height: 52)
            let card = layout.cardFrame(from: row, in: CGRect(x: 0, y: 0, width: 1200, height: 900))
            #expect(card.size == CGSize(width: 240, height: 52))
            #expect(layout.icon.offsetBy(dx: row.minX, dy: row.minY) == TrayLayout.cardIcon.offsetBy(dx: card.minX, dy: card.minY))
            #expect((29..<180).contains(row.minX + drop - card.minX))
            #expect(layout.titleEnd - layout.icon.maxX - TrayLayout.titleGap >= 96)
            let file = layout.icon.minX..<layout.titleEnd
            let button = layout.clearX..<(layout.clearX + clear)
            let helper = layout.hintX..<(layout.hintX + hint)
            #expect(!file.overlaps(button) && !file.overlaps(helper) && !helper.overlaps(button))
            #expect(!button.contains(drop))
        }
    }

    @Test func followsTheShelfOnAnotherScreen() {
        let layout = TrayLayout(dropX: 272, clearWidth: 58, hintWidth: 76)
        let row = CGRect(x: -950, y: 211, width: 544, height: 52)
        let screen = CGRect(x: -1200, y: 40, width: 1200, height: 900)
        #expect(layout.cardFrame(from: row, in: screen) == CGRect(x: -798, y: 211, width: 240, height: 52))
        for x: CGFloat in [0, 544] {
            let layout = TrayLayout(dropX: x, clearWidth: 70, hintWidth: 125)
            for rowX: CGFloat in [-1200, -544] {
                let edge = CGRect(x: rowX, y: 30, width: 544, height: 52)
                #expect(screen.contains(layout.cardFrame(from: edge, in: screen)))
            }
        }
    }

    @Test func liftPreservesIconGrabAndCentersNameDrags() {
        let icon = CGRect(x: 42, y: 12, width: 22, height: 28)
        let point = CGPoint(x: 112, y: 45)
        let name = TrayLayout.Press(icon: icon, point: CGPoint(x: 101, y: 22), screenPoint: .zero)
        #expect(name.lift(at: point, screenPoint: point, threshold: 5) == CGRect(x: 101, y: 31, width: 22, height: 28))
        let corner = TrayLayout.Press(icon: icon, point: CGPoint(x: 47, y: 17), screenPoint: .zero)
        #expect(corner.lift(at: point, screenPoint: point, threshold: 5) == CGRect(x: 107, y: 40, width: 22, height: 28))
    }

    @Test(arguments: [CGFloat(0), 15, 272, 506, 544])
    func dockEdgesLeaveTheReleaseOnTheFile(drop: CGFloat) {
        let area = CGRect(x: -900, y: 0, width: 900, height: 700)
        for x: CGFloat in [-948, -592] {
            let shelf = CGRect(x: x, y: 24, width: 640, height: 200)
            let row = TrayLayout.rowFrame(attachedTo: shelf, in: area)
            let layout = TrayLayout(dropX: drop, clearWidth: 70, hintWidth: 125)
            let card = layout.cardFrame(from: row, in: area)
            #expect(area.contains(row) && area.contains(card))
            #expect(card.minY == shelf.maxY)
            #expect(row.minX + layout.icon.midX == card.minX + 53)
            #expect((29..<180).contains(row.minX + drop - card.minX))
        }
    }

    @Test func reattachingThePanelIsNotAPointerMove() {
        let press = TrayLayout.Press(icon: TrayLayout.cardIcon, point: CGPoint(x: 49, y: 26), screenPoint: CGPoint(x: 459, y: 224))
        #expect(press.lift(at: CGPoint(x: 202, y: 26), screenPoint: CGPoint(x: 460, y: 224), threshold: 5) == nil)
        #expect(press.lift(at: CGPoint(x: 206, y: 26), screenPoint: CGPoint(x: 464, y: 224), threshold: 5) == nil)
        let frame = press.lift(at: CGPoint(x: 207, y: 26), screenPoint: CGPoint(x: 465, y: 224), threshold: 5)
        #expect(frame?.midX == 211)
    }
}
