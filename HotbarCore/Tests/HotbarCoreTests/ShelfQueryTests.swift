import Foundation
import Testing
import HotbarCore

private func app(_ name: String) -> AppRef {
    AppRef(bundleID: "test.\(name.lowercased().filter(\.isLetter))", path: "/Applications/\(name).app")
}

private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
private func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }

struct MatchesTests {
    private let names = ["Safari", "Mail", "Visual Studio Code", "Visual Paradigm", "Café Noir", "Notes", "Xcode"]
    private func find(_ query: String) -> [String] { matches(query, names) { $0 } }

    @Test(arguments: ["", " ", "  \t\n "])
    func anEmptyQueryKeepsEverythingInOrder(_ query: String) {
        #expect(find(query) == names)
    }

    @Test func caseDoesNotMatter() {
        #expect(find("SAFARI") == ["Safari"])
        #expect(find("xCoDe") == ["Xcode"])
    }

    @Test func accentsDoNotMatterEitherWay() {
        #expect(find("cafe") == ["Café Noir"])
        #expect(find("CAFÉ") == ["Café Noir"])
        #expect(matches("café", ["Cafe"]) { $0 } == ["Cafe"])
    }

    @Test func fullWidthLettersMatch() {
        #expect(find("ｍａｉｌ") == ["Mail"])
    }

    @Test func everyWordMustAppearInAnyOrderAnywhereInTheName() {
        #expect(find("vis stu") == ["Visual Studio Code"])
        #expect(find("code visual") == ["Visual Studio Code"])
        #expect(find("visual") == ["Visual Studio Code", "Visual Paradigm"])
        #expect(find("ari") == ["Safari"])
        #expect(find("visual  mail") == [])
    }

    @Test func keepsTheItemsOrder() {
        #expect(find("o") == ["Visual Studio Code", "Café Noir", "Notes", "Xcode"])
    }

    @Test func nothingMatchesIsEmpty() {
        #expect(find("zzz") == [])
    }
}

private struct Section: Equatable {
    let page: PageID
    let apps: [AppRef]
    init(_ page: PageID, _ apps: [AppRef]) {
        self.page = page
        self.apps = apps
    }
}

/// A search's sections, or nil for any other result.
private func sections(_ results: ShelfResults) -> [Section]? {
    guard case let .search(sections) = results else { return nil }
    return sections.map { Section($0.page, $0.apps) }
}

struct ShelfResultsTests {
    let work = Page(id: PageID(rawValue: "work"), title: "Work",
                    items: [app("Mail"), app("Safari"), app("Xcode"), app("Gone"), app("Notes")])
    let dev = Page(id: PageID(rawValue: "dev"), title: "Dev", items: [app("Xcode"), app("Terminal"), app("Safari Technology Preview")])
    let play = Page(id: PageID(rawValue: "play"), title: "Play", items: [app("Music"), app("Gone")])
    var pages: [Page] { [work, dev, play] }

    let facts: [String: AppFacts] = [
        app("Mail").path: AppFacts(name: "Mail", running: true, lastUsed: daysAgo(1), category: "Productivity"),
        app("Safari").path: AppFacts(name: "Safari", running: true, lastUsed: daysAgo(3), category: "Productivity"),
        app("Xcode").path: AppFacts(name: "Xcode", running: false, lastUsed: daysAgo(40), category: "Developer Tools"),
        app("Gone").path: AppFacts(name: "Gone", running: true, lastUsed: daysAgo(0.5), category: "Utilities", missing: true),
        app("Notes").path: AppFacts(name: "Notes", running: false, lastUsed: nil, category: nil),
        app("Terminal").path: AppFacts(name: "Terminal", running: true, lastUsed: daysAgo(10), category: "Developer Tools"),
        app("Music").path: AppFacts(name: "Music", running: false, lastUsed: daysAgo(90), category: "Music"),
    ]

