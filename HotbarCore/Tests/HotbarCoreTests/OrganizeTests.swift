import Foundation
import Testing
@testable import HotbarCore

private func ref(_ name: String) -> AppRef {
    AppRef(bundleID: "com.example.\(name)", path: "/Applications/\(name).app")
}

private func app(_ name: String, _ category: String? = nil, days: Int = 0, last: Date? = nil) -> InstalledApp {
    InstalledApp(app: ref(name), name: name, category: category.map { "public.app-category." + $0 }, daysOpened: days, lastOpened: last)
}

/// `count` apps of a category named "Work 01", "Work 02" and so on, each opened on `days` days.
private func apps(_ prefix: String, _ category: String?, _ count: Int, days: Int = 0) -> [InstalledApp] {
    (1...count).map { app("\(prefix) \($0 < 10 ? "0" : "")\($0)", category, days: days) }
}

private func names(_ page: Page) -> [String] {
    page.items.map { String($0.path.dropFirst("/Applications/".count).dropLast(".app".count)) }
}

private func shape(_ result: Organize.Result) -> [String] {
    result.pages.map { "\($0.title) \($0.items.count)" }
}

struct DaysOpenedTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo") ?? .gmt
        return calendar
    }()
    private let now = Date(timeIntervalSince1970: 1_798_036_200)

    private func ago(_ days: Int, hours: Int = 0) -> Date {
        now.addingTimeInterval(-Double(days * 24 + hours) * 3600)
    }

    private func days(_ listed: [Date]?, last: Date? = nil) -> Int {
        Organize.daysOpened(listed, last: last, now: now, calendar: calendar)
    }

    @Test func eachDayCountsOnce() {
        #expect(days([ago(0), ago(0, hours: 1), ago(3), ago(3, hours: 2), ago(9)]) == 3)
    }

    @Test func onlyTheLastThirtyDaysCount() {
        #expect(days([ago(0), ago(29), ago(30), ago(200), ago(-2)]) == 2)
        #expect(days((0..<60).map { ago($0) }) == 30)
    }

    @Test(arguments: [nil, []] as [[Date]?])
    func theLastOpeningStandsInWhenNoDaysAreListed(_ listed: [Date]?) {
        #expect(days(listed, last: ago(0)) == 2)
        #expect(days(listed, last: ago(29)) == 2)
        #expect(days(listed, last: ago(30)) == 0)
        #expect(days(listed, last: nil) == 0)
    }

    @Test func listedDaysWinOverTheLastOpening() {
        #expect(days([ago(4)], last: ago(4)) == 1)
        #expect(days([ago(90)], last: ago(90)) == 0)
    }
}

struct PageThemeTests {
    @Test(arguments: [
        ("developer-tools", .code), ("graphics-design", .create), ("photography", .create), ("video", .create), ("music", .media),
        ("games", .media), ("puzzle-games", .media), ("news", .media), ("social-networking", .everyday), ("weather", .everyday),
        ("productivity", .work), ("finance", .work), ("utilities", .utilities),
    ] as [(String, PageTheme)])
    func aCategoryNamesTheTheme(_ category: String, _ theme: PageTheme) {
        #expect(Organize.theme(of: app("Any", category)) == theme)
    }

    @Test func neitherTheListNorTheCategorySays() {
        #expect(Organize.theme(of: app("Any")) == nil)
        #expect(Organize.theme(of: app("Any", "lifestyle")) == nil)
        #expect(Organize.theme(of: InstalledApp(app: ref("Any"), name: "Any", category: "developer-tools")) == nil)
    }

    @Test func theKnownListWinsOverTheCategory() {
        let xcode = AppRef(bundleID: "com.apple.dt.Xcode", path: "/Applications/Xcode.app")
        #expect(Organize.theme(of: InstalledApp(app: xcode, name: "Xcode", category: "public.app-category.games")) == .code)
    }
}

struct OrganizeTests {
    @Test func theMostOpenedComeFirstWithTheDockAndRunningAppsRaised() {
        let raised = [("Nine", 9), ("Docked", 5), ("Running", 5), ("Both", 5)].map { app($0, "productivity", days: $1) }
        let installed = raised + apps("Rest", "productivity", 6, days: 2)
        let usage = AppUsage(installed: installed, dock: [ref("Docked"), ref("Both")], running: [ref("Running").path, ref("Both").path])
        let result = Organize.pages(.mostUsed, from: usage)
        #expect(result.basis == .usage)
        #expect(names(result.pages[0]).prefix(4) == ["Both", "Docked", "Nine", "Running"])
    }

