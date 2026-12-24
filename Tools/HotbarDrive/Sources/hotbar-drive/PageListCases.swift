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

/// A height for a check's detail. A row can be missing for a moment while the list changes, and Int(.nan) would crash.
private func shown(_ y: Double) -> String { y.isNaN ? "missing" : "\(Int(y))" }

/// The pages sit one under another in this order, each in its own row.
private func inPlace(_ r: Run, _ pages: [Fixture.Page]) -> (ok: Bool?, detail: String) {
    guard !r.dry else { return (nil, "") }
    let y = heights(r, pages)
    return (zip(y, y.dropFirst()).allSatisfy { abs($1 - $0 - rowHeight) < 1.5 }, zip(pages, y).map { "\($0.title) \(shown($1))" }.joined(separator: ", "))
}

/// In place and at rest: two readings in a row agree, since a spring also passes through its place on the way.
private func expectInPlace(_ r: Run, _ pages: [Fixture.Page], _ what: String, within seconds: Double) throws {
    var rows = inPlace(r, pages)
    if !r.dry {
        _ = try waitUntil(seconds) {
            let last = rows.detail
            rows = inPlace(r, pages)
            return rows.ok == true && rows.detail == last
        }
    }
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
                "before \(before.map(shown)), held \(held.map(shown)), pointer \(point(Input.pointer()))")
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
                "before \(before.map(shown)), held \(held.map(shown)), pointer \(point(Input.pointer()))")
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

private func organizeText(_ r: Run, _ text: String) -> Bool? { r.dry ? nil : r.hotbarWindows.contains { $0.has(text) } }

/// A page's ID, title and apps. The first save also writes the shortcuts an older file gets when it's read.
private func whole(_ page: [String: Any]) -> [String] { [page["id"] as? String ?? "", page["title"] as? String ?? ""] + appsIn(page, "path") }

private func appsIn(_ page: [String: Any], _ key: String) -> [String] { (page["items"] as? [[String: Any]])?.compactMap { $0[key] as? String } ?? [] }

private let organizeAgain = Case("K12", "settings", "Organize\u{2026} in Settings \u{203A} Pages adds pages after yours without your apps, reads nothing before Continue, and Undo removes just the new ones", blocked: standIn) { r in
    let own = Fixture.pages(2)
    try r.restoringFixture {
        _ = try pagesTab(r, "K12", own)
        let opened = r.mark()
        let before = r.dry ? [] : filePages(r)
        try clickElement(r, "settings.organize", title: nil)
        try pause(0.6)
        r.check("AX: the sheet says what it adds and reads", r.dry ? nil :
                    ["Organize", "Adds new pages. Yours stay as they are.", privacyLine].allSatisfy { organizeText(r, $0) == true }, "")
        r.check("AX: it offers Most used and All apps only", r.dry ? nil : elements(r, "onboarding.pick.", title: nil).count == 2, "\(elements(r, "onboarding.pick.", title: nil).map(\.id))")
        try r.panelKey("esc")
        try pause(0.6)
        r.check("AX: Esc closes the sheet", r.dry ? nil : elements(r, "onboarding.pick.", title: nil).isEmpty, "")

        try clickElement(r, "settings.organize", title: nil)
        try pause(0.6)
        try clickElement(r, "onboarding.pick.allApps", title: nil)
        try pause(0.4)
        r.check("app log: nothing was read, even with All apps picked", r.dry ? nil : !r.events(since: opened).contains { $0.event == "organize" }, saw(r, opened))
        r.observe("organize offer")
        var m = r.mark()
        try clickElement(r, "organize.primary", title: nil)
        let read = try r.next("organize", since: m, timeout: 3) { $0.reason == "read" }
        r.check("app log: reading starts with Continue", read != nil, read?.summary ?? saw(r, m))
        if !r.dry { _ = try waitUntil(15) { !elements(r, "onboarding.pages.row.", title: nil).isEmpty } }
        try pause(0.4)
        let made = elements(r, "onboarding.pages.row.", title: nil).count
        r.check("AX: New pages lists what would be added", r.dry ? nil : made > 0 && organizeText(r, "New pages") == true, "\(made) pages")
        r.observe("new pages")

        try clickElement(r, "onboarding.pages.name", title: nil)
        try r.panelKey("cmd+a")
        try r.type("Fresh")
        try r.panelKey("return")
        try pause(0.4)
        r.check("AX: Return while naming keeps the name and the sheet", r.dry ? nil : elements(r, "onboarding.pages.row.", title: nil).count == made, "")

        m = r.mark()
        try clickElement(r, "organize.primary", title: nil)
        let added = try r.next("setting_changed", since: m, timeout: 3) { $0.reason == "pages_organized=\(made)" }
        r.check("app log: \(made) pages are added", added != nil, added?.summary ?? saw(r, m))
        _ = try r.next("saved", since: m)
        try pause(0.6)
        let after = r.dry ? [] : filePages(r)
        r.check("outside: your pages are first and unchanged", r.dry ? nil : after.prefix(own.count).map(whole) == before.map(whole), "\(after.count) pages")
        let new = after.dropFirst(own.count)
        r.check("outside: the new pages follow, the first one renamed", r.dry ? nil : new.count == made && new.first?["title"] as? String == "Fresh", "\(new.count) new")
        let mine = Set(before.flatMap { appsIn($0, "bundleID") })
        r.check("outside: none of your apps is on them", r.dry ? nil : mine.isDisjoint(with: new.flatMap { appsIn($0, "bundleID") }), "\(mine.count) of yours")
        r.check("AX: it says how many were added", organizeText(r, made == 1 ? "Added 1 page" : "Added \(made) pages"), "")
        r.observe("added")

        m = r.mark()
        try clickElement(r, "settings.organize.undo", title: nil)
        let kept = Array(after.prefix(own.count))
        let undone = try r.next("setting_changed", since: m) { $0.reason == "pages_organized_undone" }
        r.check("app log: Undo takes them back", undone != nil, undone?.summary ?? saw(r, m))
        _ = try r.next("saved", since: m)
        r.check("outside: only your pages are left, unchanged", r.dry ? nil : NSArray(array: filePages(r)).isEqual(to: kept), "\(filePages(r).count) pages")
        r.check("AX: Undo is gone", r.dry ? nil : elements(r, "settings.organize.undo", title: nil).isEmpty, "")
        r.observe("undone")
        try closeSettings(r, r.dry ? nil : r.settingsWindow)
    }
}

