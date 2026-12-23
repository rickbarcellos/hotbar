import Foundation
import HotbarCore
import Testing

private let mail = AppRef(bundleID: "com.example.mail", path: "/Applications/Mail.app")
private let notes = AppRef(bundleID: "com.example.notes", path: "/Applications/Notes.app")
private let music = AppRef(bundleID: "com.example.music", path: "/Applications/Music.app")
private let chess = AppRef(bundleID: "com.example.chess", path: "/Applications/Chess.app")

private func organized(_ version: Organize.Version = .mostUsed) throws -> Onboarding.Draft.Organized {
    let pages = [Page(title: "Everyday", items: [mail, notes]), Page(title: "Work", items: [music]), Page(title: "Media", items: [chess])]
    return .init(version: version, basis: .usage, arrangement: try PageArrangement(pages: pages))
}

/// What the library and the draft's `written` hold as First page's answers go in, one after another.
private struct FirstPageRun {
    var library = Onboarding.startingLibrary()
    var written: [PageID]?

    mutating func answer(_ answer: Onboarding.Answer) throws {
        let edits = Onboarding.edits(for: answer, in: library, written: written)
        written = Onboarding.written(by: edits, in: library, before: written)
        for edit in edits { try library.apply(edit) }
        #expect(invariantViolation(library) == nil)
        #expect(Onboarding.edits(for: answer, in: library, written: written).isEmpty)
    }

    /// Titles and apps, which is what's on screen; the first page's id differs.
    var shown: [String] { FirstPageRun.shown(library.pages) }

    static func shown(_ pages: [Page]) -> [String] {
        pages.map { "\($0.title): " + $0.items.map(\.bundleID).joined(separator: " ") }
    }
}

struct FirstPageScreenTests {
    @Test func aPickLeadsToItsScreen() {
        #expect(Onboarding.screen(for: .mostUsed) == .pages)
        #expect(Onboarding.screen(for: .allApps) == .pages)
        #expect(Onboarding.screen(for: .own) == .own)
    }

    @Test func aFreshDraftStartsOnTheOffer() {
        #expect(Onboarding.Draft().firstPageScreen == .offer)
    }

    @Test func theScreenLeftIsTheOneShownAgain() throws {
        #expect(Onboarding.Draft(title: "Work", screen: .offer).firstPageScreen == .offer)
        #expect(Onboarding.Draft(screen: .own).firstPageScreen == .own)
        #expect(Onboarding.Draft(screen: .pages, organized: try organized()).firstPageScreen == .pages)
        #expect(Onboarding.Draft(screen: .pages).firstPageScreen == .offer)
    }

    @Test func continueWaitsForAPickThenAName() throws {
        let library = Onboarding.startingLibrary()
        let canContinue = { Onboarding.canContinue(.firstPage, library: library, draft: $0) }
        #expect(!canContinue(.init(screen: .offer)))
        #expect(!canContinue(.init(title: "Work", screen: .offer)))
        for pick in PagesPick.allCases { #expect(canContinue(.init(pick: pick, screen: .offer))) }
        #expect(canContinue(.init(pick: .mostUsed, screen: .pages, organized: try organized())))
        #expect(!canContinue(.init(pick: .own, screen: .own)))
        #expect(canContinue(.init(title: "Work", pick: .own, screen: .own)))
    }

    @Test func skipShowsOnlyOnShortcutsAndTheOffer() throws {
        for step in OnboardingStep.allCases {
            #expect(Onboarding.canSkip(step, draft: .init()) == (step == .shortcut || step == .firstPage))
        }
        #expect(!Onboarding.canSkip(.firstPage, draft: .init(screen: .own)))
        #expect(!Onboarding.canSkip(.firstPage, draft: .init(screen: .pages, organized: try organized())))
        #expect(Onboarding.canSkip(.shortcut, draft: .init(screen: .own)))
    }

    @Test func theDraftKeepsItsPagesThroughAQuit() throws {
        var draft = Onboarding.Draft(pick: .allApps, screen: .pages, organized: try organized(.allApps), written: [PageID(rawValue: "one")])
        #expect(Onboarding.Draft(stored: draft.stored) == draft)
        draft.organized?.arrangement.remove(mail)
        let resumed = Onboarding.Draft(stored: draft.stored)
        #expect(resumed.organized?.arrangement.pages == draft.organized?.arrangement.pages)
        #expect(resumed.organized?.arrangement.lastChange == nil)
    }

    /// Written by 1.0.5, which knew one First page.
    @Test func aDraftFromBeforeStillDecodes() {
        let past = #"{"title":"Work","apps":[{"bundleID":"com.example.mail","path":"\/Applications\/Mail.app"}],"icon":"tide","opacity":0.8,"numberKeys":false}"#
        let draft = Onboarding.Draft(stored: Data(past.utf8))
        #expect(draft == Onboarding.Draft(title: "Work", apps: [mail], icon: .tide, opacity: 0.8, numberKeys: false))
        #expect(draft.firstPageScreen == .own)
        #expect(Onboarding.Draft(stored: Data(#"{"title":"","apps":[]}"#.utf8)).firstPageScreen == .offer)
    }
}

struct FirstPageAnswerTests {
    @Test func thePagesOnScreenBecomeTheLibrarys() throws {
        var run = FirstPageRun()
        let first = run.library.pages[0].id
        let pages = try organized().arrangement.pages
        try run.answer(.pages(pages))
        #expect(run.shown == FirstPageRun.shown(pages))
        #expect(run.library.pages.map(\.id) == [first] + pages.dropFirst().map(\.id))
        #expect(run.written == run.library.pages.map(\.id))
    }