    private func results(_ text: String = "", _ filter: ShelfFilter? = nil, _ scope: FilterScope = .thisPage,
                         current: PageID = PageID(rawValue: "work"), facts: [String: AppFacts]? = nil) -> ShelfResults {
        ShelfResults.of(ShelfQuery(text: text, filter: filter, scope: scope), pages: pages, current: current,
                        facts: facts ?? self.facts, now: now)
    }

    @Test(arguments: ["", "   "])
    func noSearchAndNoFilterIsThePage(_ text: String) {
        #expect(results(text) == .page)
        #expect(results(text, nil, .allPages) == .page)
        #expect(results(text).numbered == [])
    }

    @Test func searchLooksAtEveryPageWhateverTheScope() {
        let expected = [Section(work.id, [app("Safari")]), Section(dev.id, [app("Safari Technology Preview")])]
        #expect(sections(results("saf")) == expected)
        #expect(sections(results("saf", nil, .allPages)) == expected)
    }

    @Test func searchShowsAnAppOnceUnderTheFirstPageThatHoldsIt() {
        #expect(sections(results("e", current: PageID(rawValue: "play"))) == [
            Section(work.id, [app("Xcode"), app("Notes")]),
            Section(dev.id, [app("Terminal"), app("Safari Technology Preview")]),
        ])
    }

    @Test func searchNeverShowsAMissingApp() {
        #expect(results("gone") == .search([]))
    }

    @Test func searchWithNoMatchesIsAnEmptySearch() {
        #expect(results("zzz") == .search([]))
        #expect(results("zzz").numbered == [])
    }

    @Test func numberedIsTheDisplayOrder() {
        #expect(results("a").numbered == [app("Mail"), app("Safari"), app("Terminal"), app("Safari Technology Preview")])
    }

    @Test func anAppWithoutFactsMatchesByItsFileName() {
        #expect(sections(results("technology")) == [Section(dev.id, [app("Safari Technology Preview")])])
        #expect(results("e", nil, .thisPage, facts: [:]).numbered == [app("Xcode"), app("Gone"), app("Notes"), app("Terminal"),
                                                                     app("Safari Technology Preview")])
    }

    @Test func runningOnThisPageKeepsPageOrder() {
        #expect(results("", .running) == .filtered([app("Mail"), app("Safari")]))
    }

    @Test func runningOnAllPagesShowsEachAppOnce() {
        #expect(results("", .running, .allPages) == .filtered([app("Mail"), app("Safari"), app("Terminal")]))
    }

    @Test func aThisPageFilterFollowsTheCurrentPage() {
        #expect(results("", .running, current: dev.id) == .filtered([app("Terminal")]))
        #expect(results("", .running, current: play.id) == .filtered([]))
    }

    @Test func filterAndSearchApplyTogetherAsSections() {
        #expect(sections(results("a", .running)) == [Section(work.id, [app("Mail"), app("Safari")])])
        #expect(sections(results("a", .running, .allPages)) == [
            Section(work.id, [app("Mail"), app("Safari")]),
            Section(dev.id, [app("Terminal")]),
        ])
        #expect(results("mail", .category("Developer Tools"), .allPages) == .search([]))
    }

    @Test func recentlyUsedIsTheLastSevenDaysNewestFirst() {
        #expect(results("", .recentlyUsed, .allPages) == .filtered([app("Mail"), app("Safari")]))
        let edge: [String: AppFacts] = [
            app("Mail").path: AppFacts(name: "Mail", lastUsed: daysAgo(7)),
            app("Safari").path: AppFacts(name: "Safari", lastUsed: daysAgo(7.001)),
            app("Xcode").path: AppFacts(name: "Xcode", lastUsed: daysAgo(0)),
            app("Notes").path: AppFacts(name: "Notes"),
        ]
        #expect(results("", .recentlyUsed, facts: edge) == .filtered([app("Xcode"), app("Mail")]))
    }

    @Test func notUsedIsNeverOpenedFirstThenOldestFirst() {
        #expect(results("", .notUsed, .allPages) == .filtered([app("Notes"), app("Safari Technology Preview"), app("Music"), app("Xcode")]))
    }

    @Test func notUsedStartsAtThirtyDays() {
        let edge: [String: AppFacts] = [
            app("Mail").path: AppFacts(name: "Mail", lastUsed: daysAgo(30)),
            app("Safari").path: AppFacts(name: "Safari", lastUsed: daysAgo(30.001)),
            app("Xcode").path: AppFacts(name: "Xcode", lastUsed: daysAgo(29)),
            app("Gone").path: AppFacts(name: "Gone", missing: true),
            app("Notes").path: AppFacts(name: "Notes", lastUsed: daysAgo(400)),
        ]
        #expect(results("", .notUsed, facts: edge) == .filtered([app("Notes"), app("Safari")]))
    }

    @Test func neverOpenedAppsKeepPageOrderAmongThemselves() {
        let none: [String: AppFacts] = [
            app("Mail").path: AppFacts(name: "Mail"),
            app("Safari").path: AppFacts(name: "Safari", lastUsed: daysAgo(31)),
            app("Notes").path: AppFacts(name: "Notes"),
            app("Gone").path: AppFacts(name: "Gone", missing: true),
        ]
        #expect(results("", .notUsed, facts: none) == .filtered([app("Mail"), app("Xcode"), app("Notes"), app("Safari")]))
    }

    @Test func withoutSpotlightNothingIsRecentAndEverythingIsNotUsed() {
        let bare = facts.mapValues { AppFacts(name: $0.name, running: $0.running, category: $0.category, missing: $0.missing) }
        #expect(results("", .recentlyUsed, .allPages, facts: bare) == .filtered([]))
        #expect(results("", .notUsed, .allPages, facts: bare) == .filtered([app("Mail"), app("Safari"), app("Xcode"), app("Notes"),
                                                                           app("Terminal"), app("Safari Technology Preview"),
                                                                           app("Music")]))
    }

    @Test func categoryFiltersAndNoCategoryIsOther() {
        #expect(results("", .category("Developer Tools"), .allPages) == .filtered([app("Xcode"), app("Terminal")]))
        #expect(results("", .category("Other"), .allPages) == .filtered([app("Notes"), app("Safari Technology Preview")]))
        #expect(results("", .category("Utilities"), .allPages) == .filtered([]))
    }

    @Test func aFilterNeverShowsAMissingApp() {
        for filter in [ShelfFilter.running, .recentlyUsed, .notUsed, .category("Utilities")] {
            #expect(!results("", filter, .allPages).numbered.contains(app("Gone")), "\(filter)")
        }
    }

    @Test func categoriesListOnlyWhatIsInScopeAndOnDiskWithOtherLast() {
        #expect(ShelfResults.categories(pages: pages, current: work.id, scope: .thisPage, facts: facts)
            == ["Developer Tools", "Productivity", "Other"])
        #expect(ShelfResults.categories(pages: pages, current: work.id, scope: .allPages, facts: facts)
            == ["Developer Tools", "Music", "Productivity", "Other"])
        #expect(ShelfResults.categories(pages: pages, current: play.id, scope: .thisPage, facts: facts) == ["Music"])
    }

    @Test func categoriesSortByNameAsPeopleRead() {
        let page = Page(title: "P", items: [app("A"), app("B"), app("C"), app("D")])
        let facts = [
            app("A").path: AppFacts(name: "A", category: "Utilities"),
            app("B").path: AppFacts(name: "B", category: "Graphics & Design"),
            app("C").path: AppFacts(name: "C", category: "Other"),
            app("D").path: AppFacts(name: "D", category: "business"),
        ]
        #expect(ShelfResults.categories(pages: [page], current: page.id, scope: .thisPage, facts: facts)
            == ["business", "Graphics & Design", "Utilities", "Other"])
    }

    @Test func categoriesOfAPageWithoutFactsIsOther() {
        #expect(ShelfResults.categories(pages: pages, current: dev.id, scope: .thisPage, facts: [:]) == ["Other"])
        #expect(ShelfResults.categories(pages: [Page(title: "Empty")], current: work.id, scope: .allPages, facts: [:]) == [])
    }
}

