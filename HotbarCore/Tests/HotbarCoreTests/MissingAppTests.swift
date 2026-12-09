import Foundation
import Testing
import HotbarCore

private let granola = AppRef(bundleID: "com.granola.app", path: "/Applications/Granola.app")
private let moved = AppRef(bundleID: "com.granola.app", path: "/Users/rick/Apps/Granola.app")
private let notes = AppRef(bundleID: "com.apple.Notes", path: "/System/Applications/Notes.app")
private let a = PageID(rawValue: "a")
private let b = PageID(rawValue: "b")

struct RelinkOfferTests {
    @Test func oneOtherCopyIsOfferedByPath() {
        #expect(Relink(missing: granola, copies: [moved.path]) == .use(moved))
    }

    @Test func theMissingPathItselfAndRepeatsDoNotCount() {
        #expect(Relink(missing: granola, copies: [granola.path, moved.path, moved.path + "/"]) == .use(moved))
    }

    @Test func noneOrSeveralLeaveItToTheUser() {
        #expect(Relink(missing: granola, copies: []) == .locate)
        #expect(Relink(missing: granola, copies: [granola.path]) == .locate)
        #expect(Relink(missing: granola, copies: [moved.path, "/Volumes/Backup/Granola.app"]) == .locate)
    }
}

struct RelinkEditTests {
    @Test func pointsEveryPageAtTheNewCopyInPlace() throws {
        var library = try Library(pages: [Page(id: a, title: "A", items: [notes, granola]), Page(id: b, title: "B", items: [granola])])
        try library.apply(.relinkApp(granola, to: moved))
        #expect(library.pages.map(\.items) == [[notes, moved], [moved]])
    }

    @Test func aPageThatAlreadyHoldsTheNewPathDropsTheOldEntry() throws {
        var library = try Library(pages: [Page(id: a, title: "A", items: [granola, notes, moved]), Page(id: b, title: "B", items: [granola])])
        try library.apply(.relinkApp(granola, to: moved))
        #expect(library.pages.map(\.items) == [[notes, moved], [moved]])
    }

    @Test func runningItAgainChangesNothingMoreAndAnUnknownAppIsAnError() throws {
        var library = try Library(pages: [Page(id: a, title: "A", items: [granola])])
        try library.apply(.relinkApp(granola, to: moved))
        let once = library
        #expect(throws: EditError.appNotFound(granola)) { try library.apply(.relinkApp(granola, to: moved)) }
        #expect(library == once)
    }

    @Test func aNewBundleIDAtTheSamePathReplacesTheEntry() throws {
        let renamed = AppRef(bundleID: "com.granola.next", path: granola.path)
        var library = try Library(pages: [Page(id: a, title: "A", items: [granola, notes])])
        try library.apply(.relinkApp(granola, to: renamed))
        #expect(library.pages[0].items == [renamed, notes])
    }
}
