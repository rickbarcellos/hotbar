import AppKit

// MARK: Settings › Pages: dragging a page, the keys that move it, and more pages than the list shows

private let rowHeight = 42.0

private func standIn(_ r: Run) -> String? { r.isStandIn ? "the stand-in has no settings" : nil }

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private func row(_ r: Run, _ page: Fixture.Page) -> Control? { r.settingsWindow?.control(page.title, roles: [kAXButtonRole]) }

/// Each page's height on screen, by its name's middle.
private func heights(_ r: Run, _ pages: [Fixture.Page]) -> [Double] {
    let w = r.settingsWindow
    return pages.map { w?.control($0.title, roles: [kAXButtonRole])?.frame.midY ?? .nan }
}

/// The pages sit one under another in this order, each in its own row.
private func inPlace(_ r: Run, _ pages: [Fixture.Page]) -> (ok: Bool?, detail: String) {
    guard !r.dry else { return (nil, "") }
    let y = heights(r, pages)
    return (zip(y, y.dropFirst()).allSatisfy { abs($1 - $0 - rowHeight) < 1.5 }, zip(pages, y).map { "\($0.title) \(Int($1))" }.joined(separator: ", "))
}

private func expectInPlace(_ r: Run, _ pages: [Fixture.Page], _ what: String, within seconds: Double) throws {
    if !r.dry { _ = try waitUntil(seconds) { inPlace(r, pages).ok == true } }
    let rows = inPlace(r, pages)
    r.check("AX: \(what)", rows.ok, rows.detail)
}

private func expectFile(_ r: Run, _ pages: [Fixture.Page], _ what: String) {
    r.check("outside: the library file \(what)", r.dry ? nil : filePages(r).compactMap { $0["id"] as? String } == pages.map(\.id), "\(filePages(r).map { $0["title"] ?? "?" })")
}

private func expectMoved(_ r: Run, _ page: Fixture.Page, since m: Int, _ how: String) throws {
    let moved = try r.next("setting_changed", since: m) { $0.reason == "page_moved" }
    r.check("app log: \(how) moves \(page.title)", moved.map { $0.page == page.id }, moved?.summary ?? "no page_moved within 1.5 s; \(saw(r, m))")
    _ = try r.next("saved", since: m)
}

private func expectSelected(_ r: Run, _ page: Fixture.Page, _ when: String) throws {
    if !r.dry { _ = try waitUntil(1) { row(r, page)?.selected == true } }
    r.check("AX: \(page.title) is selected \(when)", r.dry ? nil : row(r, page)?.selected == true, "selected: \(r.settingsWindow?.controls.filter(\.selected).map(\.label) ?? [])")
}

/// Takes a page by its name and carries it to a height on screen, leaving the button down.
private func carry(_ r: Run, _ page: Fixture.Page, to y: Double) throws {
    guard !r.dry else { return r.record("would-carry", ["page": page.title]) }
    guard let start = row(r, page)?.mid else { throw DriveError.setup("the Pages tab lacks \(page.title)") }
    try r.require(.window, at: start, "picking up \(page.title)")
    try r.input.move(to: start)
    try r.input.mouseDown(at: start)
    try r.input.drag(to: CGPoint(x: start.x + 12, y: y), duration: 0.35)
}

private func reordered(_ pages: [Fixture.Page], _ from: Int, to: Int) -> [Fixture.Page] {
    var pages = pages
    pages.insert(pages.remove(at: from), at: to)
    return pages
}

/// Esc with a page in the hand: it goes back with the button still down, and the rest of the drag does nothing.
private func expectEscPutsBack(_ r: Run, _ page: Fixture.Page, over other: Fixture.Page, in pages: [Fixture.Page]) throws {
    let m = r.mark()
    try carry(r, page, to: r.dry ? 0 : row(r, other)?.mid.y ?? 0)
    try r.input.hold(0.3)
    try r.panelKey("esc")
    try expectInPlace(r, pages, "Esc puts \(page.title) back with the button still down", within: 1.5)
    if let y = heights(r, [page]).first, !r.dry { try r.input.drag(to: CGPoint(x: Input.pointer().x, y: y - 60), duration: 0.1) }
    try r.input.mouseUp()
    r.check("app log: nothing moves after Esc", try r.none("setting_changed", since: m, for: 0.6) { $0.reason == "page_moved" }, saw(r, m))
    try expectInPlace(r, pages, "every page is where it was", within: 0)
    expectFile(r, pages, "keeps its order after Esc")
}