struct ShelfFilterTests {
    @Test func namesItself() {
        #expect(ShelfFilter.running.name == "Running")
        #expect(ShelfFilter.recentlyUsed.name == "Recently Used")
        #expect(ShelfFilter.notUsed.name == "Not Used in 30 Days")
        #expect(ShelfFilter.category("Developer Tools").name == "Developer Tools")
    }

    @Test func titleCarriesTheCount() {
        #expect(ShelfFilter.running.title(count: 6) == "Running · 6")
        #expect(ShelfFilter.running.title(count: 0) == "Running · 0")
        #expect(ShelfFilter.recentlyUsed.title(count: 2) == "Recently Used · 2")
        #expect(ShelfFilter.notUsed.title(count: 3) == "Not Used · 3")
        #expect(ShelfFilter.category("Games").title(count: 12) == "Games · 12")
    }

    @Test func emptyLineNamesTheScope() {
        #expect(ShelfFilter.running.emptyLine(.thisPage) == "Nothing running on this page")
        #expect(ShelfFilter.running.emptyLine(.allPages) == "Nothing running")
        #expect(ShelfFilter.recentlyUsed.emptyLine(.allPages) == "Nothing used in 7 days")
        #expect(ShelfFilter.notUsed.emptyLine(.thisPage) == "Everything used in 30 days on this page")
        #expect(ShelfFilter.category("Music").emptyLine(.allPages) == "No Music apps")
    }

