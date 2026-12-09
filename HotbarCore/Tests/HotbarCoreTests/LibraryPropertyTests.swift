import Foundation
import Testing
import HotbarCore

/// Random edit sequences against the reducer's promises: every reachable library keeps the invariants, a refused edit
/// changes nothing, page ids change only through addPage and removePage, and a drop does exactly what apply allows.
struct LibraryPropertyTests {
    static let seeds: [UInt64] = Array(1...40)

    private static let apps: [AppRef] = (0..<40).map { AppRef(bundleID: "test.app\($0 % 31)", path: "/Applications/App \($0).app") }
    private static let shortcuts: [Shortcut] = (0..<6).map { Shortcut(keyCode: UInt16(0x12 + $0), modifiers: [.option, .command]) }

    private static func randomEdit(_ library: Library, _ g: inout SeededGenerator) -> Edit {
        let pages = library.pages
        let page = pages.randomElement(using: &g)!
        let id = Bool.random(using: &g) ? page.id : PageID(rawValue: "p\(Int.random(in: 0..<12, using: &g))")
        let app = page.items.randomElement(using: &g).flatMap { Int.random(in: 0..<4, using: &g) > 0 ? $0 : nil } ?? apps.randomElement(using: &g)!
        let index = Int.random(in: -1...26, using: &g)
        switch Int.random(in: 0..<21, using: &g) {
        case 0: return .addPage(Page(id: PageID(rawValue: "p\(Int.random(in: 0..<12, using: &g))"), title: "Page"), at: Bool.random(using: &g) ? nil : index % 5)
        case 1: return .removePage(id)
        case 2: return .renamePage(id, title: String(UUID().uuidString.prefix(Int.random(in: 0...8, using: &g))))
        case 3: return .movePage(id, to: index % 6)
        case 4...8: return .addApp(apps.randomElement(using: &g)!, page: id, at: Bool.random(using: &g) ? nil : index)
        case 9, 10: return .removeApp(app, page: id)
        case 11...14: return .moveApp(app, from: page.id, to: pages.randomElement(using: &g)!.id, at: index)
        case 15: return .relinkApp(app, to: apps.randomElement(using: &g)!)
        case 16: return .setPageShortcut(id, Bool.random(using: &g) ? shortcuts.randomElement(using: &g) : nil)
        case 17: return .setColorway(id, Colorway.allCases.randomElement(using: &g))
        case 18: return .setToggleShortcut(Bool.random(using: &g) ? shortcuts.randomElement(using: &g) : nil)
        case 19: return .setSettings(Settings(opacity: Double.random(in: 0.2...1.2, using: &g), numberKeys: Bool.random(using: &g)))
        default: return .addApp(apps.randomElement(using: &g)!, page: page.id)
        }
    }

    @Test(arguments: seeds)
    func randomEditsKeepEveryInvariant(seed: UInt64) {
        var g = SeededGenerator(seed: seed)
        var library = Library(emptyPage: "Start")
        var applied = 0
        for step in 0..<400 {
            let before = library
            let edit = Self.randomEdit(library, &g)
            do {
                try library.apply(edit)
                applied += 1
            } catch {
                #expect(library == before, "seed \(seed) step \(step): refused \(edit) changed the library")
            }
            if let violation = invariantViolation(library) {
                Issue.record("seed \(seed) step \(step) after \(edit): \(violation)")
                return
            }
            let ids = (before: Set(before.pages.map(\.id)), after: Set(library.pages.map(\.id)))
            switch edit {
            case let .addPage(page, _) where library != before:
                #expect(ids.after == ids.before.union([page.id]), "seed \(seed) step \(step)")
            case let .removePage(id) where library != before:
                #expect(ids.after == ids.before.subtracting([id]), "seed \(seed) step \(step)")
            default:
                #expect(ids.after == ids.before, "seed \(seed) step \(step): \(edit) changed the page ids")
            }
            let count = (before: before.pages.reduce(0) { $0 + $1.items.count }, after: library.pages.reduce(0) { $0 + $1.items.count })
            switch edit {
            case .moveApp, .renamePage, .movePage, .setPageShortcut, .setColorway, .setToggleShortcut, .setSettings:
                #expect(count.after == count.before, "seed \(seed) step \(step): \(edit) changed the app count")
            case .addApp where library != before:
                #expect(count.after == count.before + 1, "seed \(seed) step \(step)")
            case .removeApp where library != before:
                #expect(count.after == count.before - 1, "seed \(seed) step \(step)")
            case .relinkApp:
                #expect(count.after <= count.before, "seed \(seed) step \(step)")
            default:
                break
            }
        }
        #expect(applied > 100, "seed \(seed): only \(applied) of 400 edits applied")
    }

    @Test(arguments: seeds)
    func aDropDoesExactlyWhatApplyAllows(seed: UInt64) throws {
        var g = SeededGenerator(seed: seed &* 7919)
        var library = Library(emptyPage: "Start")
        for _ in 0..<200 { try? library.apply(Self.randomEdit(library, &g)) }
        for step in 0..<300 {
            let page = library.pages.randomElement(using: &g)!
            let from = library.pages.randomElement(using: &g)!
            let source: DragSource = if let app = from.items.randomElement(using: &g), Bool.random(using: &g) {
                .shelf(app, page: from.id)
            } else {
                .outside((0..<Int.random(in: 1...3, using: &g)).map { _ in Self.apps.randomElement(using: &g)! })
            }
            let zone: DragZone = switch Int.random(in: 0..<6, using: &g) {
            case 0: .outside
            case 1: .shelf
            case 2: .flip(Int.random(in: 0..<4, using: &g))
            default: .cell(Int.random(in: 0..<24, using: &g))
            }
            let writable = Int.random(in: 0..<8, using: &g) > 0
            let outcome = library.dropOutcome(of: source, at: zone, on: page.id, writable: writable)
            switch outcome {
            case let .apply(edits):
                #expect(writable)
                var after = library
                for edit in edits { try after.apply(edit) }
                #expect(invariantViolation(after) == nil)
                if case .cell = zone, edits.first?.destination != page.id {
                    let dropped = if case let .outside(apps) = source { apps.count } else { 1 }
                    #expect(page.items.count + dropped > Page.capacity, "seed \(seed) step \(step): only a page without room sends a drop on")
                    #expect(library.dropPreview(of: source, at: zone, on: page, outcome: outcome).allSatisfy { $0 != nil })
                    library = after
                } else if case let .cell(cell) = zone {
                    let preview = library.dropPreview(of: source, at: zone, on: page, outcome: outcome)
                    let gap = try #require(preview.firstIndex(where: { $0 == nil }), "seed \(seed) step \(step)")
                    #expect(gap <= cell, "seed \(seed) step \(step): the gap sits past the hovered cell")
                    #expect(after.page(page.id)!.items.count == preview.count, "seed \(seed) step \(step): the preview is not the result's length")
                    library = after
                }
            case let .refused(reason):
                #expect(!writable || reason != .readOnly, "seed \(seed) step \(step)")
                if reason != .readOnly {
                    #expect(library.dropPreview(of: source, at: zone, on: page, outcome: outcome).allSatisfy { $0 != nil })
                }
            case .nothing:
                break
            }
        }
    }
}