    @Test func answeringAgainThenSkippingLeavesExactlyWhatsOnScreen() throws {
        var run = FirstPageRun()
        var arrangement = try organized().arrangement
        try run.answer(.pages(arrangement.pages))
        let mine = Page(title: "Mine", items: [mail, chess])
        try run.library.apply(.addPage(mine))

        arrangement.move(mail, to: arrangement.pages[1].id)
        arrangement.removePage()
        arrangement.addPage()
        arrangement.add(notes)
        try run.answer(.pages(arrangement.pages))
        #expect(run.shown == FirstPageRun.shown(arrangement.pages + [mine]))
        #expect(run.library.pages.last == mine)

        try run.answer(.skipFirstPage)
        #expect(run.shown == ["Untitled: ", "Mine: com.example.mail com.example.chess"])
        #expect(run.library.pages.last == mine)
        #expect(run.written == [run.library.pages[0].id])
    }

    @Test func makingTheirOwnReplacesTheOrganizedPages() throws {
        var run = FirstPageRun()
        try run.answer(.pages(try organized().arrangement.pages))
        try run.answer(.firstPage(title: "Work", apps: [notes]))
        #expect(run.shown == ["Work: com.example.notes"])
        try run.answer(.pages(try organized().arrangement.pages))
        #expect(run.library.pages.count == 3)
    }

    @Test func aPageFromSettingsStaysWhereverItWasPut() throws {
        var run = FirstPageRun()
        try run.answer(.pages(try organized().arrangement.pages))
        let mine = Page(title: "Mine", items: [mail])
        try run.library.apply(.addPage(mine, at: 0))
        #expect(Onboarding.otherPages(in: run.library, written: run.written) == [mine])
        try run.answer(.skipFirstPage)
        #expect(run.shown == ["Mine: com.example.mail", "Untitled: "])
        #expect(run.library.pages[0] == mine)

        try run.answer(.pages(try organized().arrangement.pages))
        let between = Page(title: "Between")
        try run.library.apply(.addPage(between, at: 2))
        let pages = try organized().arrangement.pages
        try run.answer(.pages(pages))
        #expect(run.shown == FirstPageRun.shown([mine] + pages + [between]))
    }

    @Test func pagesRemovedInSettingsComeBackWithTheNextAnswer() throws {
        var run = FirstPageRun()
        let pages = try organized().arrangement.pages
        try run.answer(.pages(pages))
        try run.library.apply(.removePage(run.library.pages[0].id))
        try run.answer(.pages(pages))
        #expect(run.shown == FirstPageRun.shown(pages))

        let mine = Page(title: "Mine")
        try run.library.apply(.addPage(mine))
        for page in run.library.pages where page.id != mine.id { try run.library.apply(.removePage(page.id)) }
        try run.answer(.skipFirstPage)
        #expect(run.shown == ["Untitled: ", "Mine: "])
    }

    @Test func aPageKeepsTheShortcutRecordedOnIt() throws {
        var run = FirstPageRun()
        let pages = try organized().arrangement.pages
        try run.answer(.pages(pages))
        let shortcut = Shortcut(keyCode: 0x12, modifiers: [.option, .command])
        try run.library.apply(.setPageShortcut(pages[1].id, shortcut))
        try run.answer(.pages(Array(pages.prefix(2))))
        #expect(run.library.pages.map(\.shortcut) == [nil, shortcut])
    }
}