    @Test func onlyTheDateFiltersNeedSpotlight() {
        #expect(ShelfFilter.recentlyUsed.needsSpotlight)
        #expect(ShelfFilter.notUsed.needsSpotlight)
        #expect(!ShelfFilter.running.needsSpotlight)
        #expect(!ShelfFilter.category("Other").needsSpotlight)
    }

    @Test func aQueryOfOnlySpacesHasNoText() {
        #expect(!ShelfQuery().hasText)
        #expect(!ShelfQuery(text: " \n").hasText)
        #expect(ShelfQuery(text: " a ").hasText)
    }

    @Test func scopeIsSavedByItsName() throws {
        #expect(String(data: try JSONEncoder().encode([FilterScope.thisPage, .allPages]), encoding: .utf8) == #"["thisPage","allPages"]"#)
    }
}

struct AppCategoryTests {
    @Test(arguments: [
        ("public.app-category.developer-tools", "Developer Tools"),
        ("public.app-category.graphics-design", "Graphics & Design"),
        ("public.app-category.healthcare-fitness", "Health & Fitness"),
        ("public.app-category.social-networking", "Social Networking"),
        ("public.app-category.utilities", "Utilities"),
        ("public.app-category.productivity", "Productivity"),
        ("public.app-category.games", "Games"),
        ("public.app-category.action-games", "Games"),
        ("public.app-category.word-games", "Games"),
    ])
    func namesAKnownType(_ type: String, _ name: String) {
        #expect(AppCategory.name(forType: type) == name)
    }

    @Test(arguments: [nil, "", "developer-tools", "public.app-category.", "public.app-category.toys", "com.apple.utilities"] as [String?])
    func anythingElseHasNoName(_ type: String?) {
        #expect(AppCategory.name(forType: type) == nil)
    }

    @Test func otherIsOther() {
        #expect(AppCategory.other == "Other")
    }
}