    @Test func tiesGoToTheLatestOpeningThenTheName() {
        let now = Date(timeIntervalSince1970: 1_798_036_200)
        let openings = [("b", nil), ("A", nil), ("Earlier", now.addingTimeInterval(-60)), ("Later", now)]
        let installed = openings.map { app($0, "productivity", days: 4, last: $1) }
        #expect(names(Organize.pages(.allApps, from: AppUsage(installed: installed)).pages[0]) == ["Later", "Earlier", "A", "b"])
    }

    @Test func mostUsedTakesTwentyFourAppsOpenedOnTwoDaysOrMore() {
        let many = Organize.pages(.mostUsed, from: AppUsage(installed: apps("Used", "productivity", 40, days: 3)))
        #expect(shape(many) == ["Work 24"])
        let few = apps("Used", "productivity", 10, days: 2) + apps("Once", "productivity", 9, days: 1) + [app("In the Dock", "productivity")]
        let some = Organize.pages(.mostUsed, from: AppUsage(installed: few, dock: [ref("In the Dock")]))
        #expect(shape(some) == ["Work 11"])
    }

    @Test func pagesComeInTheThemesOrder() {
        let installed = apps("Tool", "utilities", 4) + apps("Song", "music", 4) + apps("Editor", "developer-tools", 4)
            + apps("Brush", "graphics-design", 4) + apps("Doc", "productivity", 4) + apps("Chat", "social-networking", 4)
        let result = Organize.pages(.allApps, from: AppUsage(installed: installed))
        #expect(result.basis == .everything)
        #expect(shape(result) == ["Everyday 4", "Work 4", "Create 4", "Code 4", "Media 4", "Utilities 4"])
    }

    @Test func aGroupUnderFourJoinsAnother() {
        let installed = apps("Doc", "productivity", 5) + apps("Editor", "developer-tools", 3) + apps("Chat", "social-networking", 4)
            + apps("Song", "music", 2) + [app("Unsaid")]
        #expect(shape(Organize.pages(.allApps, from: AppUsage(installed: installed))) == ["Everyday 7", "Work 8"])
    }

    @Test func aJoinedGroupIsStillRanked() {
        let installed = apps("Doc", "productivity", 5, days: 4) + [app("Editor", "developer-tools", days: 9)]
        #expect(names(Organize.pages(.allApps, from: AppUsage(installed: installed)).pages[0]).first == "Editor")
    }

    @Test func aSmallGroupWithNowhereToGoKeepsItsPage() {
        #expect(shape(Organize.pages(.allApps, from: AppUsage(installed: apps("Song", "music", 2)))) == ["Media 2"])
    }

    @Test func overTwentyFourSplits() {
        let result = Organize.pages(.allApps, from: AppUsage(installed: apps("Doc", "productivity", 50)))
        #expect(shape(result) == ["Work 24", "Work 2 24", "Work 3 2"])
        #expect(result.pages.flatMap(names) == apps("Doc", "productivity", 50).map(\.name))
    }

    @Test func titlesNeverRepeat() {
        let own = [Page(title: "Work"), Page(title: "Work 3"), Page(title: "Everyday")]
        let installed = apps("Doc", "productivity", 50) + apps("Chat", "social-networking", 4)
        let result = Organize.pages(.allApps, from: AppUsage(installed: installed), besides: own)
        #expect(result.pages.map(\.title) == ["Everyday 2", "Work 2", "Work 4", "Work 5"])
    }

    @Test func appsOnOwnPagesAreLeftOut() {
        let installed = apps("Doc", "productivity", 10, days: 5)
        let otherCopy = AppRef(bundleID: ref("Doc 02").bundleID, path: "/Users/me/Applications/Doc 02.app")
        let own = [Page(title: "Mine", items: [ref("Doc 01"), otherCopy])]
        for version in [Organize.Version.mostUsed, .allApps] {
            let result = Organize.pages(version, from: AppUsage(installed: installed), besides: own)
            #expect(result.pages.flatMap(names) == installed.dropFirst(2).map(\.name))
        }
        let docked = Organize.pages(.mostUsed, from: AppUsage(installed: [], dock: [ref("Doc 01"), ref("Doc 03")]), besides: own)
        #expect(docked.pages.flatMap(names) == ["Doc 03"])
    }

