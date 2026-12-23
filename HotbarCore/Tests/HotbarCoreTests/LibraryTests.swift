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

    @Test func theIconTakesThePagesColorOrElseTheOneFromSettings() throws {
        var library = fixture()
        try library.apply(.setSettings(Settings(icon: .graphite)))
        try library.apply(.setColorway(b, .fern))
        #expect(library.pages.map(library.iconColorway) == [.graphite, .fern])
        try library.apply(.setColorway(b, .original))
        #expect(library.iconColorway(on: library.pages[1]) == .original)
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

private func optionCommand(_ keyCode: UInt16) -> Shortcut {
    Shortcut(keyCode: keyCode, modifiers: [.option, .command])
}

private func pages(_ count: Int) -> [Page] {
    (0..<count).map { page("p\($0)") }
}

struct PositionalShortcutTests {
    @Test func pagesWithoutTheirOwnGetOptionCommandDigitsInPageOrder() throws {
        let library = try Library(pages: pages(9))
        let positional = Library.positionalShortcuts(library.pages, toggle: library.toggleShortcut)
        #expect(positional == [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19].map(optionCommand))
    }

    @Test func theTenthPageOnGetsNone() throws {
        let library = try Library(pages: pages(11))
        let positional = Library.positionalShortcuts(library.pages, toggle: library.toggleShortcut)
        #expect(positional.count == 11)
        #expect(positional[8] == optionCommand(0x19))
        #expect(positional[9] == nil)
        #expect(positional[10] == nil)
    }

    @Test func aPagesOwnShortcutWinsOverItsPosition() throws {
        let own = Shortcut(keyCode: 0x02, modifiers: [.control, .command])
        let library = try Library(pages: [page("a"), page("b", shortcut: own), page("c")])
        let positional = Library.positionalShortcuts(library.pages, toggle: library.toggleShortcut)
        #expect(positional == [optionCommand(0x12), own, optionCommand(0x14)])
    }

    @Test func aPositionalDefaultAnotherPageOwnsIsSkipped() throws {
        let library = try Library(pages: [page("a"), page("b"), page("c", shortcut: pageOne)])
        let positional = Library.positionalShortcuts(library.pages, toggle: library.toggleShortcut)
        #expect(positional == [nil, optionCommand(0x13), pageOne])
    }

    @Test func aPositionalDefaultThatIsTheToggleIsSkipped() throws {
        let library = try Library(pages: [page("a"), page("b")], toggleShortcut: optionCommand(0x13))
        let positional = Library.positionalShortcuts(library.pages, toggle: library.toggleShortcut)
        #expect(positional == [optionCommand(0x12), nil])
    }

    @Test func eachPageShortcutIsDistinct() throws {
        let library = try Library(pages: [page("a"), page("b", shortcut: optionCommand(0x12)), page("c")] + pages(8), toggleShortcut: toggle)
        let positional = Library.positionalShortcuts(library.pages, toggle: library.toggleShortcut)
        let assigned = positional.compactMap { $0 }
        #expect(Set(assigned).count == assigned.count)
        #expect(!assigned.contains(toggle))
    }
}

struct PageShortcutTests {
    @Test func aPageWithoutAShortcutHasNone() throws {
        let library = try Library(pages: [page("a"), page("b", shortcut: pageOne)])
        #expect(library.pageShortcuts == [nil, pageOne])
    }

    @Test func anAddedPageGetsNoShortcutAndLeavesTheOthers() throws {
        var library = try Library(pages: [page("a", shortcut: optionCommand(0x12))], toggleShortcut: optionCommand(0x13))
        let added = Page.added()
        try library.apply(.addPage(added))
        #expect(added.title == "Untitled" && added.items.isEmpty)
        #expect(library.pageShortcuts == [optionCommand(0x12), nil])
        #expect(library.toggleShortcut == optionCommand(0x13))
    }

    @Test func anAddedPageGetsNoneEvenWithEveryDigitFree() throws {
        var library = try Library(pages: [page("a")])
        try library.apply(.addPage(Page.added()))
        #expect(library.pageShortcuts == [nil, nil])
    }
}
