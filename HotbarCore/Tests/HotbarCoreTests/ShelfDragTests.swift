#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif
import Testing
import HotbarCore

private func app(_ n: Int) -> AppRef {
    AppRef(bundleID: "test.app\(n)", path: "/Applications/App \(n).app")
}

private let a = PageID(rawValue: "a")
private let b = PageID(rawValue: "b")
private let c = PageID(rawValue: "c")

/// Page a holds apps 0 to 5, page b apps 10 to 33 (full), page c apps 40 and 41.
private func fixture() -> Library {
    try! Library(pages: [
        Page(id: a, title: "A", items: (0...5).map(app)),
        Page(id: b, title: "B", items: (10...33).map(app)),
        Page(id: c, title: "C", items: [app(40), app(41)]),
    ])
}

struct DragZoneTests {
    let layout = ShelfLayout(fullestPage: 24)
    var bounds: CGRect { CGRect(origin: .zero, size: layout.size) }

    private func centre(_ cell: Int) -> CGPoint {
        CGPoint(x: layout.cell(cell).midX, y: layout.cell(cell).midY)
    }

    @Test func cellsAreZonesOnEveryPage() {
        #expect(layout.dragZone(at: centre(0), bounds: bounds, page: 1, pageCount: 3) == .cell(0))
        #expect(layout.dragZone(at: centre(23), bounds: bounds, page: 1, pageCount: 3) == .cell(23))
    }

    @Test func theBandUnderTheHeaderTurnsBackAndTheBottomBandTurnsOn() {
        let top = layout.size.height - ShelfLayout.header
        #expect(layout.dragZone(at: CGPoint(x: 300, y: top - 2), bounds: bounds, page: 1, pageCount: 3) == .flip(0))
        #expect(layout.dragZone(at: CGPoint(x: 300, y: top - 23), bounds: bounds, page: 1, pageCount: 3) == .flip(0))
        #expect(layout.dragZone(at: CGPoint(x: 300, y: 10), bounds: bounds, page: 1, pageCount: 3) == .flip(2))
        #expect(layout.dragZone(at: CGPoint(x: 300, y: 25), bounds: bounds, page: 1, pageCount: 3) == .shelf)
    }

    @Test func noBandPastTheFirstOrLastPage() {
        let top = layout.size.height - ShelfLayout.header
        #expect(layout.dragZone(at: CGPoint(x: 300, y: top - 2), bounds: bounds, page: 0, pageCount: 3) == .shelf)
        #expect(layout.dragZone(at: CGPoint(x: 80, y: top - 20), bounds: bounds, page: 0, pageCount: 3) == .cell(0))
        #expect(layout.dragZone(at: CGPoint(x: 300, y: 10), bounds: bounds, page: 2, pageCount: 3) == .shelf)
    }

    @Test func aDotTurnsToItsPageAndTheShownPagesDotDoesNothing() {
        let dots = PageDots.frames(count: 3, position: 1, in: layout)
        let x = layout.grid.maxX + 4
        #expect(layout.dragZone(at: CGPoint(x: x, y: dots[0].midY), bounds: bounds, page: 1, pageCount: 3) == .flip(0))
        #expect(layout.dragZone(at: CGPoint(x: dots[2].midX, y: dots[2].maxY + 2), bounds: bounds, page: 1, pageCount: 3) == .flip(2))
        #expect(layout.dragZone(at: CGPoint(x: dots[1].midX, y: dots[1].midY), bounds: bounds, page: 1, pageCount: 3) == .shelf)
    }

    @Test func aSinglePageHasNoDots() {
        #expect(layout.dragZone(at: CGPoint(x: layout.grid.maxX + 8, y: layout.grid.midY), bounds: bounds, page: 0, pageCount: 1) == .shelf)
    }

    @Test func theHeaderAStripAboveItAndTheOutside() {
        let tall = CGRect(origin: .zero, size: CGSize(width: layout.size.width, height: layout.size.height + 56))
        #expect(layout.dragZone(at: CGPoint(x: 100, y: layout.size.height - 20), bounds: bounds, page: 0, pageCount: 3) == .shelf)
        #expect(layout.dragZone(at: CGPoint(x: 100, y: layout.size.height + 20), bounds: tall, page: 0, pageCount: 3) == .shelf)
        #expect(layout.dragZone(at: CGPoint(x: 100, y: layout.size.height + 20), bounds: bounds, page: 0, pageCount: 3) == .outside)
        #expect(layout.dragZone(at: CGPoint(x: -1, y: 100), bounds: bounds, page: 0, pageCount: 3) == .outside)
    }
}

struct DropOutcomeTests {
    let library = fixture()