    @Test func littleHistoryUsesTheDockInItsOrder() {
        let dock = [ref("Zed"), ref("Alpha"), ref("Alpha"), ref("Mid")]
        let usage = AppUsage(installed: apps("Used", "productivity", 7, days: 20) + apps("Once", "music", 9, days: 1), dock: dock)
        let result = Organize.pages(.mostUsed, from: usage)
        #expect(result.basis == .dock)
        #expect(result.pages.map(\.title) == ["Everyday"])
        #expect(names(result.pages[0]) == ["Zed", "Alpha", "Mid"])
        #expect(Organize.pages(.allApps, from: usage).basis == .everything)
    }

    @Test func aLongDockStopsAtTwentyFour() {
        let dock = apps("Docked", nil, 30).map(\.app)
        #expect(Organize.pages(.mostUsed, from: AppUsage(installed: [], dock: dock)).pages.map(\.items) == [Array(dock.prefix(24))])
    }

    @Test func nothingToPlaceIsOneEmptyPage() {
        let docked = Organize.pages(.mostUsed, from: AppUsage(installed: []))
        #expect(docked.basis == .dock)
        #expect(shape(docked) == ["Everyday 0"])
        #expect(shape(Organize.pages(.allApps, from: AppUsage(installed: []))) == ["Everyday 0"])
        let installed = apps("Doc", "productivity", 9, days: 5)
        let all = [Page(title: "Everyday", items: installed.map(\.app))]
        #expect(shape(Organize.pages(.mostUsed, from: AppUsage(installed: installed), besides: all)) == ["Everyday 2 0"])
    }

    /// The prototype's own check: 150 apps of mixed categories, every page within 24 and every app once.
    @Test func everyResultIsALibrary() throws {
        let categories = ["utilities", "productivity", nil, "developer-tools", "games"]
        let installed = (0..<150).map { app("App \($0)", categories[$0 % 5], days: $0 % 7) }
        for version in [Organize.Version.mostUsed, .allApps] {
            let result = Organize.pages(version, from: AppUsage(installed: installed + installed))
            #expect(invariantViolation(try Library(pages: result.pages)) == nil)
            let placed = result.pages.flatMap(\.items)
            #expect(Set(placed).count == placed.count)
            #expect(placed.count == (version == .allApps ? 150 : 24))
        }
    }

    // MARK: Added from Settings

    @Test func anAppIsPlacedByPathOrBundleID() {
        let own = [Page(title: "Mine", items: [AppRef(bundleID: "com.example.safari", path: "/Applications/Safari.app")])]
        #expect(Organize.isPlaced(AppRef(bundleID: "com.example.safari", path: "/System/Safari.app"), on: own))
        #expect(Organize.isPlaced(AppRef(bundleID: "com.example.other", path: "/Applications/Safari.app"), on: own))
        #expect(!Organize.isPlaced(ref("Mail"), on: own))
    }

    @Test func undoRemovesOnlyThePagesAdded() throws {
        let own = [Page(title: "Mine", items: [ref("Mail")]), Page(title: "Yours")]
        let added = [Page(title: "Work", items: [ref("Notes")]), Page(title: "Code")]
        var library = try Library(pages: own + added)
        for edit in try #require(Organize.undo(adding: added, in: library)) { try library.apply(edit) }
        #expect(library.pages == own)
    }

    @Test func undoIsGoneOnceAnAddedPageChanges() throws {
        let own = [Page(title: "Mine")], added = [Page(title: "Work", items: [ref("Notes")])]
        var library = try Library(pages: own + added)
        try library.apply(.movePage(added[0].id, to: 0))
        #expect(Organize.undo(adding: added, in: library) != nil)
        try library.apply(.renamePage(added[0].id, title: "Office"))
        #expect(Organize.undo(adding: added, in: library) == nil)
    }

    @Test func undoNeverLeavesNoPages() throws {
        let added = [Page(title: "Work")]
        #expect(Organize.undo(adding: added, in: try Library(pages: added)) == nil)
        #expect(Organize.undo(adding: [], in: try Library(pages: added)) == nil)
    }
}
