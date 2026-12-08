import Foundation
import Testing
import HotbarCore

private let safari = AppRef(bundleID: "com.apple.Safari", path: "/Applications/Safari.app")
private let notes = AppRef(bundleID: "com.apple.Notes", path: "/System/Applications/Notes.app")
private let mail = AppRef(bundleID: "com.apple.mail", path: "/System/Applications/Mail.app")
private let toggle = Shortcut(keyCode: 4, modifiers: [.control, .option, .command])
private let pageOne = Shortcut(keyCode: 18, modifiers: [.option, .command])

private func app(_ n: Int) -> AppRef {
    AppRef(bundleID: "test.app\(n)", path: "/Applications/App \(n).app")
}

private func page(_ id: String, _ items: [AppRef] = [], shortcut: Shortcut? = nil) -> Page {
    Page(id: PageID(rawValue: id), title: id, items: items, shortcut: shortcut)
}

private let a = PageID(rawValue: "a")
private let b = PageID(rawValue: "b")

struct LibraryInvariantTests {
    @Test func rejectsALibraryWithNoPages() {
        #expect(throws: EditError.noPages) { try Library(pages: []) }
    }

    @Test func rejectsTwoPagesWithTheSameID() {
        #expect(throws: EditError.duplicatePage(a)) { try Library(pages: [page("a"), page("a")]) }
    }

    @Test func rejectsTheSameAppTwiceOnAPage() {
        #expect(throws: EditError.duplicateApp(safari.path, page: a)) {
            try Library(pages: [page("a", [safari, notes, safari])])
        }
    }

    @Test func allowsTheSameAppOnDifferentPages() throws {
        let library = try Library(pages: [page("a", [safari]), page("b", [safari])])
        #expect(library.pages.map(\.items) == [[safari], [safari]])
    }

    @Test func holdsTwentyFourAppsAndNoMore() throws {
        _ = try Library(pages: [page("a", (1...24).map(app))])
        #expect(throws: EditError.pageFull(a)) { try Library(pages: [page("a", (1...25).map(app))]) }
    }

    @Test func rejectsAPageShortcutThatIsTheToggleShortcut() {
        #expect(throws: EditError.shortcutTaken(toggle)) {
            try Library(pages: [page("a", shortcut: toggle)], toggleShortcut: toggle)
        }
    }

    @Test func rejectsTwoPagesWithTheSameShortcut() {
        #expect(throws: EditError.shortcutTaken(pageOne)) {
            try Library(pages: [page("a", shortcut: pageOne), page("b", shortcut: pageOne)])
        }
    }
}

private func fixture() -> Library {
    try! Library(pages: [page("a", [safari, notes]), page("b")], toggleShortcut: toggle)
}

struct LibraryEditTests {
    @Test func addsAPageAtTheEndOrAtAnIndex() throws {
        var library = fixture()
        try library.apply(.addPage(page("c")))
        try library.apply(.addPage(page("d"), at: 0))
        #expect(library.pages.map(\.id.rawValue) == ["d", "a", "b", "c"])
    }

    @Test func removesAPageButNeverTheLastOne() throws {
        var library = fixture()
        try library.apply(.removePage(a))
        #expect(library.pages.map(\.id) == [b])
        #expect(throws: EditError.noPages) { try library.apply(.removePage(b)) }
        #expect(library.pages.map(\.id) == [b])
    }

    @Test func renamesAPage() throws {
        var library = fixture()
        try library.apply(.renamePage(b, title: "Dev"))
        #expect(library.page(b)?.title == "Dev")
    }

    @Test func movesAPage() throws {
        var library = fixture()
        try library.apply(.movePage(a, to: 1))
        #expect(library.pages.map(\.id) == [b, a])
    }

    @Test func addsAnAppAtTheEndOrAtAnIndex() throws {
        var library = fixture()
        try library.apply(.addApp(mail, page: a))
        try library.apply(.addApp(app(1), page: a, at: 0))
        #expect(library.page(a)?.items == [app(1), safari, notes, mail])
    }

    @Test func refusesAnAppAlreadyOnThePage() {
        var library = fixture()
        let copy = AppRef(bundleID: "com.apple.Safari.other", path: safari.path)
        #expect(throws: EditError.duplicateApp(safari.path, page: a)) { try library.apply(.addApp(copy, page: a)) }
    }

    @Test func refusesATwentyFifthApp() throws {
        var library = fixture()
        for n in 1...22 { try library.apply(.addApp(app(n), page: a)) }
        #expect(library.page(a)?.items.count == 24)
        #expect(throws: EditError.pageFull(a)) { try library.apply(.addApp(mail, page: a)) }
    }

    @Test func removesAnApp() throws {
        var library = fixture()
        try library.apply(.removeApp(safari, page: a))
        #expect(library.page(a)?.items == [notes])
        #expect(throws: EditError.appNotFound(safari)) { try library.apply(.removeApp(safari, page: a)) }
    }

    @Test func movesAnAppWithinAPage() throws {
        var library = fixture()
        try library.apply(.moveApp(safari, from: a, to: a, at: 1))
        #expect(library.page(a)?.items == [notes, safari])
    }

    @Test func movesAnAppToAnotherPage() throws {
        var library = fixture()
        try library.apply(.moveApp(notes, from: a, to: b, at: 0))
        #expect(library.page(a)?.items == [safari])
        #expect(library.page(b)?.items == [notes])
    }

    @Test func refusesAMoveOntoAFullPage() throws {
        var library = fixture()
        for n in 1...24 { try library.apply(.addApp(app(n), page: b)) }
        let before = library
        #expect(throws: EditError.pageFull(b)) { try library.apply(.moveApp(safari, from: a, to: b, at: 0)) }
        #expect(library == before)
    }

    @Test func setsShortcutsAndRefusesATakenOne() throws {
        var library = fixture()
        try library.apply(.setPageShortcut(a, pageOne))
        #expect(library.page(a)?.shortcut == pageOne)
        #expect(throws: EditError.shortcutTaken(pageOne)) { try library.apply(.setPageShortcut(b, pageOne)) }
        #expect(throws: EditError.shortcutTaken(pageOne)) { try library.apply(.setToggleShortcut(pageOne)) }
        try library.apply(.setToggleShortcut(nil))
        #expect(library.toggleShortcut == nil)
    }

    @Test func setsAColorway() throws {
        var library = fixture()
        try library.apply(.setColorway(b, .fern))
        #expect(library.page(b)?.colorway == .fern)
    }

    @Test func reportsAMissingPageOrABadIndexAndChangesNothing() {
        var library = fixture()
        let before = library
        let missing = PageID(rawValue: "missing")
        #expect(throws: EditError.pageNotFound(missing)) { try library.apply(.renamePage(missing, title: "x")) }
        #expect(throws: EditError.indexOutOfRange(5)) { try library.apply(.addApp(mail, page: a, at: 5)) }
        #expect(throws: EditError.indexOutOfRange(-1)) { try library.apply(.movePage(a, to: -1)) }
        #expect(library == before)
    }
}