private let livelyDrag = Case("K9", "settings", "A dragged page lands where it's dropped in Settings \u{203A} Pages and the others make room; Esc puts it back; \u{2303}\u{2318}\u{2193}, \u{2303}\u{2318}\u{2191} and VoiceOver's Move Up move a page", blocked: standIn) { r in
    var pages = Fixture.pages(6)
    try r.restoringFixture {
        let w = try pagesTab(r, "K9", pages, env: ["HOTBAR_REDUCE_MOTION": "0"])
        let second = pages[1], third = pages[2], fifth = pages[4], sixth = pages[5]
        try r.click(row(r, second), "\(second.title)'s row", in: w, on: .window)
        try expectSelected(r, second, "after a click")

        try r.film("drag", w, seconds: 20)
        let before = r.dry ? [] : heights(r, pages)
        var m = r.mark()
        try carry(r, fifth, to: r.dry ? 0 : before[1] - 6)
        try r.input.hold(0.8)
        let held = r.dry ? [] : heights(r, pages)
        r.check("AX: \(fifth.title) is under the pointer and the pages it passed are a row lower", r.dry ? nil :
                    abs(held[4] - Input.pointer().y) < 8 && [1, 2, 3].allSatisfy { abs(held[$0] - before[$0] - rowHeight) < 1.5 } && [0, 5].allSatisfy { abs(held[$0] - before[$0]) < 1.5 },
                "before \(before.map { Int($0) }), held \(held.map { Int($0) }), pointer \(point(Input.pointer()))")
        r.check("app log: nothing is saved while it's held", r.dry ? nil : !r.events(since: m).contains { $0.reason == "page_moved" }, saw(r, m))
        r.observe("held")
        try r.input.mouseUp()
        try expectMoved(r, fifth, since: m, "a drop")
        pages = reordered(pages, 4, to: 1)
        try expectInPlace(r, pages, "every page is in its new place", within: 1.5)
        expectFile(r, pages, "has \(fifth.title) second")
        try expectSelected(r, second, "still, after the drag")
        r.observe("dropped")

        try expectEscPutsBack(r, fifth, over: sixth, in: pages)
        r.observe("after Esc")

        m = r.mark()
        try r.panelKey("ctrl+cmd+down")
        try expectMoved(r, second, since: m, "\u{2303}\u{2318}\u{2193}")
        pages = reordered(pages, 2, to: 3)
        expectFile(r, pages, "has \(second.title) one lower")
        m = r.mark()
        try r.panelKey("ctrl+cmd+up")
        try expectMoved(r, second, since: m, "\u{2303}\u{2318}\u{2191}")
        pages = reordered(pages, 3, to: 2)
        try expectInPlace(r, pages, "\(second.title) is back in its place", within: 1)
        try expectSelected(r, second, "still, after the keys")

        try r.panelKey("tab")
        r.note("Tab from the list goes to \(r.dry ? [:] : World.focused())")
        try r.panelKey("shift+tab")
        try r.panelKey("down")
        try expectSelected(r, third, "after Tab, \u{21E7}Tab and \u{2193}")

        m = r.mark()
        let last = r.dry ? nil : w.flatMap { AX.find($0.ax, depth: 24) { AX.role($0) == kAXButtonRole && AX.label($0) == sixth.title } }
        let actions = last.map(AX.actions) ?? []
        r.check("AX: \(sixth.title), the last page, offers Rename and Move Up and no Move Down", r.dry ? nil :
                    actions.contains { $0.contains("Rename") } && actions.contains { $0.contains("Move Up") } && !actions.contains { $0.contains("Move Down") }, "\(actions)")
        if let last, let up = actions.first(where: { $0.contains("Move Up") }) { AX.perform(last, up) }
        try expectMoved(r, sixth, since: m, "VoiceOver's Move Up")
        pages = reordered(pages, 5, to: 4)
        expectFile(r, pages, "has \(sixth.title) one higher")
        r.observe("moved by keys")
        try closeSettings(r, r.dry ? nil : r.settingsWindow)
    }
}

