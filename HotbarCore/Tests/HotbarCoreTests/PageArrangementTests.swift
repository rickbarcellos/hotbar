import Foundation
import Testing
import HotbarCore

private let mail = AppRef(bundleID: "com.example.mail", path: "/Applications/Mail.app")
private let notes = AppRef(bundleID: "com.example.notes", path: "/Applications/Notes.app")
private let music = AppRef(bundleID: "com.example.music", path: "/Applications/Music.app")
private let chess = AppRef(bundleID: "com.example.chess", path: "/Applications/Chess.app")
private let daily = Page(id: PageID(rawValue: "daily"), title: "Everyday", items: [mail, notes, music])
private let work = Page(id: PageID(rawValue: "work"), title: "Work", items: [chess])
private let full = Page(id: PageID(rawValue: "full"), title: "Full",
                        items: (0..<24).map { AppRef(bundleID: "app.\($0)", path: "/Applications/App \($0).app") })

private func arrangement(_ pages: [Page] = [daily, work, full]) throws -> PageArrangement {
    try PageArrangement(pages: pages)
}

/// The edit reports the change, and Undo puts the pages and the page shown back.
private func expectUndo(of change: PageArrangement.Change, in start: PageArrangement,
                        sourceLocation: SourceLocation = #_sourceLocation, _ edit: (inout PageArrangement) -> Void) -> PageArrangement {
    var edited = start
    edit(&edited)
    #expect(edited.lastChange == change, sourceLocation: sourceLocation)
    #expect(edited.pages != start.pages, sourceLocation: sourceLocation)
    #expect((try? Library(pages: edited.pages)).flatMap(invariantViolation) == nil, sourceLocation: sourceLocation)
    var undone = edited
    let took = undone.undo()
    #expect(took, sourceLocation: sourceLocation)
    #expect(undone == start, sourceLocation: sourceLocation)
    return edited
}

private func expectRefused(_ start: PageArrangement, sourceLocation: SourceLocation = #_sourceLocation, _ edit: (inout PageArrangement) -> Bool) {
    var edited = start
    let changed = edit(&edited)
    #expect(!changed, sourceLocation: sourceLocation)
    #expect(edited == start, sourceLocation: sourceLocation)
}

struct PageArrangementTests {
    @Test func itStartsOnTheFirstPageWithNothingToUndo() throws {
        let start = try arrangement()
        #expect(start.page == daily)
        #expect(start.lastChange == nil)
        expectRefused(start) { $0.undo() }
    }

    @Test func itTakesOnlyPagesALibraryTakes() {
        #expect(throws: EditError.noPages) { try PageArrangement(pages: []) }
        #expect(throws: EditError.duplicatePage(daily.id)) { try PageArrangement(pages: [daily, daily]) }
    }

    @Test func anAppMovesWithinThePage() throws {
        let start = try arrangement()
        let first = expectUndo(of: .reordered(music), in: start) { $0.drop(music, at: 0) }
        #expect(first.page.items == [music, mail, notes])
        let end = expectUndo(of: .reordered(mail), in: start) { $0.drop(mail, at: 20) }
        #expect(end.page.items == [notes, music, mail])
        expectRefused(start) { $0.drop(notes, at: 1) }
        expectRefused(start) { $0.drop(chess, at: 0) }
    }

    @Test func anAppMovesToTheEndOfAnotherPage() throws {
        let start = try arrangement()
        let moved = expectUndo(of: .moved(notes, to: "Work"), in: start) { $0.move(notes, to: work.id) }
        #expect(moved.pages.map(\.items) == [[mail, music], [chess, notes], full.items])
        #expect(moved.selected == daily.id)
        expectRefused(start) { $0.move(notes, to: full.id) }
        expectRefused(start) { $0.move(notes, to: daily.id) }
        expectRefused(start) { $0.move(notes, to: PageID(rawValue: "gone")) }
    }

    @Test func anAppComesOffAndGoesOn() throws {
        let start = try arrangement()
        let removed = expectUndo(of: .removed(mail), in: start) { $0.remove(mail) }
        #expect(removed.page.items == [notes, music])
        let added = expectUndo(of: .added(chess), in: start) { $0.add(chess) }
        #expect(added.page.items == [mail, notes, music, chess])
        expectRefused(start) { $0.remove(chess) }
        expectRefused(start) { $0.add(mail) }
    }