struct GridFocusTests {
    @Test func theFirstArrowLandsOnTheFirstCell() {
        for arrow in [GridFocus.Arrow.left, .right, .up, .down] {
            #expect(GridFocus.move(nil, arrow, count: 10) == 0)
            #expect(GridFocus.move(10, arrow, count: 10) == 0)
            #expect(GridFocus.move(-1, arrow, count: 10) == 0)
        }
    }

    @Test func anEmptyGridHasNoFocus() {
        #expect(GridFocus.move(nil, .right, count: 0) == nil)
        #expect(GridFocus.move(3, .down, count: 0) == nil)
    }

    @Test func movesOneCellOrOneRow() {
        #expect(GridFocus.move(7, .right, count: 24) == 8)
        #expect(GridFocus.move(7, .left, count: 24) == 6)
        #expect(GridFocus.move(7, .down, count: 24) == 13)
        #expect(GridFocus.move(7, .up, count: 24) == 1)
    }

    @Test func usesTheShelfsSixColumnsByDefault() {
        #expect(GridFocus.move(0, .down, count: 24) == ShelfLayout.columns)
        #expect(GridFocus.move(0, .down, count: 24, columns: 4) == 4)
    }

    @Test func stopsAtTheEdges() {
        #expect(GridFocus.move(0, .left, count: 24) == 0)
        #expect(GridFocus.move(23, .right, count: 24) == 23)
        #expect(GridFocus.move(3, .up, count: 24) == 3)
        #expect(GridFocus.move(21, .down, count: 24) == 21)
        #expect(GridFocus.move(0, .down, count: 1) == 0)
    }

    @Test func downOntoAShortLastRowLandsOnTheLastCell() {
        #expect(GridFocus.move(4, .down, count: 8) == 7)
        #expect(GridFocus.move(1, .down, count: 8) == 7)
        #expect(GridFocus.move(5, .down, count: 7) == 6)
        #expect(GridFocus.move(7, .down, count: 8) == 7)
        #expect(GridFocus.move(7, .up, count: 8) == 1)
    }
}

/// Seeded random libraries and queries against the documented promises of matches, ShelfResults and GridFocus.
struct ShelfQueryPropertyTests {
    static let seeds: [UInt64] = Array(1...60)
    private static let names = ["Safari", "Mail", "Visual Studio Code", "Café Noir", "Über Cut", "Notes", "Xcode", "Terminal",
                                "Music", "Ｗｉｄｅ Ｐａｄ", "Ångström", "Photo Booth", "Préview", "TextEdit", "Zed", "Ink"]
    private static let letters = Array("aeiouxzcnstrlmdbpwkéüåÉÖ ")

    private static func randomQuery(_ g: inout SeededGenerator) -> String {
        String((0..<Int.random(in: 0...6, using: &g)).map { _ in letters.randomElement(using: &g)! })
    }

    private static func randomWorld(_ g: inout SeededGenerator) -> (pages: [Page], facts: [String: AppFacts]) {
        let pool = (0..<30).map { AppRef(bundleID: "test.\($0)", path: "/Applications/\(names[$0 % names.count]) \($0 / names.count).app") }
        let pages = (0..<Int.random(in: 1...5, using: &g)).map { n in
            Page(id: PageID(rawValue: "p\(n)"), title: "P\(n)",
                 items: Array(pool.shuffled(using: &g).prefix(Int.random(in: 0...Page.capacity, using: &g))))
        }
        var facts: [String: AppFacts] = [:]
        for app in pool where Int.random(in: 0..<5, using: &g) > 0 {
            facts[app.path] = AppFacts(
                name: names.randomElement(using: &g)!, running: Bool.random(using: &g),
                lastUsed: Bool.random(using: &g) ? daysAgo(Double.random(in: 0...60, using: &g)) : nil,
                category: ["Utilities", "Productivity", nil].randomElement(using: &g)!,
                missing: Int.random(in: 0..<6, using: &g) == 0)
        }
        return (pages, facts)
    }

