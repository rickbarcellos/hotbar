import Foundation
import HotbarCore
import Testing

struct TrayListTests {
    /// Sharing an edge isn't overlapping. CGRect.intersects says it is on Linux and not on a Mac.
    private func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY
    }

    @Test(arguments: [(1, CGFloat(240)), (2, 544)])
    func everyNameHasItsOwnPlaceAndCross(columns: Int, width: CGFloat) {
        let list = TrayList(count: 9, columns: columns, width: width)
        for index in 0..<9 {
            let line = list.line(index)
            #expect(CGRect(x: 0, y: 0, width: width, height: list.contentHeight).contains(line))
            #expect(list.index(at: CGPoint(x: line.midX, y: line.midY)) == index)
            #expect(line.contains(TrayList.cross(in: line)))
            for other in 0..<index { #expect(!overlap(line, list.line(other))) }
        }
        #expect(list.index(at: CGPoint(x: width / 2, y: 1)) == nil)
        #expect(list.index(at: CGPoint(x: list.line(8).midX, y: list.contentHeight + 40)) == nil)
    }

    @Test func aFewNamesFitAndManyScroll() {
        let few = TrayList(count: 5, columns: 1, width: 240), many = TrayList(count: 40, columns: 1, width: 240)
        #expect(few.height == few.contentHeight)
        #expect(many.height < many.contentHeight)
        #expect(many.height == TrayList(count: 400, columns: 1, width: 240).height)
    }

    private let screen = CGRect(x: 0, y: 80, width: 1440, height: 780)

    @Test func theListOpensAwayFromTheShelf() {
        let shelf = CGRect(x: 400, y: 300, width: 640, height: 200)
        let over = CGRect(x: 448, y: shelf.maxY, width: 544, height: 52), under = CGRect(x: 448, y: shelf.minY - 52, width: 544, height: 52)
        let up = TrayLayout.opened(over, list: 106, attachedTo: shelf, in: screen)
        #expect(up.listAbove && up.frame.minY == over.minY && up.frame.height == 158)
        let down = TrayLayout.opened(under, list: 106, attachedTo: shelf, in: screen)
        #expect(!down.listAbove && down.frame.maxY == under.maxY && down.frame.height == 158)
        #expect(!overlap(up.frame, shelf) && !overlap(down.frame, shelf))
    }

    @Test(arguments: [CGFloat(80), 100, 400, 700, 808])
    func theOpenCardStaysOnScreenWithItsLineInPlace(y: CGFloat) {
        let line = CGRect(x: 20, y: y, width: 240, height: 52)
        let (frame, listAbove) = TrayLayout.opened(line, list: 218, attachedTo: nil, in: screen)
        #expect(screen.contains(frame))
        #expect(frame.height == 270)
        #expect(listAbove ? frame.minY == line.minY : frame.maxY == line.maxY)
    }

    @Test func aWiderCardKeepsItsPlaceUntilTheScreenEnds() {
        #expect(TrayLayout.card(at: CGPoint(x: 100, y: 200), width: 292, in: screen) == CGRect(x: 100, y: 200, width: 292, height: 52))
        #expect(TrayLayout.card(at: CGPoint(x: 1200, y: 200), width: 292, in: screen).maxX == screen.maxX)
    }
}