private let longList = Case("K10", "settings", "With twelve pages the list in Settings \u{203A} Pages scrolls by itself while a page is held at its edge, and scrolls to the page the keyboard picks", blocked: standIn) { r in
    var pages = Fixture.pages(12)
    try r.restoringFixture {
        let w = try pagesTab(r, "K10", pages, env: ["HOTBAR_REDUCE_MOTION": "0"])
        let first = pages[0], last = pages[11]
        let list = w?.control("Pages", roles: [kAXScrollAreaRole])?.frame ?? .zero
        r.check("AX: \(last.title) starts below the list's edge", r.dry ? nil : (row(r, last)?.mid.y ?? 0) > list.maxY, "list \(rect(list)), \(last.title) \(row(r, last)?.summary ?? "missing")")
        try r.film("edge", w, seconds: 14)
        let m = r.mark()
        try carry(r, first, to: list.maxY - 10)
        let scrolled = r.dry ? nil : try waitUntil(4) { row(r, last).map { $0.mid.y < list.maxY - rowHeight } ?? false }
        r.check("AX: the list scrolls to its end while \(first.title) is held at the edge", scrolled, "list \(rect(list)), \(last.title) at \(row(r, last).map { point($0.mid) } ?? [])")
        try r.input.hold(0.5)
        r.observe("held at the edge")
        try r.input.mouseUp()
        try expectMoved(r, first, since: m, "a drop at the edge")
        pages = reordered(pages, 0, to: 11)
        try expectInPlace(r, pages, "every page is in its new place", within: 1.5)
        expectFile(r, pages, "has \(first.title) last")

        try r.click(row(r, first), "\(first.title)'s row", in: w, on: .window)
        try r.panelKey("opt+up")
        try expectSelected(r, pages[0], "after \u{2325}\u{2191}")
        r.check("AX: the list scrolls back to it", r.dry ? nil : row(r, pages[0]).map { list.contains($0.mid) }, "list \(rect(list)), \(row(r, pages[0]).map { rect($0.frame) } ?? [])")
        r.observe("back at the top")
        try closeSettings(r, r.dry ? nil : r.settingsWindow)
    }
}

private let plainDrag = Case("K11", "settings", "With Reduce Motion a dragged page follows the pointer in Settings \u{203A} Pages and everything else changes place at once, on a drop and on Esc", blocked: standIn) { r in
    var pages = Fixture.pages(12)
    try r.restoringFixture {
        let w = try pagesTab(r, "K11", pages, env: ["HOTBAR_REDUCE_MOTION": "1"])
        let fifth = pages[4], sixth = pages[5]
        try r.film("plain", w, seconds: 14)
        let before = r.dry ? [] : heights(r, pages)
        let m = r.mark()
        try carry(r, fifth, to: r.dry ? 0 : before[1] - 6)
        let held = r.dry ? [] : heights(r, pages)
        r.check("AX: \(fifth.title) is under the pointer and the pages it passed are a row lower at once", r.dry ? nil :
                    abs(held[4] - Input.pointer().y) < 1.5 && [1, 2, 3].allSatisfy { abs(held[$0] - before[$0] - rowHeight) < 0.6 } && [0, 5].allSatisfy { abs(held[$0] - before[$0]) < 0.6 },
                "before \(before.map { Int($0) }), held \(held.map { Int($0) }), pointer \(point(Input.pointer()))")
        let pills = r.dry ? [] : [fifth, sixth].compactMap { pill(r.settingsWindow, $0)?.frame.midX }
        r.check("AX: \(fifth.title)'s shortcut stays in its column beside a scroll bar", r.dry ? nil : pills.count == 2 && abs(pills[0] - pills[1]) < 1, "\(pills)")
        r.observe("held")
        try r.input.mouseUp()
        try expectMoved(r, fifth, since: m, "a drop")
        pages = reordered(pages, 4, to: 1)
        try expectInPlace(r, pages, "every page is in its new place at once", within: 0)
        expectFile(r, pages, "has \(fifth.title) second")
        try expectEscPutsBack(r, fifth, over: sixth, in: pages)
        r.observe("after Esc")
        try closeSettings(r, r.dry ? nil : r.settingsWindow)
    }
}

let pageListCases: [Case] = [livelyDrag, longList, plainDrag]