    private static func randomFilter(_ g: inout SeededGenerator) -> ShelfFilter? {
        [nil, .running, .recentlyUsed, .notUsed, .category("Utilities"), .category("Other")].randomElement(using: &g)!
    }

    @Test(arguments: seeds)
    func matchesIsAnOrderedSubsetThatALongerQueryOnlyShrinks(seed: UInt64) {
        var g = SeededGenerator(seed: seed)
        let items = (0..<Int.random(in: 0...20, using: &g)).map { _ in Self.names.randomElement(using: &g)! + " \(Int.random(in: 0...3, using: &g))" }
        #expect(matches("", items) { $0 } == items)
        for _ in 0..<50 {
            let query = Self.randomQuery(&g)
            let found = matches(query, items) { $0 }
            var rest = items[...]
            for item in found {
                guard let i = rest.firstIndex(of: item) else {
                    Issue.record("seed \(seed): \(query) returned \(item) out of order or not from the items")
                    return
                }
                rest = items[(i + 1)...]
            }
            let longer = query + Self.randomQuery(&g)
            let narrowed = matches(longer, items) { $0 }
            #expect(narrowed.allSatisfy(found.contains), "seed \(seed): \(longer) found more than \(query)")
            #expect(narrowed.count <= found.count, "seed \(seed): \(longer) found more than \(query)")
        }
    }

    @Test(arguments: seeds)
    func resultsNeverHoldAMissingAppOrAPathTwice(seed: UInt64) {
        var g = SeededGenerator(seed: seed &+ 300)
        let world = Self.randomWorld(&g)
        for _ in 0..<40 {
            let current = world.pages.randomElement(using: &g)!
            let query = ShelfQuery(text: Self.randomQuery(&g), filter: Self.randomFilter(&g),
                                   scope: Bool.random(using: &g) ? .thisPage : .allPages)
            let results = ShelfResults.of(query, pages: world.pages, current: current.id, facts: world.facts, now: now)
            let shown = results.numbered
            #expect(Set(shown.map(\.path)).count == shown.count, "seed \(seed): \(query) shows a path twice")
            #expect(!shown.contains { world.facts[$0.path]?.missing == true }, "seed \(seed): \(query) shows a missing app")
            if query.filter != nil, query.scope == .thisPage {
                #expect(shown.allSatisfy(current.items.contains), "seed \(seed): \(query) left the current page")
            }
            if case let .search(sections) = results {
                #expect(sections.allSatisfy { !$0.apps.isEmpty }, "seed \(seed): an empty section")
                let order = world.pages.map(\.id)
                let indices = sections.map { order.firstIndex(of: $0.page)! }
                #expect(indices == indices.sorted() && Set(indices).count == indices.count, "seed \(seed): sections out of page order")
                for section in sections {
                    let page = world.pages.first { $0.id == section.page }!
                    #expect(section.apps.allSatisfy(page.items.contains), "seed \(seed): an app under a page that lacks it")
                }
            }
            if !query.hasText, query.filter == nil {
                #expect(results == .page)
            }
        }
    }

    @Test(arguments: seeds)
    func focusStaysOnTheGrid(seed: UInt64) {
        var g = SeededGenerator(seed: seed &+ 600)
        for _ in 0..<500 {
            let count = Int.random(in: 0...30, using: &g)
            let columns = Int.random(in: 1...8, using: &g)
            let from: Int? = Bool.random(using: &g) ? nil : Int.random(in: -10...40, using: &g)
            let arrow = [GridFocus.Arrow.left, .right, .up, .down].randomElement(using: &g)!
            let to = GridFocus.move(from, arrow, count: count, columns: columns)
            if count == 0 {
                #expect(to == nil)
            } else {
                #expect(to.map { (0..<count).contains($0) } == true,
                        "seed \(seed): \(String(describing: from)) \(arrow) in \(count)×\(columns) went to \(String(describing: to))")
            }
        }
    }
}