// The same sheet in Brazilian Portuguese, for its words and its pictures.
private let organizeAgainPT = Case("K13", "settings", "Organize\u{2026} in Settings \u{203A} P\u{E1}ginas, in Brazilian Portuguese", blocked: standIn) { r in
    @MainActor func shows(_ texts: [String], _ what: String) {
        r.check("AX: \(what)", r.dry ? nil : texts.allSatisfy { organizeText(r, $0) == true }, "missing \(texts.filter { organizeText(r, $0) != true })")
        r.observe(what)
    }
    try r.restoringFixture {
        try r.relaunch("K13", languages: ["pt-BR", "en-US"]) { try Fixture.write(Fixture.pages(2), to: $0) }
        let e = try openShelf(r)
        let shelf = r.dry ? nil : r.shelfAX(e)
        try r.click(shelf?.control("Ajustes", roles: [kAXButtonRole]), "the shelf's Ajustes button", in: shelf, on: .shelf)
        try pause(0.8)
        let w = r.dry ? nil : r.hotbarWindows.first { $0.has("Geral") && $0.has("Atalhos") }
        try r.click(w?.control("P\u{E1}ginas", roles: [kAXButtonRole, kAXRadioButtonRole, kAXCheckBoxRole]), "the P\u{E1}ginas tab", in: w, on: .window)
        try pause(0.4)
        try clickElement(r, "settings.organize", title: nil)
        try pause(0.6)
        try clickElement(r, "onboarding.pick.allApps", title: nil)
        try pause(0.3)
        shows(["Organizar", "Adiciona p\u{E1}ginas novas. As suas ficam como est\u{E3}o.", "Mais usados, sugerido", "Todos os apps"], "pt organize offer")
        try clickElement(r, "organize.primary", title: nil)
        if !r.dry { _ = try waitUntil(15) { !elements(r, "onboarding.pages.row.", title: nil).isEmpty } }
        try pause(0.4)
        let made = elements(r, "onboarding.pages.row.", title: nil).count
        shows(["Novas p\u{E1}ginas", made == 1 ? "Adicionar 1 p\u{E1}gina" : "Adicionar \(made) p\u{E1}ginas"], "pt new pages")
        try clickElement(r, "organize.primary", title: nil)
        try pause(0.8)
        shows([made == 1 ? "1 p\u{E1}gina adicionada" : "\(made) p\u{E1}ginas adicionadas", "Desfazer"], "pt added")
    }
}

let pageListCases: [Case] = [livelyDrag, longList, plainDrag, organizeAgain, organizeAgainPT]