    @Test func aFullPageTakesNoMore() throws {
        var start = try arrangement()
        start.select(full.id)
        expectRefused(start) { $0.add(chess) }
    }

    @Test func aPageIsRenamed() throws {
        let start = try arrangement()
        let renamed = expectUndo(of: .renamed("Everyday"), in: start) { $0.rename("  Daily ") }
        #expect(renamed.page.title == "Daily")
        expectRefused(start) { $0.rename("  ") }
        expectRefused(start) { $0.rename("Everyday") }
    }

    @Test func aNewPageIsShownAndReadyToName() throws {
        let start = try arrangement()
        var added = expectUndo(of: .addedPage, in: start) { $0.addPage() }
        #expect(added.pages.count == 4)
        #expect(added.page.title == "Untitled")
        #expect(added.page.items.isEmpty)
        #expect(added.typedName == "Untitled")
        added.typedName = "Travel"
        added.finishNaming()
        #expect(added.page.title == "Travel")
        #expect(added.lastChange == .renamed("Untitled"))
    }

    @Test func removingAPageShowsItsNeighbor() throws {
        var start = try arrangement()
        let first = expectUndo(of: .removedPage("Everyday"), in: start) { $0.removePage() }
        #expect(first.pages == [work, full])
        #expect(first.selected == work.id)
        start.select(full.id)
        let last = expectUndo(of: .removedPage("Full"), in: start) { $0.removePage() }
        #expect(last.selected == work.id)
    }

    @Test func theOnlyPageStays() throws {
        expectRefused(try arrangement([daily])) { $0.removePage() }
    }

    @Test func undoTakesBackOneChangeAtATime() throws {
        let start = try arrangement()
        var edited = start
        edited.remove(mail)
        edited.select(work.id)
        edited.rename("Office")
        edited.move(chess, to: daily.id)
        #expect(edited.lastChange == .moved(chess, to: "Everyday"))
        edited.select(full.id)
        edited.undo()
        #expect(edited.selected == work.id)
        #expect(edited.lastChange == .renamed("Work"))
        edited.undo()
        #expect(edited.lastChange == .removed(mail))
        edited.undo()
        #expect(edited == start)
    }

    @Test func aTypedNameIsKeptByWhateverComesNext() throws {
        let edits: [(inout PageArrangement) -> Void] = [
            { $0.select(work.id) }, { $0.addPage() }, { $0.remove(mail) }, { $0.add(chess) }, { $0.drop(mail, at: 2) },
            { $0.move(mail, to: work.id) },
        ]
        for edit in edits {
            var typing = try arrangement()
            typing.startNaming()
            typing.typedName = "Daily"
            edit(&typing)
            #expect(typing.pages[0].title == "Daily")
        }
    }

    @Test func droppingOrUndoingATypedNameKeepsTheOldOne() throws {
        let start = try arrangement()
        var typing = start
        typing.startNaming()
        #expect(typing.typedName == "Everyday")
        typing.typedName = nil
        #expect(typing == start)
        typing.startNaming()
        typing.typedName = "Daily"
        typing.undo()
        #expect(typing == start)
    }

    @Test func thePreviewOpensAGapOnlyOverTheGrid() throws {
        let start = try arrangement()
        #expect(start.preview(moving: music, over: 0) == [nil, mail, notes])
        #expect(start.preview(moving: mail, over: 9) == [notes, music, nil])
        #expect(start.preview(moving: notes, over: 1) == [mail, nil, music])
        #expect(start.preview(moving: notes, over: nil) == [mail, music])
    }

    @Test func aQuitKeepsThePagesAndForgetsTheRest() throws {
        var edited = try arrangement()
        edited.select(work.id)
        edited.add(mail)
        edited.startNaming()
        let stored = try JSONDecoder().decode(PageArrangement.self, from: JSONEncoder().encode(edited))
        #expect(stored.pages == edited.pages)
        #expect(stored.selected == work.id)
        #expect(stored.lastChange == nil)
        #expect(stored.typedName == nil)
    }
}
