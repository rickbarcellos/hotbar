import Foundation
import HotbarCore
import Testing

struct CompanionPageTests {
    let work = Page(id: PageID(rawValue: "work"), title: "Work", shortcut: Shortcut(keyCode: 13, modifiers: [.option, .control]))
    let design = Page(id: PageID(rawValue: "design"), title: "Design")
    let app = "com.example.Editor"

    private func paired() throws -> Library {
        var settings = Settings()
        settings.companionPages = [app: design.id]
        return try Library(pages: [work, design], toggleShortcut: .legacyToggle, settings: settings)
    }

    @Test func onlyAnEligibleOpenReadsTheFrontApp() throws {
        var library = try paired()
        var reads = 0
        func open(_ trigger: Trigger = .hotkey, shown: Bool = false) -> Int? {
            library.companionPageIndex(for: trigger, shelfIsShown: shown) {
                reads += 1
                return app
            }
        }
        #expect(open(.dock) == nil)
        #expect(open(.reopenOther) == nil)
        #expect(open(.pageShortcut) == nil)
        #expect(open(.hotkey, shown: true) == nil)
        var settings = library.settings
        settings.globalShortcuts = false
        try library.apply(.setSettings(settings))
        #expect(open() == nil)
        settings.globalShortcuts = true
        try library.apply(.setSettings(settings))
        try library.apply(.setToggleShortcut(nil))
        #expect(open() == nil)
        try library.apply(.setToggleShortcut(.legacyToggle))
        try library.apply(.removePage(work.id))
        #expect(open() == nil)
        try library.apply(.addPage(work))
        settings.companionPages.removeAll()
        try library.apply(.setSettings(settings))
        #expect(open() == nil)
        #expect(reads == 0)
        library = try paired()
        #expect(open() == 1)
        #expect(reads == 1)
    }

    @Test func anUnpairedAppKeepsTheLastManualChoice() throws {
        let library = try paired()
        var state = ShelfState.hidden(lastDismissal: nil)
        var last = 0
        func press(_ trigger: Trigger, app: String?, explicit: Int? = nil) -> TriggerOutcome {
            let index = explicit ?? library.companionPageIndex(for: trigger, shelfIsShown: state.isShown) { app } ?? last
            let outcome = state.trigger(trigger, page: library.pages[index].id, at: 0)
            if outcome == .show || outcome == .switchPage { last = index }
            return outcome
        }
        #expect(press(.hotkey, app: app) == .show)
        #expect(state == .shown(Shown(page: design.id, trigger: .hotkey)))
        let selected = state.select(work.id)
        #expect(selected)
        last = 0
        #expect(press(.hotkey, app: app) == .hide)
        for id in [nil, "", "com.example.Browser"] {
            #expect(press(.hotkey, app: id) == .show)
            #expect(state == .shown(Shown(page: work.id, trigger: .hotkey)))
            let dismissed = state.dismiss(.esc)
            #expect(dismissed)
        }
        #expect(press(.dock, app: app) == .show)
        #expect(last == 0)
        let dismissed = state.dismiss(.esc)
        #expect(dismissed)
        #expect(press(.hotkey, app: app) == .show)
        #expect(press(.pageShortcut, app: app, explicit: 0) == .switchPage)
        #expect(last == 0)
        #expect(press(.pageShortcut, app: app, explicit: 0) == .hide)
        #expect(press(.pageShortcut, app: app, explicit: 0) == .show)
        #expect(state == .shown(Shown(page: work.id, trigger: .pageShortcut)))
    }

    @Test func followsIdentityAcrossEditsAndReload() throws {
        var library = try paired()
        try library.apply(.movePage(design.id, to: 0))
        try library.apply(.renamePage(design.id, title: "Work"))
        library = try LibraryCodec.decode(LibraryCodec.encode(library)).library
        #expect(library.companionPageIndex(for: .hotkey, shelfIsShown: false) { app } == 0)
        var settings = library.settings
        settings.companionPages[app] = work.id
        settings.companionPages["com.example.Second"] = work.id
        try library.apply(.setSettings(settings))
        #expect(library.companionPageIndex(for: .hotkey, shelfIsShown: false) { app } == 1)
        settings.companionPages[app] = nil
        try library.apply(.setSettings(settings))
        #expect(library.settings.companionPages == ["com.example.Second": work.id])
        try library.apply(.removePage(work.id))
        try library.apply(.addPage(work))
        #expect(library.settings.companionPages.isEmpty)
        #expect(library.pageShortcuts == [nil, work.shortcut])
        #expect(library.toggleShortcut == .legacyToggle)
    }

    @Test func staleAndMalformedPairsDoNotDiscardTheLibrary() throws {
        let json = """
            {"schema":2,"pages":[{"id":"work","title":"Work","items":[]},{"id":"design","title":"Design","items":[]}],
             "settings":{"opacity":0.7,"companionPages":{"com.example.Editor":"design","":"work","removed":"gone","bad":42}}}
            """
        var library = try LibraryCodec.decode(Data(json.utf8)).library
        #expect(library.settings.companionPages == [app: design.id])
        #expect(library.settings.opacity == 0.7)
        #expect(library.pageShortcuts == [nil, nil])
        #expect(library.toggleShortcut == nil)
        let before = library.settings
        try library.apply(.removePage(design.id))
        try library.apply(.setSettings(before))
        #expect(library.settings.companionPages.isEmpty)
    }

    @Test(arguments: [1, 2])
    func oldLibrariesStayOptedOut(schema: Int) throws {
        let json = """
            {"schema":\(schema),"pages":[{"id":"work","title":"Work","items":[]},{"id":"design","title":"Design","items":[]}]}
            """
        let library = try LibraryCodec.decode(Data(json.utf8)).library
        #expect(library.settings.companionPages.isEmpty)
        #expect(library.toggleShortcut == (schema == 1 ? .legacyToggle : nil))
        let bytes = try LibraryCodec.encode(library)
        #expect(!String(decoding: bytes, as: UTF8.self).contains("companionPages"))
        #expect(try LibraryCodec.decode(bytes).library == library)
    }
}