    @Test func movesWithinAPageToTheHoveredCell() {
        let outcome = library.dropOutcome(of: .shelf(app(0), page: a), at: .cell(3), on: a, writable: true)
        #expect(outcome == .apply([.moveApp(app(0), from: a, to: a, at: 3)]))
    }

    @Test func anEmptyCellAppendsAndTheSameCellIsNoMove() {
        #expect(library.dropOutcome(of: .shelf(app(0), page: a), at: .cell(20), on: a, writable: true)
            == .apply([.moveApp(app(0), from: a, to: a, at: 5)]))
        #expect(library.dropOutcome(of: .shelf(app(2), page: a), at: .cell(2), on: a, writable: true) == .nothing)
        #expect(library.dropOutcome(of: .shelf(app(5), page: a), at: .cell(9), on: a, writable: true) == .nothing)
    }

    @Test func movesToAnotherPage() {
        #expect(library.dropOutcome(of: .shelf(app(0), page: a), at: .cell(1), on: c, writable: true)
            == .apply([.moveApp(app(0), from: a, to: c, at: 1)]))
        #expect(library.dropOutcome(of: .shelf(app(0), page: a), at: .cell(17), on: c, writable: true)
            == .apply([.moveApp(app(0), from: a, to: c, at: 2)]))
    }

    @Test func aDropOnAFullPageLandsAtTheEndOfTheNextPageWithRoom() {
        #expect(library.dropOutcome(of: .shelf(app(0), page: a), at: .cell(0), on: b, writable: true)
            == .apply([.moveApp(app(0), from: a, to: c, at: 2)]))
        #expect(library.dropOutcome(of: .outside([app(99)]), at: .cell(0), on: b, writable: true)
            == .apply([.addApp(app(99), page: c, at: 2)]))
    }

    @Test func theNextPageWithRoomWrapsToTheFirstAndSkipsTheIconsOwnPage() throws {
        let full = try Library(pages: [
            Page(id: a, title: "A", items: [app(1)]),
            Page(id: b, title: "B", items: (10...33).map(app)),
            Page(id: c, title: "C", items: (40...63).map(app)),
        ])
        #expect(full.dropOutcome(of: .outside([app(90), app(91)]), at: .cell(3), on: b, writable: true)
            == .apply([.addApp(app(90), page: a, at: 1), .addApp(app(91), page: a, at: 2)]))
        #expect(full.dropOutcome(of: .shelf(app(1), page: a), at: .cell(3), on: b, writable: true) == .refused(.full))
    }

    @Test func aFullPageRefusesOnlyWhenNoPageHasRoomForTheWholeDrop() throws {
        let nearly = try Library(pages: [
            Page(id: a, title: "A", items: (0..<24).map(app)),
            Page(id: b, title: "B", items: (30..<53).map(app)),
        ])
        #expect(nearly.dropOutcome(of: .outside([app(90), app(91)]), at: .cell(0), on: a, writable: true) == .refused(.full))
        #expect(nearly.dropOutcome(of: .outside([app(90)]), at: .cell(0), on: a, writable: true)
            == .apply([.addApp(app(90), page: b, at: 23)]))
    }

    @Test func aDropThatLandsElsewhereOpensNoGapOnTheFullPage() {
        let source = DragSource.outside([app(99)])
        let outcome = library.dropOutcome(of: source, at: .cell(4), on: b, writable: true)
        #expect(library.dropPreview(of: source, at: .cell(4), on: library.pages[1], outcome: outcome) == library.pages[1].items)
    }

    @Test func refusesAnAppAlreadyThere() throws {
        #expect(library.dropOutcome(of: .outside([app(40)]), at: .cell(0), on: c, writable: true) == .refused(.duplicate))
        var both = library
        try both.apply(.addApp(app(0), page: c))
        #expect(both.dropOutcome(of: .shelf(app(0), page: a), at: .cell(0), on: c, writable: true) == .refused(.duplicate))
    }

    @Test func addsAppsFromOutsideAtTheHoveredCell() {
        #expect(library.dropOutcome(of: .outside([app(90), app(91)]), at: .cell(1), on: c, writable: true)
            == .apply([.addApp(app(90), page: c, at: 1), .addApp(app(91), page: c, at: 2)]))
        #expect(library.dropOutcome(of: .outside([app(90)]), at: .cell(23), on: c, writable: true)
            == .apply([.addApp(app(90), page: c, at: 2)]))
    }

    @Test func aDropThatWouldOverfillThePageIsRefusedWhole() {
        let crowded = try! Library(pages: [Page(id: a, title: "A", items: (0..<23).map(app))])
        #expect(crowded.dropOutcome(of: .outside([app(90), app(91)]), at: .cell(0), on: a, writable: true) == .refused(.full))
    }

    @Test func droppingOffTheShelfRemovesFromThatPageOnly() {
        #expect(library.dropOutcome(of: .shelf(app(41), page: c), at: .outside, on: a, writable: true)
            == .apply([.removeApp(app(41), page: c)]))
        #expect(library.dropOutcome(of: .outside([app(90)]), at: .outside, on: a, writable: true) == .nothing)
    }

    @Test func nothingDropsOnTheHeaderOrAFlipZone() {
        #expect(library.dropOutcome(of: .shelf(app(0), page: a), at: .shelf, on: a, writable: true) == .nothing)
        #expect(library.dropOutcome(of: .outside([app(90)]), at: .flip(2), on: a, writable: true) == .nothing)
    }

    @Test func aReadOnlyLibraryRefusesEveryChange() {
        #expect(library.dropOutcome(of: .shelf(app(0), page: a), at: .cell(3), on: a, writable: false) == .refused(.readOnly))
        #expect(library.dropOutcome(of: .shelf(app(0), page: a), at: .outside, on: a, writable: false) == .refused(.readOnly))
        #expect(library.dropOutcome(of: .outside([app(90)]), at: .cell(0), on: c, writable: false) == .refused(.readOnly))
        #expect(library.dropOutcome(of: .shelf(app(0), page: a), at: .shelf, on: a, writable: false) == .nothing)
    }
}

struct DropPreviewTests {
    let library = fixture()

    @Test func thePickedUpIconLeavesItsCellAndTheGapFollowsThePointer() {
        let page = library.pages[0]
        let source = DragSource.shelf(app(0), page: a)
        let over3 = library.dropPreview(of: source, at: .cell(3), on: page, outcome: library.dropOutcome(of: source, at: .cell(3), on: a, writable: true))
        #expect(over3 == [app(1), app(2), app(3), nil, app(4), app(5)])
        let away = library.dropPreview(of: source, at: .shelf, on: page, outcome: .nothing)
        #expect(away == [app(1), app(2), app(3), app(4), app(5)])
        let home = library.dropPreview(of: source, at: .cell(0), on: page, outcome: .nothing)
        #expect(home == [nil, app(1), app(2), app(3), app(4), app(5)])
    }

    @Test func outsideAppsOpenOneGapEach() {
        let page = library.pages[2]
        let source = DragSource.outside([app(90), app(91)])
        let preview = library.dropPreview(of: source, at: .cell(0), on: page, outcome: library.dropOutcome(of: source, at: .cell(0), on: c, writable: true))
        #expect(preview == [nil, nil, app(40), app(41)])
    }

    @Test func aRefusedDropOpensNoGap() {
        let page = library.pages[1]
        let source = DragSource.outside([app(90)])
        #expect(library.dropPreview(of: source, at: .cell(4), on: page, outcome: .refused(.full)) == page.items)
    }

    @Test func anotherPagesIconOpensAGapHere() {
        let page = library.pages[2]
        let source = DragSource.shelf(app(0), page: a)
        let preview = library.dropPreview(of: source, at: .cell(1), on: page, outcome: library.dropOutcome(of: source, at: .cell(1), on: c, writable: true))
        #expect(preview == [app(40), nil, app(41)])
    }
}

struct DragDwellTests {
    @Test func turnsAfterTheHoldAndAgainWhileTheBandLeadsOn() {
        var dwell = DragDwell()
        #expect(dwell.update(.flip(2), at: 0) == nil)
        #expect(dwell.update(.flip(2), at: 0.49) == nil)
        #expect(dwell.update(.flip(2), at: 0.5) == 2)
        #expect(dwell.update(.flip(3), at: 0.55) == nil)
        #expect(dwell.update(.flip(3), at: 1.06) == 3)
    }

    @Test func leavingTheZoneRestartsTheHold() {
        var dwell = DragDwell()
        _ = dwell.update(.flip(1), at: 0)
        #expect(dwell.update(.cell(3), at: 0.3) == nil)
        #expect(dwell.update(.flip(1), at: 0.4) == nil)
        #expect(dwell.update(.flip(1), at: 0.8) == nil)
        #expect(dwell.update(.flip(1), at: 0.9) == 1)
    }

    @Test func aDifferentZoneRestartsTheHold() {
        var dwell = DragDwell()
        _ = dwell.update(.flip(0), at: 0)
        #expect(dwell.update(.flip(2), at: 0.6) == nil)
        #expect(dwell.update(.flip(2), at: 1.1) == 2)
    }
}
