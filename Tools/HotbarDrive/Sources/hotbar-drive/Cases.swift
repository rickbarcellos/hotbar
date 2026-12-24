import AppKit

/// One row of the S2 checklist (03_build/spikes/s2_focus_spaces/CHECKLIST.md), keyed by its id.
struct Case {
    let id: String
    let feature: String
    let title: String
    var env = Env()
    /// A reason this Mac can't run the case, checked before baseline.
    var blocked: (@MainActor (Run) -> String?)?
    let body: @MainActor (Run) throws -> Void

    init(_ id: String, _ feature: String, _ title: String, env: Env = Env(), blocked: (@MainActor (Run) -> String?)? = nil, body: @escaping @MainActor (Run) throws -> Void) {
        self.id = id
        self.feature = feature
        self.title = title
        self.env = env
        self.blocked = blocked
        self.body = body
    }
}

private let textEdit = "com.apple.TextEdit"

private func spotlightShortcutOn() -> Bool {
    let keys = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any]
    return (keys?["64"] as? [String: Any])?["enabled"] as? Bool ?? true
}

private func indexed(_ r: Run) -> Bool {
    shell("/usr/bin/mdfind", ["-name", r.s.appURL.lastPathComponent]).out.contains(r.s.app)
}

private let calculator = "com.apple.calculator"

private func noCalculator(_ r: Run) -> String? {
    r.calculatorIndex == nil ? "Calculator is not on this run's page; \(Fixture.calculator) is missing on this Mac" : nil
}

private func standInOrNoCalculator(_ r: Run) -> String? {
    r.isStandIn ? "the stand-in logs no press or launch lines" : noCalculator(r)
}

private func fewerThanTenIcons(_ r: Run) -> String? {
    r.isStandIn ? "the stand-in shows no name labels" : r.page.count < 10 ? "the fixture page has \(r.page.count) apps on this Mac; H1 hovers cells 8 and 9" : nil
}

private func ms(_ from: UInt64, _ to: UInt64?) -> Double? {
    to.map { (Double($0) - Double(from)) / 1e6 }
}

private func needsTwoDisplays(_ r: Run) -> String? {
    World.displays().count >= 2 ? nil : "needs a second display; one is connected"
}

/// Opens with `open`, presses Esc, types, and expects the letters in TextEdit.
private func escReturnsFocus(_ r: Run, open: (Run, Int) throws -> Void, letters: String) throws {
    let before = r.text()
    let m = r.mark()
    try open(r, m)
    try pause(0.3)
    let m2 = r.mark()
    try r.esc()
    try r.expectHide("esc", since: m2)
    try r.expectFront(textEdit, "TextEdit in front after Esc")
    try r.type(letters)
    try pause(0.3)
    r.check("outside: the letters land in TextEdit", r.text() == before + letters, "text ends with \(String(r.text().suffix(12)).debugDescription)")
}

/// B2: the desktop click closes the shelf and a Dock click right behind it reopens. The Dock item is found
/// before the desktop click, so no Accessibility read sits between the two clicks.
private func noSwallowAfterDesktopClick(_ r: Run) throws {
    let m = r.mark()
    try r.shortcut()
    try r.expectShow("hotkey", since: m)
    try pause(0.3)
    let p = try r.freeDesktopPoint()
    let dock = try r.dockTarget()
    let m2 = r.mark()
    try r.click(p, on: .desktop)
    let up = nowNs()
    try r.clickDock(at: dock)
    r.note(String(format: "harness: the Dock click's mouse-up came %.0f ms after the desktop click's", Double(nowNs() - up) / 1e6))
    let hide = try r.next("hide", since: m2)
    r.check("app log: the desktop click closed it (outside_click)", hide.map { $0.reason == "outside_click" }, hide?.summary ?? "no hide")
    let trigger = try r.next("trigger", since: m2) { $0.trigger == "dock" }
    let gap = hide.flatMap { h in trigger.map { Double($0.tNs &- h.tNs) / 1e6 } }
    r.check("the Dock reopen arrived within 500 ms of the outside click", gap.map { $0 < 500 }, "\(gap.map { String(format: "%.0f ms", $0) } ?? "-")")
    try r.expectShow("dock", since: m2)
    try r.close()
}

func noSpaceSwitch(_ r: Run, since m: Int, spaces: [String: Int], wait: Double = 0.6) throws {
    r.check("app log: no space_changed", try r.none("space_changed", since: m, for: wait))
    if let open = r.openState(since: m) {
        r.note("on_active_space while open: \(open.onActiveSpace). NSWindow.isOnActiveSpace can read false for the .canJoinAllSpaces panel right after a Space switch while the window server shows it, so it is not a pass condition.")
    }
    r.check("outside: no Space switch on any display", Spaces.current() == spaces, "before \(spaces) after \(Spaces.current())")
}

/// E1 and E2: Esc on the other desktop leaves the user there. TextEdit has no window on it, so Hotbar steps aside
/// (hand_back reason hide) instead of activating TextEdit, which would switch Spaces back to TextEdit's desktop.
private func escStaysOnDesktop(_ r: Run, spaces: [String: Int]) throws {
    let m = r.mark()
    let key = r.last?.panelKey == true
    r.check("app log: the shelf is key on this desktop, so Esc reaches it", r.dry ? nil : key, r.last?.summary ?? "no state line")
    if key || r.dry {
        try r.esc()
        _ = try r.expectHide("esc", since: m)
    } else {
        try r.close()
    }
    try pause(0.9)
    let back = r.events(since: m).last { $0.event == "hand_back" }
    r.check("app log: Hotbar steps aside instead of activating an app with no window here", back.map { $0.reason == "hide" } ?? true,
            back?.summary ?? "no hand_back: Hotbar wasn't active")
    r.check("outside: Esc leaves the Spaces as they were", Spaces.current() == spaces,
            "before \(spaces) after \(Spaces.current()), frontmost \(World.frontmost()?.bundle ?? "?")")
}

/// C cases: a non-Dock reopen anchors like the shortcut (same frame) and never at the pointer. A reopen makes Hotbar
/// active, so Esc hands focus back to app, the one in front before the reopen.
private func anchoredLikeShortcut(_ r: Run, _ e: StateEvent?, handBackTo app: (bundle: String, name: String)) throws {
    let pointer = Input.pointer()
    r.check("not anchored at the pointer", e.map { abs($0.cg.midX - pointer.x) > 4 }, "shelf midX \(e?.cg.midX ?? 0), pointer x \(pointer.x)")
    try pause(0.3)
    let m0 = r.mark()
    try r.esc()
    try r.expectHide("esc", since: m0)
    try expectHandBack(r, "Esc after the reopen", to: app, since: m0)
    let m = r.mark()
    try r.shortcut()
    let s = try r.expectShow("hotkey", since: m)
    r.sameFrame("anchored like the shortcut: same frame as a shortcut open at the same pointer", e, s)
    try r.close()
}

/// A10, F2, C1 and C4: after a close of a shelf Hotbar was active for, Hotbar names the app it hands focus back to (TextEdit
/// unless given), that app takes the menu bar and keyboard focus, and Finder never comes forward unless it is that app.
private func expectHandBack(_ r: Run, _ when: String, to app: (bundle: String, name: String) = (textEdit, "TextEdit"), since m: Int) throws {
    let back = try r.next("hand_back", since: m)
    r.check("app log: \(when): hand_back to \(app.name)", back.map { $0.app == app.bundle }, back?.summary ?? "no hand_back within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    try r.expectFront(app.bundle, "\(when): \(app.name) in front")
    let pid = app.bundle == textEdit ? r.textPID : NSRunningApplication.runningApplications(withBundleIdentifier: app.bundle).first?.processIdentifier
    r.check("outside: \(when): keyboard focus in \(app.name)", r.dry ? nil : World.focusedPID() == pid, "\(World.focused())")
    guard app.bundle != finder else { return }
    r.check("app log: \(when): Finder never comes forward", try r.none("app_activated", since: m, for: 0.6) { $0.frontmost == finder },
            r.events(since: m).filter { $0.event == "app_activated" }.map(\.summary).joined(separator: " | "))
}

private let finder = "com.apple.finder"
private let finderApp = (bundle: finder, name: "Finder")
private let textEditApp = (bundle: textEdit, name: "TextEdit")

private func noPages(_ r: Run) -> String? {
    if r.isStandIn { return "the stand-in has one page" }
    if r.noticeStrip > 0 { return "a notice strip shows; the Pages cases measure the title, grid, pitch and dots without one" }
    let pages = r.pages
    guard pages.count == Fixture.defaultPages, pages.allSatisfy({ !$0.items.isEmpty }) else {
        return "the Pages cases need the \(Fixture.defaultPages)-page fixture with apps on every page; this run's library has \(pages.map { "\($0.id): \($0.items.count) apps" })"
    }
    return nil
}

private func name(_ app: Fixture.App) -> String { URL(fileURLWithPath: app.path).deletingPathExtension().lastPathComponent }

private func pageShown(_ r: Run, _ e: StateEvent?, _ page: Fixture.Page, _ how: String) {
    r.check("app log: \(how) opens on \(page.title)", r.dry ? nil : e?.page == page.id, e?.summary ?? "no show")
}

/// One page line to page with reason, then no second page change and no close while the flip settles.
@discardableResult
private func expectFlip(_ r: Run, to page: Fixture.Page, reason: String, since m: Int) throws -> StateEvent? {
    let e = try r.next("page", since: m, timeout: 2)
    r.check("app log: page \(page.id), reason \(reason)", e.map { $0.page == page.id && $0.reason == reason },
            e?.summary ?? "no page line within 2 s; saw \(r.events(since: m).map(\.summary))")
    try pause(0.8)
    let flips = r.events(since: m).filter { $0.event == "page" }
    r.check("app log: exactly one page change", r.dry ? nil : flips.count == 1, flips.map(\.summary).joined(separator: " | "))
    r.check("outside: the shelf stays open on \(page.title)", r.dry ? nil : r.shelfWindow(e) != nil && !r.events(since: m).contains { $0.event == "hide" },
            "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
    r.observe("on \(page.title)")
    return e
}

private func expectNoFlip(_ r: Run, _ what: String, since m: Int) throws {
    r.check("app log: \(what) changes no page", try r.none("page", since: m, for: 1.0),
            r.events(since: m).filter { $0.event == "page" || $0.event == "hide" }.map(\.summary).joined(separator: " | "))
}

private func checkPageFocus(_ r: Run, long: Fixture.Page, short: Fixture.Page, empty: Fixture.Page) throws {
    func arrows(_ count: Int) throws {
        let m = r.mark()
        for _ in 0..<count { try r.shelfKey("right") }
        let index = count - 1
        let focus = try r.next("focus", since: m) { $0.reason == "arrow" && $0.index == index }
        r.check("app log: Right selects cell \(index)", focus != nil, focus?.summary ?? "no matching focus")
        r.observe("selected cell \(index)")
    }

    func noSelection(_ page: Fixture.Page) throws -> Bool {
        guard r.dry || r.lastPage == page.id else {
            r.check("app log: \(page.title) is current before Return", false, r.lastPage ?? "no page")
            return false
        }
        let m = r.mark()
        try r.shelfKey("return")
        try pause(0.6)
        let events = r.events(since: m)
        let quiet = !events.contains { ["launch", "hide", "popover_opened"].contains($0.event) }
        let alive = World.alive(r.targetPID)
        let open = r.shelfWindow(r.last) != nil
        r.check("app log: Return on \(page.title) opens nothing", quiet, events.map(\.summary).joined(separator: " | "))
        r.check("outside: Hotbar survives Return on \(page.title) with the shelf open", alive && open,
                "alive \(alive), shelf visible \(open)")
        return r.dry || (quiet && alive && open)
    }

    func jump(_ number: Int, to page: Fixture.Page) throws {
        let m = r.mark()
        try r.pageShortcut(number)
        try expectFlip(r, to: page, reason: "shortcut", since: m)
    }

    let m = r.mark()
    try r.pageShortcut(1)
    pageShown(r, try r.expectShow("page_shortcut", since: m), long, "page shortcut")
    try arrows(6)
    try jump(2, to: short)
    guard try noSelection(short) else { return }
    try arrows(1)
    try jump(3, to: empty)
    guard try noSelection(empty) else { return }

    try jump(1, to: long)
    try arrows(6)
    for (key, page) in [("pagedown", short), ("pageup", long)] {
        let start = r.mark()
        try r.shelfKey(key)
        try expectFlip(r, to: page, reason: "key", since: start)
        let focus = try r.next("focus", since: start)
        r.check("app log: \(key) carries focus to cell 0", focus.map { $0.reason == "page" && $0.index == 0 }, focus?.summary ?? "no focus")
    }
    try jump(2, to: short)
    guard try noSelection(short) else { return }
    try arrows(1)
    try r.close()
    let reopen = r.mark()
    try r.pageShortcut(2)
    pageShown(r, try r.expectShow("page_shortcut", since: reopen), short, "reopen")
    guard try noSelection(short) else { return }
    try arrows(1)
    let selected = r.mark()
    try r.shelfKey("return")
    let launch = try r.next("launch", since: selected)
    r.check("app log: Return on a fresh selection launches Calculator",
            launch.map { $0.app == calculator && $0.reason == "return" }, launch?.summary ?? "no launch")
    try r.expectHide("launch", since: selected)
    try r.expectFront(calculator, "Calculator comes to the front", timeout: 5)
}

/// A swipe over the grid, 24 steps by default. Returns the state-log mark taken before it.
private func swipe(_ r: Run, _ e: StateEvent?, _ dy: Int32, dx: Int32 = 0, steps: Int = 24, interval: Double = 0.016) throws -> Int {
    let m = r.mark()
    try r.swipe(e, dy: dy, dx: dx, steps: steps, interval: interval)
    return m
}

/// Wheel notches over the grid. Returns the state-log mark taken before them.
private func notch(_ r: Run, _ e: StateEvent?, _ n: Int) throws -> Int {
    let m = r.mark()
    try r.wheel(e, n)
    return m
}

/// Holds cell 0 down, drags to the title bar and lets go there: the press names the page that takes clicks, and nothing
/// launches, moves or leaves the page.
private func expectCellZero(_ r: Run, _ page: Fixture.Page, _ e: StateEvent?) throws {
    let app = page.items[0]
    let m = r.mark()
    try r.pressAndDragToTitle(0, e)
    let press = try r.next("press", since: m)
    r.check("app log: a press on cell 0 hits \(page.title)'s \(name(app))", r.dry ? nil : press?.app == app.bundleID,
            press?.summary ?? "no press within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    let quiet = try r.none("launch", since: m, for: 0.4)
    r.check("app log: letting go on the title launches nothing and keeps it open", quiet.map { $0 && !r.events(since: m).contains { $0.event == "hide" } },
            r.events(since: m).filter { $0.event == "launch" || $0.event == "hide" }.map(\.summary).joined(separator: " | "))
    r.check("app log: letting go on the title moves and removes nothing", r.dry ? nil : !r.events(since: m).contains { $0.event == "move" || $0.event == "remove" },
            r.events(since: m).filter { $0.event == "move" || $0.event == "remove" || $0.event == "drag_ended" }.map(\.summary).joined(separator: " | "))
}

/// Opens the page menu with a click on the title and checks it from both sides.
func openPageMenu(_ r: Run, _ e: StateEvent?) throws {
    guard let e else {
        if r.dry { r.record("would-click-title", [:]); return }
        throw DriveError.setup("no shelf frame to find the title in")
    }
    let m = r.mark()
    try r.click(r.shelfPoint(e, x: 60, down: 28), on: .shelf)
    let opened = try r.next("menu_opened", since: m)
    r.check("app log: menu_opened", opened != nil, opened?.summary ?? "no menu_opened within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    var menu: Win?
    let shown = r.dry ? nil : try waitUntil(1) {
        menu = r.pageMenuWindow()
        return menu != nil
    }
    r.check("outside: Hotbar's menu window on screen", shown, menu.map { "window \($0.id) layer \($0.layer) at \(rect($0.bounds))" } ?? "target windows \(World.windows(pid: r.targetPID).map(\.json))")
    if let menu {
        r.note("page menu at \(rect(menu.bounds)); the contract puts its top-left 13 pt in from the shelf's left (\(e.cg.minX + 13)) and 48 pt below its top (\(e.cg.minY + 48)).")
    }
    r.observe("page menu")
}

func checkPageMenu(_ r: Run, _ pages: [Fixture.Page], current: Int) -> [PageMenuItem] {
    let all = r.dry ? [] : r.pageMenuItems(), items = Array(all.prefix(pages.count)), rest = all.dropFirst(pages.count).filter { !$0.title.isEmpty }
    r.check("AX: the menu lists the pages in order", items.map(\.title) == pages.map(\.title), "\(items.map(\.title))")
    r.check("AX: under them, only Copy Picture of \u{201C}\(pages[current].title)\u{201D}, with no \u{2713}", rest.map(\.title) == [copyPictureTitle(pages[current])] && rest.allSatisfy(\.mark.isEmpty),
            rest.map { "\($0.title): \($0.mark.debugDescription)" }.joined(separator: ", "))
    r.check("AX: \u{2713} on \(pages[current].title) only", items.count == pages.count && items.indices.allSatisfy { (items[$0].mark == "\u{2713}") == ($0 == current) },
            items.map { "\($0.title): \($0.mark.debugDescription)" }.joined(separator: ", "))
    r.check("AX: key equivalents \u{2325}\u{2318}1 to \u{2325}\u{2318}\(pages.count)", items.count == pages.count && items.indices.allSatisfy { items[$0].key == "\($0 + 1)" && items[$0].modifiers == 2 },
            items.map { "\($0.title): \($0.key.debugDescription) modifiers \($0.modifiers)" }.joined(separator: ", "))
    return items
}

func expectMenuClosed(_ r: Run, since m: Int) throws {
    let closed = try r.next("menu_closed", since: m)
    r.check("app log: menu_closed", closed != nil, closed?.summary ?? "no menu_closed within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    r.check("outside: the menu window is gone", r.dry ? nil : try waitUntil(1) { r.pageMenuWindow() == nil }, "target windows \(World.windows(pid: r.targetPID).map(\.json))")
}

/// H4: captures the shelf and reads the dot column: the current dot's capsule is bright 7 pt above and below its centre,
/// and 7 pt above every other dot is background. Geometry from the contract, in shelf points from the top.
private func checkDots(_ r: Run, _ e: StateEvent?, current: Int, of n: Int, label: String) {
    let what = "pixels: the capsule marks page \(current + 1) of \(n)"
    guard let e, !r.dry else { return r.check(what, nil, "no shelf frame") }
    let file = URL(fileURLWithPath: r.s.out).appending(path: "screens/H4_dots_\(label).png")
    guard let pixels = Shots.capture(e.cg, to: file) else { return r.check(what, false, "screencapture of \(rect(e.cg)) failed") }
    r.record("screenshot", ["label": "dots \(label)", "files": [file.path]])
    let rows = ((e.frame[3] - 104) / 96).rounded()
    var y = 73 + rows * 48 - Double(20 + 12 * (n - 1)) / 2
    let x = e.cg.minX + e.frame[2] - 24
    var bright: [Double] = [], dark: [Double] = [], parts: [String] = []
    for i in 0..<n {
        let size = i == current ? 20.0 : 6.0
        let centre = e.cg.minY + y + size / 2
        y += size + 6
        let above = pixels.luma(at: CGPoint(x: x, y: centre - 7))
        if i == current {
            let below = pixels.luma(at: CGPoint(x: x, y: centre + 7))
            bright += [above, below]
            parts.append("dot \(i + 1) (current) \(Int(above)) above, \(Int(below)) below")
        } else {
            dark.append(above)
            parts.append("dot \(i + 1) \(Int(above)) above")
        }
    }
    let floor = bright.min() ?? 0
    let backing = NSScreen.screens.first { $0.frame.contains(CGPoint(x: e.frame[0] + 1, y: e.frame[1] + 1)) }?.backingScaleFactor ?? 0
    r.check(what, floor >= 140 && dark.allSatisfy { $0 <= floor - 60 },
            "luma \(parts.joined(separator: "; ")); bright needs >= 140 and background 60 below it; \(pixels.scale) px per pt (display backing \(backing)); \(file.lastPathComponent)")
}

/// B7: a point in the Dock's band beside its icon row, on bare desktop or the Dock's own background: 60 pt past either
/// end, or the middle of the gap between that end and the display's edge when the row nearly fills the display (a
/// 1024 pt runner display leaves about 30 pt each side).
private func dockBandPoint(_ r: Run) throws -> CGPoint {
    guard let dock = World.dock(), let host = dock.host else {
        if r.dry { return .zero }
        throw DriveError.setup("no Dock, or no display hosts it")
    }
    let l = dock.list, b = host.bounds
    let spots: [CGPoint] = switch dock.edge {
    case .bottom: [CGPoint(x: l.minX - 60, y: l.midY), CGPoint(x: l.maxX + 60, y: l.midY), CGPoint(x: (b.minX + l.minX) / 2, y: l.midY), CGPoint(x: (l.maxX + b.maxX) / 2, y: l.midY)]
    case .left, .right: [CGPoint(x: l.midX, y: l.minY - 60), CGPoint(x: l.midX, y: l.maxY + 60), CGPoint(x: l.midX, y: (b.minY + l.minY) / 2), CGPoint(x: l.midX, y: (l.maxY + b.maxY) / 2)]
    }
    guard let p = spots.first(where: { host.bounds.insetBy(dx: 10, dy: 10).contains($0) && r.allows(.dockBand, World.topWindow(at: $0)) }) ?? (r.dry ? spots[0] : nil) else {
        throw DriveError.setup("no point beside the Dock's icons is bare desktop or Dock background: \(spots.map { "\(point($0)) on \(World.topWindow(at: $0)?.owner ?? "nothing")" })")
    }
    r.record("dock-band-point", ["at": point(p), "dock_list": rect(l), "edge": dock.edge.rawValue])
    return p
}

private func sideDock(_ id: String, _ edge: DockEdge) -> Case {
    Case(id, "dock-click", "Dock on the \(edge.rawValue): opens beside the Dock at the click height; the shortcut reuses that point", env: Env(orientation: edge)) { r in
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        r.checkBesideDock(e, c)
        try r.close()
        let m2 = r.mark()
        try r.shortcut()
        let s = try r.expectShow("hotkey", since: m2)
        r.sameFrame("the shortcut reuses the Dock-click point", e, s)
        try r.close()
    }
}

// MARK: Filling pages (M4)

private let chess = "/System/Applications/Chess.app"
private let chessID = "com.apple.Chess"
private let notes = "/System/Applications/Notes.app"
/// Where J6's library says Calculator is: absent, while LaunchServices knows the copy in /System/Applications.
private let movedCalculator = "/Applications/Calculator.app"
private let gone = Fixture.App(bundleID: "app.hotbar.fixture.gone", path: "/Applications/Gone.app")
private let goneToo = Fixture.App(bundleID: "app.hotbar.fixture.gone-too", path: "/Applications/Gone Too.app")
private let backupApps = ["/System/Applications/Notes.app", "/System/Applications/Calendar.app", "/System/Applications/Reminders.app"]

/// Each filling case relaunches on its own copy of the three-page fixture, so this Mac must give it four apps on page 2
/// (J1 drops on cell 3), three on page 3, and a full page 1 where a refusal needs one.
private func noFilling(_ r: Run, full: Bool = false) -> String? {
    if r.isStandIn { return "the stand-in has no drag and drop and no library file" }
    let pages = Fixture.pages()
    guard pages.count == Fixture.defaultPages, pages[1].items.count >= 4, pages[2].items.count >= 3 else {
        return "the filling cases need the fixture's page 2 with 4 apps and page 3 with 3; this Mac gives \(pages.map { "\($0.id): \($0.items.count) apps" })"
    }
    if full, pages[0].items.count < 24 { return "page 1 holds \(pages[0].items.count) apps on this Mac; the refusal needs a full page of 24" }
    return nil
}

private func noFinderDrag(_ r: Run, full: Bool = false) -> String? {
    noFilling(r, full: full) ?? (Fixture.app(chess) == nil ? "\(chess) is missing on this Mac" : nil)
}

/// The copies of Calculator that LaunchServices lists and that exist on disk, other than where J6's library says it is.
private func calculatorCopies() -> [String] {
    Set(NSWorkspace.shared.urlsForApplications(withBundleIdentifier: calculator).map(\.standardizedFileURL.path))
        .filter { $0 != movedCalculator && FileManager.default.fileExists(atPath: $0) }.sorted()
}

private func noMissingApps(_ r: Run) -> String? {
    if r.isStandIn { return "the stand-in has no missing-app tiles" }
    if FileManager.default.fileExists(atPath: movedCalculator) { return "\(movedCalculator) exists on this Mac; J6 needs it absent so Calculator's tile is missing" }
    let copies = calculatorCopies()
    guard copies.count == 1 else { return "LaunchServices lists \(copies.count) copies of \(calculator) on disk (\(copies)); the popover offers Use only for exactly one" }
    if let lacking = [chess, notes].first(where: { Fixture.app($0) == nil }) { return "\(lacking) is missing on this Mac" }
    return nil
}

/// pages with page id's apps changed.
private func edited(_ pages: [Fixture.Page], _ id: String, _ change: (inout [Fixture.App]) -> Void) -> [Fixture.Page] {
    pages.map { page in
        guard page.id == id else { return page }
        var items = page.items
        change(&items)
        return Fixture.Page(id: page.id, title: page.title, items: items)
    }
}

/// Opens the shelf on page n with \u{2325}\u{2318}n and returns the show line.
private func openOn(_ r: Run, _ n: Int, _ page: Fixture.Page) throws -> StateEvent? {
    let m = r.mark()
    try r.pageShortcut(n)
    let e = try r.expectShow("page_shortcut", since: m)
    pageShown(r, e, page, "\u{2325}\u{2318}\(n)")
    try pause(0.3)
    return e
}

/// Teardown: closes a shelf a page shortcut opened with the same shortcut. Not a check.
private func closeOn(_ r: Run, _ n: Int) throws {
    guard !r.dry, r.last?.panelVisible == true else { return }
    try r.pageShortcut(n)
    _ = try waitUntil(1.5) { r.last?.panelVisible == false }
    try pause(0.4)
}

/// Presses cell index and drags 12 pt up inside it, past the 5 pt that starts an icon drag. drag_began names the app,
/// its page and its cell, and the button stays down.
private func pickUp(_ r: Run, _ index: Int, of page: Fixture.Page, _ e: StateEvent, since m: Int) throws {
    let p = r.shelfIconPoint(index, e), app = page.items[index]
    try r.pressShelfIcon(index, e)
    try r.input.drag(to: CGPoint(x: p.x, y: p.y - 12), duration: 0.03)
    let began = try r.next("drag_began", since: m)
    r.check("app log: drag_began with \(name(app)) from \(page.title)'s cell \(index)", r.dry ? nil : began.map { $0.app == app.bundleID && $0.page == page.id && $0.index == index },
            began?.summary ?? "no drag_began within 1.5 s; saw \(r.events(since: m).map(\.summary))")
}

/// Glides the held drag to p (in one step with glide 0), rests there and lets go. The click rule for target is checked
/// at p before the glide, while nothing rides under the pointer there. Returns the mark taken before the release.
private func letGo(_ r: Run, at p: CGPoint, on target: ClickTarget, glide: Double = 0.15, rest: Double = 0.3) throws -> Int {
    try r.require(target, at: p, "letting go")
    try r.input.drag(to: p, duration: glide)
    try r.input.hold(rest)
    let m = r.mark()
    try r.input.mouseUp()
    return m
}

/// Glides the held drag onto cell index and rests there: the app logs refused with reason over page.
private func expectRefused(_ r: Run, _ reason: String, over page: Fixture.Page, cell index: Int, _ e: StateEvent, app: String, since m: Int) throws {
    let cell = r.shelfIconPoint(index, e)
    try r.require(.shelf, at: cell, "letting go")
    try r.input.drag(to: cell, duration: 0.15)
    try r.input.hold(0.4)
    let refused = try r.next("refused", since: m) { $0.reason == reason }
    r.check("app log: refused \(reason) over \(page.title)", r.dry ? nil : refused.map { $0.app == app && $0.page == page.id },
            refused?.summary ?? "no refused \(reason) within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    r.observe("refused \(reason)")
}

private func expectEnded(_ r: Run, _ reason: String, since m: Int) throws {
    let ended = try r.next("drag_ended", since: m)
    r.check("app log: drag_ended \(reason)", ended.map { $0.reason == reason }, ended?.summary ?? "no drag_ended within 1.5 s; saw \(r.events(since: m).map(\.summary))")
}

/// saved, then the library file decodes to exactly pages.
private func expectSaved(_ r: Run, since m: Int, _ pages: [Fixture.Page], _ what: String) throws {
    let saved = try r.next("saved", since: m)
    r.check("app log: saved", saved != nil, saved?.summary ?? "no saved within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    let file = r.pages
    r.check("outside: the library file \(what)", r.dry ? nil : file == pages, file == pages ? file.map { "\($0.id): \($0.items.map(name))" }.joined(separator: "; ")
            : "file \(file.map { "\($0.id): \($0.items.map(\.path))" }), expected \(pages.map { "\($0.id): \($0.items.map(\.path))" })")
}

/// After a drop: move with app onto page at index from source, drag_ended dropped, saved, and the file holding pages.
private func expectMove(_ r: Run, _ app: Fixture.App, to page: Fixture.Page, from source: Fixture.Page, index: Int, since m: Int, _ pages: [Fixture.Page]) throws {
    let move = try r.next("move", since: m)
    r.check("app log: move \(name(app)) to \(page.title)'s cell \(index) from \(source.title)",
            r.dry ? nil : move.map { $0.app == app.bundleID && $0.page == page.id && $0.from == source.id && $0.index == index },
            move?.summary ?? "no move within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    try expectEnded(r, "dropped", since: m)
    try expectSaved(r, since: m, pages, "holds the new order")
}

/// Holds the drag still on a flip zone until the app turns the page (page, reason drag), at most 1.5 s. The turn must
/// land on page and wait for the half-second hold. Returns false when no turn came. It observes nothing, so the drag
/// can leave a band before the next half second turns another page.
private func holdForTurn(_ r: Run, to page: Fixture.Page, on zone: String, since m: Int) throws -> Bool {
    let arrived = nowNs()
    r.record("hold", ["on": zone, "until": "page \(page.id)"])
    let turn = try r.next("page", since: m) { $0.reason == "drag" }
    let waited = ms(arrived, turn?.tNs)
    r.check("app log: holding on \(zone) turns to \(page.title) (page, reason drag)", r.dry ? nil : turn?.page == page.id,
            turn?.summary ?? "no page line within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    r.check("app log: the page turns only after the hold (at least 400 ms)", r.dry ? nil : (waited ?? 0) >= 400,
            waited.map { String(format: "%.0f ms after the drag reached ", $0) + zone } ?? "no turn")
    return r.dry || turn != nil
}

/// A drop a full page can't take: the shelf turns to the page that took it (page, reason drag) and nothing is refused.
private func expectOverflowTurn(_ r: Run, to page: Fixture.Page, since m: Int) {
    let turn = r.events(since: m).last { $0.event == "page" && $0.reason == "drag" }
    r.check("app log: the shelf turns to \(page.title), where the drop landed", r.dry ? nil : turn?.page == page.id,
            turn?.summary ?? "no page line; saw \(r.events(since: m).map(\.summary))")
    r.check("app log: nothing is refused", r.dry ? nil : !r.events(since: m).contains { $0.event == "refused" },
            r.events(since: m).filter { $0.event == "refused" }.map(\.summary).joined(separator: " | "))
}

private func expectOneTurn(_ r: Run, since m: Int) {
    let turns = r.events(since: m).filter { $0.event == "page" }
    r.check("app log: exactly one page turn in the drag", r.dry ? nil : turns.count == 1, turns.map(\.summary).joined(separator: " | "))
}

/// Drags the Finder copy in, opens the shelf on page n with \u{2325}\u{2318}n mid-drag, rests on cell 5 and lets go: the
/// app logs refused with reason and ends the drag refused, adds nothing, and the library file keeps its bytes.
/// Returns false when the shelf never opened.
private func refusedFinderDrop(_ r: Run, _ copy: FinderCopy, _ n: Int, _ page: Fixture.Page, _ reason: String, file before: Data?) throws -> Bool {
    let m = r.mark()
    try r.startFinderDrag(copy)
    try r.pageShortcut(n)
    guard let e = try r.expectShow("page_shortcut", since: m) else { return false }
    pageShown(r, e, page, "\u{2325}\u{2318}\(n) mid-drag")
    try expectRefused(r, reason, over: page, cell: 5, e, app: chessID, since: m)
    let m2 = r.mark()
    try r.input.mouseUp()
    try expectEnded(r, "refused", since: m2)
    r.check("app log: nothing added", try r.none("add", since: m, for: 0.5), r.events(since: m).filter { $0.event == "add" }.map(\.summary).joined(separator: " | "))
    r.check("outside: the library file keeps its bytes", r.dry ? nil : r.libraryBytes == before, "\(r.libraryBytes?.count ?? 0) bytes, \(before?.count ?? 0) before")
    return true
}

/// Clicks a missing tile: it launches nothing and opens the popover with reason, whose AX title and buttons match.
/// Returns the buttons' frames.
private func openMissing(_ r: Run, _ e: StateEvent, _ index: Int, _ app: Fixture.App, _ reason: String, title: String, buttons: [String]) throws -> [String: CGRect] {
    let m = r.mark()
    try r.clickShelfIcon(index, e)
    let opened = try r.next("popover_opened", since: m)
    r.check("app log: a click on \(name(app))'s tile opens the popover, reason \(reason)", r.dry ? nil : opened.map { $0.app == app.bundleID && $0.reason == reason },
            opened?.summary ?? "no popover_opened within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    r.check("app log: the click launches nothing", try r.none("launch", since: m, for: 0.3), r.events(since: m).filter { $0.event == "launch" }.map(\.summary).joined(separator: " | "))
    var popover: (texts: [String], buttons: [String: CGRect])?
    _ = r.dry ? false : try waitUntil(1.5) {
        popover = r.missingPopover()
        return popover != nil
    }
    let use = buttons.contains { $0.hasPrefix("Use ") }
    r.check("AX: the popover reads \"\(title)\" with \(buttons.joined(separator: ", "))",
            r.dry ? nil : popover.map { p in p.texts.contains(title) && buttons.allSatisfy { p.buttons[$0] != nil } && (use || !p.buttons.keys.contains { $0.hasPrefix("Use ") }) },
            popover.map { "texts \($0.texts), buttons \($0.buttons.keys.sorted())" } ?? "no window with a Remove button in Hotbar's AX tree")
    r.observe("popover for \(name(app))")
    return popover?.buttons ?? [:]
}

/// A real click on a popover button. Returns false when the popover has no such button.
private func pressPopover(_ r: Run, _ buttons: [String: CGRect], _ title: String) throws -> Bool {
    guard let f = buttons[title] else {
        r.record("no-popover-button", ["button": title, "buttons": buttons.keys.sorted()])
        return r.dry
    }
    try r.click(CGPoint(x: f.midX, y: f.midY), on: .popover)
    return true
}

private func expectRelink(_ r: Run, _ app: Fixture.App, _ reason: String, on page: Fixture.Page, since m: Int, timeout: Double = 1.5) throws {
    let relink = try r.next("relink", since: m, timeout: timeout)
    r.check("app log: relink reason \(reason) to \(app.path)", r.dry ? nil : relink.map { $0.app == app.bundleID && $0.page == page.id && $0.path == app.path && $0.reason == reason },
            relink?.summary ?? "no relink within \(timeout) s; saw \(r.events(since: m).map(\.summary))")
}

private let warmUpCase = Case("A11", "shortcut", "Letters typed while Hotbar launches land in the app in front; the warm-up never takes key", blocked: { r in
    r.isStandIn ? "the stand-in's warm-up makes its panel key by design" : nil
}) { r in
    try r.restoringFixture {
        let before = r.text()
        let letters = "typedwhilelaunching"
        let typed = try r.relaunchTyping("A11", letters: letters) { try Fixture.write(to: $0) }
        r.check("outside: every letter went out while TextEdit held focus", typed == letters, "posted \(typed.debugDescription) of \(letters.debugDescription); see typing-stopped in steps.jsonl")
        r.check("outside: the letters land in TextEdit", r.text() == before + typed, "text ends with \(String(r.text().suffix(24)).debugDescription)")
        let key = r.events(since: r.launchMark).filter { $0.event == "became_key" }
        r.check("app log: the panel never became key during the launch", r.dry ? nil : key.isEmpty, key.map(\.summary).joined(separator: " | "))
        r.expectFrontNow(textEdit, "TextEdit kept the menu bar through the launch")
        let m = r.mark()
        try r.shortcut()
        try r.expectShow("hotkey", since: m)
        try pause(0.3)
        let open = r.openState(since: m)
        r.check("app log: the first open after the launch is key", open.map(\.panelKey), open?.summary ?? "no open state")
        try r.close()
    }
}

private let dockBandPressCase = Case("B7", "dock-click", "A middle-button press in the Dock band closes the shelf and doesn't swallow the next Dock click", env: Env(autohide: false, clickRevealsDesktop: false)) { r in
    let m = r.mark()
    try r.shortcut()
    try r.expectShow("hotkey", since: m)
    try pause(0.3)
    let p = try dockBandPoint(r)
    let m2 = r.mark()
    try r.require(.dockBand, at: p, "a middle-button press")
    try r.input.otherClick(at: p, button: .center)
    try r.expectHide("outside_click", since: m2)
    try pause(0.6)
    let m3 = r.mark()
    _ = try r.clickDock()
    let swallowed = try r.none("trigger", since: m3, for: 1.0) { $0.reason == "swallowed" }
    r.check("app log: the Dock click's reopen isn't swallowed", swallowed, r.events(since: m3).filter { $0.event == "trigger" }.map(\.summary).joined(separator: " | "))
    try r.expectShow("dock", since: m3)
    try r.expectFront(r.s.bundleID, "the app takes the menu bar (expected after a Dock click)")
    try r.close()
}

private let checklistCases: [Case] = [
    Case("A1", "shortcut", "Shortcut opens with no focus theft") { r in
        let spaces = Spaces.current()
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        r.check("app log: frontmost at show is TextEdit", e.map { $0.frontmost == textEdit }, e?.frontmost ?? "")
        try pause(0.6)
        let open = r.openState(since: m)
        r.check("app log: TextEdit still frontmost while open", open.map { $0.frontmost == textEdit }, open?.summary ?? "")
        if let open { r.note("app_active while open: \(open.appActive). AppKit reports the app active whenever the non-activating panel is key, which A2 needs, so it is not a pass condition.") }
        r.expectFrontNow(textEdit, "TextEdit keeps the menu bar")
        r.check("app log: the app never became frontmost", try r.none("app_activated", since: m, for: 0) { $0.frontmost == r.s.bundleID })
        r.check("outside: no Space switch", Spaces.current() == spaces)
        try r.close()
    },
    Case("A2", "shortcut", "Keys go to the shelf while it is open") { r in
        let before = r.text()
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        try pause(0.3)
        let open = r.openState(since: m)
        r.check("app log: shelf is key before typing", open.map(\.panelKey), open?.summary ?? (e == nil ? "no show" : ""))
        let typed = r.tsvCount("typed")
        try r.type("q")
        try pause(0.4)
        r.check("outside: TextEdit text unchanged", r.text() == before, "\(before.count) chars before, \(r.text().count) after")
        r.check("app log: shelf still open", try r.none("hide", since: m, for: 0))
        if let typed {
            r.check("stand-in TSV logged typed (S2 only)", r.tsvCount("typed").map { $0 > typed })
        }
        try r.close()
    },
    Case("A3", "shortcut", "Esc returns focus") { r in
        try escReturnsFocus(r, open: { r, m in try r.shortcut(); try r.expectShow("hotkey", since: m) }, letters: "abc")
    },
    Case("A4", "shortcut", "The same shortcut closes") { r in
        let m = r.mark()
        try r.shortcut()
        try r.expectShow("hotkey", since: m)
        try pause(0.4)
        r.expectFrontNow(textEdit, "TextEdit in front while open")
        let m2 = r.mark()
        try r.shortcut()
        try r.expectHide("same_trigger", since: m2)
        r.check("app log: the app never became frontmost", try r.none("app_activated", since: m, for: 0) { $0.frontmost == r.s.bundleID })
        try pause(0.4)
        r.expectFrontNow(textEdit, "TextEdit in front after close")
    },
    Case("A5", "dock-click", "Dock click opens above the icon") { r in
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        r.checkBesideDock(e, c)
        try r.expectFront(r.s.bundleID, "the app takes the menu bar (expected after a Dock click)")
        try r.close()
    },
    Case("A6", "dock-click", "Dock click again closes and hands focus back") { r in
        let m = r.mark()
        _ = try r.clickDock()
        try r.expectShow("dock", since: m)
        try pause(0.5)
        let m2 = r.mark()
        _ = try r.clickDock()
        try r.expectHide(nil, since: m2)
        r.check("app log: no reopen within 1 s", try r.none("show", since: m2, for: 1.0), r.events(since: m2).map(\.summary).joined(separator: " | "))
        try r.expectFront(textEdit, "TextEdit in front again")
    },
    Case("A7", "dock-click", "Esc after a Dock click returns focus") { r in
        try escReturnsFocus(r, open: { r, m in _ = try r.clickDock(); try r.expectShow("dock", since: m) }, letters: "def")
    },
    Case("A8", "outside-click", "An outside click closes and TextEdit keeps focus") { r in
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        let m2 = r.mark()
        try r.clickTextEdit(avoiding: e?.cg)
        try r.expectHide("outside_click", since: m2)
        try pause(0.4)
        r.expectFrontNow(textEdit, "TextEdit keeps focus")
        r.check("outside: keyboard focus in TextEdit", World.focusedPID() == r.textPID, "\(World.focused())")
    },
    Case("A9", "launch", "An icon darkens on mouse-down and launches on mouse-up, also when its app is already running", blocked: standInOrNoCalculator) { r in
        let icon = r.calculatorIndex ?? 0
        try r.launching([calculator]) {
            let m = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: m)
            try pause(0.3)
            let m2 = r.mark()
            try r.pressShelfIcon(icon, e)
            let press = try r.next("press", since: m2)
            r.check("app log: press on Calculator", r.dry ? nil : press?.app == calculator, press?.summary ?? "no press within 1.5 s; saw \(r.events(since: m2).map(\.summary))")
            r.check("app log: nothing launches while the button is held", try r.none("launch", since: m2, for: 0.5))
            r.observe("button held")
            r.check("outside: the shelf stays open while the button is held", r.dry ? nil : r.shelfWindow(e) != nil, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
            let m3 = r.mark()
            try r.releaseMouse()
            let launch = try r.next("launch", since: m3)
            r.check("app log: launch Calculator on mouse-up", r.dry ? nil : launch?.app == calculator, launch?.summary ?? "no launch within 1.5 s; saw \(r.events(since: m3).map(\.summary))")
            let hide = try r.expectHide("launch", since: m3)
            r.check("app log: the launch goes out before the shelf closes", r.dry ? nil : (launch?.tNs ?? .max) <= (hide?.tNs ?? 0),
                    "launch at \(launch?.tNs ?? 0), hide at \(hide?.tNs ?? 0)")
            try r.expectFront(calculator, "Calculator comes to the front", timeout: 5)
            try pause(0.5)
            try r.clickTextEdit(avoiding: nil)
            try r.expectFront(textEdit, "TextEdit back in front, Calculator still running")
            let m4 = r.mark()
            try r.shortcut()
            let e2 = try r.expectShow("hotkey", since: m4)
            let m5 = r.mark()
            try r.clickShelfIcon(icon, e2)
            try r.expectHide("launch", since: m5)
            try r.expectFront(calculator, "the running Calculator comes to the front", timeout: 3)
            try pause(0.5)
            try r.clickTextEdit(avoiding: nil)
            try r.expectFront(textEdit, "TextEdit in front before the Dock click")
            let m6 = r.mark()
            _ = try r.clickDock()
            let e3 = try r.expectShow("dock", since: m6)
            try pause(0.3)
            let m7 = r.mark()
            try r.clickShelfIcon(icon, e3)
            try r.expectHide("launch", since: m7)
            try r.expectFront(calculator, "from a Dock-opened shelf, the running Calculator comes to the front", timeout: 3)
            try pause(1.0)
            r.expectFrontNow(calculator, "Calculator stays in front")
        }
    },
    Case("A10", "dock-click", "Closing a Dock-opened shelf hands focus back to the app in front before it, not Finder", env: Env(clickRevealsDesktop: false), blocked: { r in
        r.isStandIn ? "the stand-in logs no hand_back" : nil
    }) { r in
        for round in 1...3 {
            try r.click(try r.freeDesktopPoint(), on: .desktop)
            try r.expectFront(finder, "round \(round): Finder in front after a desktop click")
            try r.clickTextEdit(avoiding: nil)
            try r.expectFront(textEdit, "round \(round): TextEdit in front after a click in its window")
            let m = r.mark()
            _ = try r.clickDock()
            try r.expectShow("dock", since: m)
            try r.expectFront(r.s.bundleID, "round \(round): the Dock click makes Hotbar active")
            try pause(0.3)
            let m2 = r.mark()
            try r.esc()
            try r.expectHide("esc", since: m2)
            try expectHandBack(r, "round \(round), Esc", since: m2)
            let m3 = r.mark()
            _ = try r.clickDock()
            try r.expectShow("dock", since: m3)
            try pause(0.5)
            let m4 = r.mark()
            _ = try r.clickDock()
            try r.expectHide("outside_click", since: m4)
            let swallowed = try r.next("trigger", since: m4) { $0.reason == "swallowed" }
            r.check("app log: round \(round): the Dock's reopen is swallowed", swallowed != nil, swallowed?.summary ?? "no swallowed trigger; saw \(r.events(since: m4).map(\.summary))")
            try expectHandBack(r, "round \(round), Dock click", since: m4)
        }
    },
    warmUpCase,
    Case("B1", "dock-click", "Reopen swallow: a Dock click while open closes and stays closed") { r in
        let m = r.mark()
        try r.shortcut()
        try r.expectShow("hotkey", since: m)
        try pause(0.3)
        let m2 = r.mark()
        _ = try r.clickDock()
        try r.expectHide(nil, since: m2)
        r.check("stays closed: no show within 1 s", try r.none("show", since: m2, for: 1.0), r.events(since: m2).map(\.summary).joined(separator: " | "))
    },
    Case("B2", "dock-click", "No swallow after an outside click away from the Dock band", env: Env(autohide: false, clickRevealsDesktop: false)) { r in
        try noSwallowAfterDesktopClick(r)
    },
    Case("B3", "dock-click", "Magnified Dock icons stay under the shelf", env: Env(magnification: true)) { r in
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        try pause(0.3)
        var problems: [String] = []
        let n = 14
        for i in 0...n {
            let t = Double(i) / Double(n)
            let p = c.edge == .bottom
                ? CGPoint(x: c.list.minX + 20 + (c.list.width - 40) * t, y: c.point.y)
                : CGPoint(x: c.point.x, y: c.list.minY + 20 + (c.list.height - 40) * t)
            try r.input.move(to: p, duration: 0.06)
            try pause(0.08)
            guard !r.dry else { continue }
            guard let shelf = r.shelfWindow(e) else {
                problems.append("step \(i): shelf window missing")
                continue
            }
            let wins = World.windows()
            let shelfIndex = wins.firstIndex { $0.id == shelf.id } ?? Int.max
            for (i2, w) in wins.enumerated() where w.pid == World.dockPID && w.bounds.intersects(shelf.bounds) && i2 < shelfIndex {
                problems.append("step \(i): Dock window \(w.id) layer \(w.layer) above the shelf (layer \(shelf.layer))")
            }
        }
        r.check("outside: the shelf stays in front of every Dock window it overlaps through a sweep of the magnified Dock", problems.isEmpty,
                problems.isEmpty ? "\(n + 1) pointer positions, shelf frontmost each time" : problems.joined(separator: "; "))
        r.note("Window-server stacking, not pixels.")
        try r.close()
    },
    Case("B4", "dock-click", "Auto-hidden Dock: Dock click sits above it; after it hides the shortcut reuses that point", env: Env(autohide: true)) { r in
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        r.checkBesideDock(e, c)
        try r.close()
        try r.parkPointer()
        r.check("outside: the Dock hides again", r.dry ? nil : try waitUntil(4) { World.dock()?.revealed == false })
        let m2 = r.mark()
        try r.shortcut()
        let s = try r.expectShow("hotkey", since: m2)
        r.sameFrame("the shortcut reuses the last Dock-click point", e, s)
        try r.close()
    },
    sideDock("B5", .left),
    sideDock("B6", .right),
    dockBandPressCase,
    Case("C1", "reopen", "Finder: double-clicking the running app anchors like the shortcut") { r in
        let name = r.s.appURL.deletingPathExtension().lastPathComponent
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier else {
            throw DriveError.setup("Finder is not running")
        }
        let app = AXUIElementCreateApplication(finder)
        let before = Set((AX.get(app, kAXWindowsAttribute) as [AXUIElement]?)?.compactMap { AX.get($0, kAXTitleAttribute) as String? } ?? [])
        r.record("action", ["open": "-R \(r.s.app)"])
        var item: CGRect?
        var window: AXUIElement?
        if !r.dry {
            _ = shell("/usr/bin/open", ["-R", r.s.app])
            _ = try waitUntil(4) {
                window = AX.get(app, kAXFocusedWindowAttribute)
                let hit = window.flatMap { w in
                    AX.find(w, depth: 14) { el in
                        let label = (AX.get(el, kAXTitleAttribute) as String?) ?? (AX.get(el, kAXFilenameAttribute) as String?) ?? (AX.get(el, kAXValueAttribute) as String?) ?? ""
                        return (label == name || label == name + ".app") && AX.role(el) != "AXWindow"
                    }
                }
                item = hit.flatMap { AX.frame($0) }
                return item != nil
            }
        }
        defer {
            if let w = window, let title: String = AX.get(w, kAXTitleAttribute), !before.contains(title), let close: AXUIElement = AX.get(w, kAXCloseButtonAttribute) {
                AX.press(close)
            }
        }
        guard let frame = item ?? (r.dry ? .zero : nil) else { throw DriveError.setup("Finder revealed no item named \(name)") }
        let m = r.mark()
        try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .finder, count: 2)
        let e = try r.expectShow("reopen_other", since: m)
        try anchoredLikeShortcut(r, e, handBackTo: finderApp)
    },
    Case("C2", "reopen", "Spotlight reopen", blocked: { r in
        var why: [String] = []
        if !spotlightShortcutOn() { why.append("Spotlight's \u{2318}Space is off on this Mac (symbolic hotkey 64 disabled)") }
        if !indexed(r) { why.append("\(r.s.appURL.lastPathComponent) is not in the Spotlight index (mdfind -name finds nothing)") }
        return why.isEmpty ? "not automated yet" : why.joined(separator: " and ")
    }) { _ in },
    Case("C3", "reopen", "Apps (Launchpad) reopen", blocked: { r in
        indexed(r) ? "not automated yet" : "Apps lists apps from the Spotlight index and \(r.s.appURL.lastPathComponent) is not in it (mdfind -name finds nothing)"
    }) { _ in },
    Case("C4", "reopen", "open -a anchors like the shortcut") { r in
        try r.parkPointer()
        let m = r.mark()
        r.record("action", ["open": "-a \(r.s.app)"])
        if !r.dry { _ = shell("/usr/bin/open", ["-a", r.s.app]) }
        let e = try r.expectShow("reopen_other", since: m)
        try anchoredLikeShortcut(r, e, handBackTo: textEditApp)
    },
    Case("D1", "spaces", "Shortcut over a full-screen app: no Space switch, app keeps the menu bar", env: Env(fullScreen: true)) { r in
        let spaces = Spaces.current()
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        try noSpaceSwitch(r, since: m, spaces: spaces)
        r.expectFrontNow(textEdit, "full-screen TextEdit keeps the menu bar")
        try r.close()
    },
    Case("D2", "spaces", "Esc returns focus to the full-screen app", env: Env(fullScreen: true)) { r in
        try escReturnsFocus(r, open: { r, m in try r.shortcut(); try r.expectShow("hotkey", since: m) }, letters: "ghi")
    },
    Case("D3", "spaces", "Dock click in full screen opens in that Space", env: Env(fullScreen: true)) { r in
        let spaces = Spaces.current()
        let m = r.mark()
        _ = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        try noSpaceSwitch(r, since: m, spaces: spaces, wait: 0.8)
        try r.close()
    },
    Case("D4", "spaces", "Closing after a full-screen Dock click stays in that Space", env: Env(fullScreen: true)) { r in
        let spaces = Spaces.current()
        let m = r.mark()
        _ = try r.clickDock()
        try r.expectShow("dock", since: m)
        try pause(0.4)
        let m2 = r.mark()
        _ = try r.clickDock()
        try r.expectHide(nil, since: m2)
        try noSpaceSwitch(r, since: m, spaces: spaces, wait: 0.8)
        try r.expectFront(textEdit, "full-screen TextEdit in front")
    },
    Case("E1", "spaces", "Shortcut on another desktop: shelf appears there, no switch") { r in
        let sw = try r.switchDesktop()
        do {
            let spaces = Spaces.current()
            let m = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: m)
                try noSpaceSwitch(r, since: m, spaces: spaces)
            try escStaysOnDesktop(r, spaces: spaces)
        } catch {
            try? r.switchBack(sw)
            throw error
        }
        try r.switchBack(sw)
    },
    Case("E2", "spaces", "Dock click on another desktop: no jump back") { r in
        let sw = try r.switchDesktop()
        do {
            let spaces = Spaces.current()
            let m = r.mark()
            _ = try r.clickDock()
            let e = try r.expectShow("dock", since: m)
                try noSpaceSwitch(r, since: m, spaces: spaces, wait: 1.0)
            try escStaysOnDesktop(r, spaces: spaces)
        } catch {
            try? r.switchBack(sw)
            throw error
        }
        try r.switchBack(sw)
    },
    Case("F1", "stage-manager", "Stage Manager: the shortcut leaves the stage and focus alone", env: Env(stageManager: true)) { r in
        try r.requireStageManager()
        let spaces = Spaces.current()
        let bounds = r.textEditBounds()
        let m = r.mark()
        try r.shortcut()
        try r.expectShow("hotkey", since: m)
        try pause(0.6)
        r.expectFrontNow(textEdit, "the staged app keeps focus")
        r.check("outside: the stage doesn't change (TextEdit window frame unchanged)", r.textEditBounds() == bounds, "\(bounds.map(rect) ?? []) -> \(r.textEditBounds().map(rect) ?? [])")
        r.check("outside: no Space switch", Spaces.current() == spaces)
        try r.close()
    },
    Case("F2", "stage-manager", "Stage Manager: Dock click keeps the stage; closing hands focus back", env: Env(stageManager: true)) { r in
        try r.requireStageManager()
        let bounds = r.textEditBounds()
        let m = r.mark()
        _ = try r.clickDock()
        try r.expectShow("dock", since: m)
        try pause(0.6)
        r.check("outside: the current stage stays (TextEdit window frame unchanged)", r.textEditBounds() == bounds, "\(bounds.map(rect) ?? []) -> \(r.textEditBounds().map(rect) ?? [])")
        let m2 = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m2)
        try expectHandBack(r, "after Esc on the stage", since: m2)
    },
    Case("F3", "stage-manager", "Stage Manager: launch from the shelf", env: Env(stageManager: true), blocked: noCalculator) { r in
        try r.requireStageManager()
        try r.launching([calculator]) {
            let bounds = r.textEditBounds()
            let m = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: m)
            let m2 = r.mark()
            try r.clickShelfIcon(r.calculatorIndex ?? 0, e)
            try r.expectHide("launch", since: m2)
            try r.expectFront(calculator, "Calculator comes to the front", timeout: 5)
            try pause(1.0)
            let calc = NSRunningApplication.runningApplications(withBundleIdentifier: calculator).first?.processIdentifier ?? 0
            r.note("Stage Manager after the launch: TextEdit window \(bounds.map(rect) ?? []) -> \(r.textEditBounds().map(rect) ?? []), Calculator windows \(World.windows(pid: calc).filter { $0.layer == 0 }.map { rect($0.bounds) }).")
        }
    },
    Case("G1", "displays", "Shortcut with the pointer on the external opens there", blocked: needsTwoDisplays) { r in
        let ext = try r.external()
        try r.input.move(to: r.center(ext), duration: 0.3)
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        r.check("app log: shelf on the external display", e.map { $0.screen == ext.id }, "screen \(e?.screen ?? 0), external \(ext.id)")
        r.check("outside: shelf window inside the external's bounds", r.shelfWindow(e).map { ext.bounds.contains($0.bounds) })
        try r.close()
    },
    Case("G2", "displays", "Dock on the external: opens above the clicked icon there", blocked: needsTwoDisplays) { r in
        let ext = try r.external()
        try r.moveDock(to: ext)
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        r.check("app log: shelf on the external display", e.map { $0.screen == ext.id }, "screen \(e?.screen ?? 0), external \(ext.id)")
        r.checkBesideDock(e, c)
        try r.close()
        try r.restoreDockHost()
    },
    Case("G3", "displays", "Anchors per display", blocked: needsTwoDisplays) { r in
        let ext = try r.external()
        guard let builtin = r.builtin else { throw DriveError.setup("no built-in display") }
        try r.moveDock(to: ext)
        let m = r.mark()
        _ = try r.clickDock()
        let d = try r.expectShow("dock", since: m)
        try r.close()
        try r.input.move(to: r.center(ext), duration: 0.3)
        let m2 = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m2)
        r.sameFrame("the shortcut on the external reuses its Dock-click point", d, e)
        try r.close()
        try r.restoreDockHost()
        try r.input.move(to: r.center(builtin), duration: 0.3)
        let own = r.events(since: 0).last { $0.event == "show" && $0.trigger == "dock" && $0.screen == builtin.id }
        let m3 = r.mark()
        try r.shortcut()
        let b = try r.expectShow("hotkey", since: m3)
        r.check("app log: the shortcut on the built-in opens there", b.map { $0.screen == builtin.id })
        if let own {
            r.sameFrame("the built-in reuses its own Dock-click point", own, b)
        } else {
            r.check("the built-in uses its Dock midpoint", b.map { abs($0.cg.midX - builtin.bounds.midX) <= 2 }, "shelf midX \(b?.cg.midX ?? 0), display midX \(builtin.bounds.midX)")
        }
        try r.close()
    },
    Case("G4", "displays", "Full screen on one display, shortcut on the other: no Space switch", env: Env(fullScreen: true), blocked: needsTwoDisplays) { r in
        let ext = try r.external()
        try r.input.move(to: r.center(ext), duration: 0.3)
        let spaces = Spaces.current()
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        r.check("app log: shelf on the other display", e.map { $0.screen == ext.id })
        try noSpaceSwitch(r, since: m, spaces: spaces)
        try r.close()
    },
    Case("G5", "displays", "Display change while running", blocked: { _ in
        "needs a display unplugged or rearranged mid-run; unplugging is physical and rearranging changes a setting outside the run's snapshot"
    }) { _ in },
    Case("H1", "icons", "Resting on an icon shows its name after about half a second, then at once on the next icon", blocked: fewerThanTenIcons) { r in
        let page = r.page
        func name(_ i: Int) -> String { URL(fileURLWithPath: page[i].path).deletingPathExtension().lastPathComponent }
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        try r.hoverShelfHeader(e)
        try pause(0.8)
        let m2 = r.mark()
        let arrived = try r.hoverShelfIcon(8, e)
        let first = try r.next("label", since: m2, timeout: 1.5)
        let wait = ms(arrived, first?.tNs)
        r.check("app log: no name label in the first 300 ms", r.dry ? nil : (wait ?? .infinity) >= 300,
                "first label \(wait.map { String(format: "%.0f ms", $0) } ?? "never") after the move, by the log's own clock")
        r.check("app log: \(name(8))'s label after about 500 ms", r.dry ? nil : first?.app == page[8].bundleID && (300...1000).contains(wait ?? 0),
                "after \(wait.map { String(format: "%.0f ms", $0) } ?? "never"): \(first?.summary ?? "no label")")
        r.observe("name label")
        let m3 = r.mark()
        let moved = try r.hoverShelfIcon(9, e)
        let second = try r.next("label", since: m3, timeout: 1.0)
        let lag = ms(moved, second?.tNs)
        r.check("app log: \(name(9))'s label at once", r.dry ? nil : second?.app == page[9].bundleID && (lag ?? .infinity) < 250,
                "after \(lag.map { String(format: "%.0f ms", $0) } ?? "never"): \(second?.summary ?? "no label")")
        r.observe("next name label")
        let m4 = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m4)
    },
    Case("H2", "pages", "A trackpad swipe flips exactly one page; a short, sideways or end-of-strip swipe flips none", blocked: noPages) { r in
        let pages = r.pages
        try r.launching(pages.map { $0.items[0].bundleID }) {
            let m = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: m)
            pageShown(r, e, pages[0], "\u{2303}\u{2325}\u{2318}H")
            try pause(0.3)
            let pitch = Int32((e?.frame[3] ?? 488) - 56)
            let long = pitch * 3 / 2 / 24 + 1
            let up = pitch * 9 / 20 / 12 + 1
            try expectNoFlip(r, "a short slow swipe (12 steps of 3 pt, 60 ms apart)", since: swipe(r, e, -3, steps: 12, interval: 0.06))
            try expectNoFlip(r, "a swipe toward earlier pages on page 1", since: swipe(r, e, long))
            try expectNoFlip(r, "a mostly sideways swipe (12 steps of \(4 * up) pt across, \(up) pt up)", since: swipe(r, e, -up, dx: -4 * up, steps: 12))
            try expectFlip(r, to: pages[1], reason: "trackpad", since: swipe(r, e, -long))
            try expectCellZero(r, pages[1], e)
            try expectFlip(r, to: pages[2], reason: "trackpad", since: swipe(r, e, -long))
            try expectCellZero(r, pages[2], e)
            try expectNoFlip(r, "a swipe toward later pages on the last page", since: swipe(r, e, -long))
            try expectCellZero(r, pages[2], e)
            try expectFlip(r, to: pages[1], reason: "trackpad", since: swipe(r, e, long))
            try expectFlip(r, to: pages[0], reason: "trackpad", since: swipe(r, e, long))
            try expectCellZero(r, pages[0], e)
            let m2 = r.mark()
            try r.esc()
            try r.expectHide("esc", since: m2)
        }
    },
    Case("H3", "pages", "A wheel notch flips one page; notches past either end flip none", blocked: noPages) { r in
        let pages = r.pages
        try r.launching(pages.map { $0.items[0].bundleID }) {
            let m = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: m)
            pageShown(r, e, pages[0], "\u{2303}\u{2325}\u{2318}H")
            try pause(0.3)
            try expectFlip(r, to: pages[1], reason: "wheel", since: notch(r, e, -1))
            try expectCellZero(r, pages[1], e)
            try expectFlip(r, to: pages[2], reason: "wheel", since: notch(r, e, -1))
            try expectNoFlip(r, "two notches past the last page", since: notch(r, e, -2))
            try expectCellZero(r, pages[2], e)
            try expectFlip(r, to: pages[1], reason: "wheel", since: notch(r, e, 1))
            try expectFlip(r, to: pages[0], reason: "wheel", since: notch(r, e, 1))
            try expectNoFlip(r, "a notch before page 1", since: notch(r, e, 1))
            try expectCellZero(r, pages[0], e)
            let m2 = r.mark()
            try r.esc()
            try r.expectHide("esc", since: m2)
        }
    },
    Case("H4", "pages", "The dots mark the current page after a page shortcut and after a flip", blocked: { r in
        noPages(r) ?? (Shots.allowed ? nil : "screen capture is not granted to this process, and H4 reads the dots from pixels")
    }) { r in
        let pages = r.pages
        var e: StateEvent?
        for (i, page) in pages.enumerated() {
            if i > 0 {
                let m = r.mark()
                try r.pageShortcut(i)
                try r.expectHide("same_trigger", since: m)
            }
            let m = r.mark()
            try r.pageShortcut(i + 1)
            e = try r.expectShow("page_shortcut", since: m)
            pageShown(r, e, page, "\u{2325}\u{2318}\(i + 1)")
            try pause(0.5)
            checkDots(r, e, current: i, of: pages.count, label: "page-\(i + 1)")
        }
        try expectFlip(r, to: pages[pages.count - 2], reason: "wheel", since: notch(r, e, 1))
        checkDots(r, e, current: pages.count - 2, of: pages.count, label: "after-flip")
        let m2 = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m2)
    },
    Case("H5", "pages", "The title's menu lists the pages and jumps to one; Esc closes the menu, then the shelf", blocked: noPages) { r in
        let pages = r.pages
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        pageShown(r, e, pages[0], "\u{2303}\u{2325}\u{2318}H")
        try pause(0.3)
        try openPageMenu(r, e)
        let items = checkPageMenu(r, pages, current: 0)
        let target = pages[2]
        let m2 = r.mark()
        if let frame = items.first(where: { $0.title == target.title })?.frame {
            try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .pageMenu)
        } else if !r.dry {
            throw DriveError.setup("the page menu has no item \(target.title) with a frame to click; items \(items.map(\.title))")
        }
        try expectFlip(r, to: target, reason: "menu", since: m2)
        try expectMenuClosed(r, since: m2)
        try openPageMenu(r, e)
        _ = checkPageMenu(r, pages, current: 2)
        let m3 = r.mark()
        try r.escMenu()
        try expectMenuClosed(r, since: m3)
        r.check("app log: Esc closed only the menu", try r.none("hide", since: m3, for: 0.6), r.events(since: m3).map(\.summary).joined(separator: " | "))
        r.check("outside: the shelf is still on screen", r.dry ? nil : r.shelfWindow(e) != nil, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
        let m4 = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m4)
    },
    Case("H6", "pages", "Page shortcuts open on their page without taking focus, switch while open and close on their own page", blocked: noPages) { r in
        let pages = r.pages
        let before = r.text()
        let m = r.mark()
        try r.pageShortcut(2)
        let trigger = try r.next("trigger", since: m) { $0.trigger == "page_shortcut" }
        r.check("app log: trigger page_shortcut on \(pages[1].id)", r.dry ? nil : trigger?.page == pages[1].id, trigger?.summary ?? "no page_shortcut trigger; saw \(r.events(since: m).map(\.summary))")
        let e = try r.expectShow("page_shortcut", since: m)
        pageShown(r, e, pages[1], "\u{2325}\u{2318}2")
        try pause(0.4)
        r.expectFrontNow(textEdit, "TextEdit keeps the menu bar")
        r.check("app log: the app never became frontmost", try r.none("app_activated", since: m, for: 0) { $0.frontmost == r.s.bundleID })
        let m2 = r.mark()
        try r.pageShortcut(3)
        try expectFlip(r, to: pages[2], reason: "shortcut", since: m2)
        let m3 = r.mark()
        try r.pageShortcut(3)
        try r.expectHide("same_trigger", since: m3)
        try pause(0.3)
        try r.expectFront(textEdit, "TextEdit in front after the close")
        r.check("outside: keyboard focus in TextEdit", r.dry ? nil : World.focusedPID() == r.textPID, "\(World.focused())")
        try r.type("j")
        try pause(0.3)
        r.check("outside: a letter typed after the close lands in TextEdit", r.text() == before + "j", "text ends with \(String(r.text().suffix(12)).debugDescription)")
        let m4 = r.mark()
        try r.shortcut()
        let s = try r.expectShow("hotkey", since: m4)
        pageShown(r, s, pages[2], "\u{2303}\u{2325}\u{2318}H after a close on \(pages[2].title)")
        let m5 = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m5)
        let m6 = r.mark()
        try r.pageShortcut(1)
        let one = try r.expectShow("page_shortcut", since: m6)
        pageShown(r, one, pages[0], "\u{2325}\u{2318}1")
        try r.close()
    },
    Case("H7", "pages", "Shortcuts and close clear the selection. Page Down and Page Up carry it.", blocked: { r in
        noPages(r) ?? noCalculator(r) ?? (r.page.count < 6 ? "needs six apps on page 1" : nil)
    }) { r in
        guard let long = r.pages.first, let app = long.items.first(where: { $0.path == Fixture.calculator }) else {
            throw DriveError.setup("Calculator missing")
        }
        let short = Fixture.Page(id: "short", title: "Short", items: [app])
        let empty = Fixture.Page(id: "empty", title: "Empty", items: [])
        try r.restoringFixture {
            try r.relaunch("H7") { try Fixture.write([long, short, empty], to: $0, settings: [:]) }
            try r.launching([calculator]) {
                try checkPageFocus(r, long: long, short: short, empty: empty)
            }
        }
    },
    Case("J1", "filling", "An app dragged in from Finder, with a page shortcut pressed mid-drag, lands in the cell it's dropped on", blocked: { noFinderDrag($0) }) { r in
        let pages = Fixture.pages(), page = pages[1]
        try r.restoringFixture {
            try r.relaunch("J1") { try Fixture.write(pages, to: $0) }
            var copy = try r.copyApp(chess)
            defer { r.removeCopy(copy) }
            try r.showInFinder(&copy)
            let m = r.mark()
            try r.startFinderDrag(copy)
            try r.pageShortcut(2)
            guard let e = try r.expectShow("page_shortcut", since: m) else { return }
            pageShown(r, e, page, "\u{2325}\u{2318}2 mid-drag")
            let cell = r.shelfIconPoint(3, e)
            try r.require(.shelf, at: cell, "letting go")
            try r.input.drag(to: cell, duration: 0.15)
            try r.input.hold(0.4)
            let entered = try r.next("drag_entered", since: m)
            r.check("app log: drag_entered with Chess over \(page.title)", r.dry ? nil : entered.map { $0.app == chessID && $0.page == page.id },
                    entered?.summary ?? "no drag_entered; saw \(r.events(since: m).map(\.summary))")
            r.observe("Finder drag over \(page.title)'s cell 3")
            let m2 = r.mark()
            try r.input.mouseUp()
            let add = try r.next("add", since: m2)
            r.check("app log: add Chess from the copy to \(page.title)'s cell 3", r.dry ? nil : add.map { $0.app == chessID && $0.page == page.id && $0.index == 3 && $0.path == copy.app.path },
                    add?.summary ?? "no add within 1.5 s; saw \(r.events(since: m2).map(\.summary))")
            try expectEnded(r, "dropped", since: m2)
            let added = Fixture.App(bundleID: chessID, path: copy.app.path)
            try expectSaved(r, since: m2, edited(pages, page.id) { $0.insert(added, at: 3) }, "holds Chess at index 3 of \(page.title)")
            r.check("outside: the copied Chess.app is still in its folder", r.dry ? nil : FileManager.default.fileExists(atPath: copy.app.appending(path: "Contents/Info.plist").path), copy.app.path)
            r.check("outside: the shelf stays open after the drop", r.dry ? nil : r.shelfWindow(e) != nil && !r.events(since: m).contains { $0.event == "hide" },
                    "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
            r.observe("after the drop")
        }
    },
    Case("J2", "filling", "The same copy again is refused; a drop on a full page lands at the end of the next page with room", blocked: { noFinderDrag($0, full: true) }) { r in
        let fixture = Fixture.pages()
        try r.restoringFixture {
            var copy = try r.copyApp(chess)
            defer { r.removeCopy(copy) }
            let pages = edited(fixture, fixture[1].id) { $0.insert(Fixture.App(bundleID: chessID, path: copy.app.path), at: 3) }
            var written: Data?
            try r.relaunch("J2") {
                try Fixture.write(pages, to: $0)
                written = FileManager.default.contents(atPath: $0.path)
            }
            try r.showInFinder(&copy)
            guard try refusedFinderDrop(r, copy, 2, pages[1], "duplicate", file: written) else { return }
            try closeOn(r, 2)
            let full = pages[0], landing = pages[2]
            let m = r.mark()
            try r.startFinderDrag(copy)
            try r.pageShortcut(1)
            guard let e = try r.expectShow("page_shortcut", since: m) else { return }
            pageShown(r, e, full, "\u{2325}\u{2318}1 mid-drag")
            let m2 = try letGo(r, at: r.shelfIconPoint(5, e), on: .shelf, rest: 0.4)
            let add = try r.next("add", since: m2)
            r.check("app log: add Chess from the copy at the end of \(landing.title), past \(pages[1].title), which has it",
                    r.dry ? nil : add.map { $0.app == chessID && $0.page == landing.id && $0.index == landing.items.count && $0.path == copy.app.path },
                    add?.summary ?? "no add within 1.5 s; saw \(r.events(since: m).map(\.summary))")
            expectOverflowTurn(r, to: landing, since: m)
            try expectEnded(r, "dropped", since: m2)
            let added = Fixture.App(bundleID: chessID, path: copy.app.path)
            try expectSaved(r, since: m2, edited(pages, landing.id) { $0.append(added) }, "holds Chess at the end of \(landing.title)")
            r.observe("dropped on a full page")
        }
    },
    Case("J3", "filling", "Dragging an icon to another cell of its page moves it there and saves; nothing launches", blocked: { noFilling($0) }) { r in
        let pages = Fixture.pages(), page = pages[2], app = page.items[0]
        try r.restoringFixture {
            try r.relaunch("J3") { try Fixture.write(pages, to: $0) }
            guard let e = try openOn(r, 3, page) else { return }
            let m = r.mark()
            try pickUp(r, 0, of: page, e, since: m)
            let m2 = try letGo(r, at: r.shelfIconPoint(2, e), on: .shelf)
            try expectMove(r, app, to: page, from: page, index: 2, since: m2, edited(pages, page.id) {
                $0.remove(at: 0)
                $0.insert(app, at: 2)
            })
            r.check("app log: nothing launches", try r.none("launch", since: m, for: 0.4), r.events(since: m).filter { $0.event == "launch" }.map(\.summary).joined(separator: " | "))
            r.observe("after the reorder")
        }
    },
    Case("J4", "filling", "Holding a drag under the header or on a page dot turns the page; the icon drops there, and a full page passes it to the next page with room", blocked: { noFilling($0, full: true) }) { r in
        let pages = Fixture.pages(), app = pages[2].items[0]
        try r.restoringFixture {
            try r.relaunch("J4") { try Fixture.write(pages, to: $0) }
            guard let e = try openOn(r, 3, pages[2]) else { return }
            let n = pages.count, frame = e.cg
            let m = r.mark()
            try pickUp(r, 0, of: pages[2], e, since: m)
            try r.input.drag(to: Shelf.topBand(in: frame), duration: 0)
            guard try holdForTurn(r, to: pages[1], on: "the band under the header", since: m) else { return }
            var now = edited(edited(pages, pages[2].id) { $0.removeAll { $0 == app } }, pages[1].id) { $0.insert(app, at: 1) }
            try expectMove(r, app, to: pages[1], from: pages[2], index: 1, since: letGo(r, at: r.shelfIconPoint(1, e), on: .shelf, glide: 0), now)
            expectOneTurn(r, since: m)
            let second = now[1]
            let m2 = r.mark()
            try pickUp(r, 1, of: second, e, since: m2)
            try r.input.drag(to: Shelf.dot(2, current: 1, of: n, in: frame), duration: 0.1)
            guard try holdForTurn(r, to: pages[2], on: "\(pages[2].title)'s dot", since: m2) else { return }
            now = edited(edited(now, pages[1].id) { $0.removeAll { $0 == app } }, pages[2].id) { $0.insert(app, at: 2) }
            try expectMove(r, app, to: pages[2], from: second, index: 2, since: letGo(r, at: r.shelfIconPoint(2, e), on: .shelf), now)
            expectOneTurn(r, since: m2)
            let third = now[2], moved = third.items[0], landing = now[1]
            let m3 = r.mark()
            try pickUp(r, 0, of: third, e, since: m3)
            try r.input.drag(to: Shelf.dot(0, current: 2, of: n, in: frame), duration: 0.1)
            guard try holdForTurn(r, to: pages[0], on: "\(pages[0].title)'s dot", since: m3) else { return }
            let m4 = try letGo(r, at: r.shelfIconPoint(5, e), on: .shelf)
            now = edited(edited(now, third.id) { $0.removeAll { $0 == moved } }, landing.id) { $0.append(moved) }
            try expectMove(r, moved, to: landing, from: third, index: landing.items.count, since: m4, now)
            expectOverflowTurn(r, to: landing, since: m4)
            r.observe("dropped on a full page")
        }
    },
    Case("J5", "filling", "Dragging an icon off the shelf takes it off that page only; its app stays on disk and the shelf stays open", blocked: { noFilling($0) }) { r in
        let pages = Fixture.pages(), page = pages[2], app = page.items[0]
        try r.restoringFixture {
            try r.relaunch("J5") { try Fixture.write(pages, to: $0) }
            guard let e = try openOn(r, 3, page) else { return }
            let p = r.shelfIconPoint(0, e), frame = e.cg
            var spots = [CGPoint(x: frame.minX - 60, y: p.y), CGPoint(x: p.x, y: frame.maxY + 60)]
            if let te = r.textEditBounds()?.insetBy(dx: 30, dy: 40), !te.isNull {
                spots += [CGPoint(x: te.minX, y: te.midY), CGPoint(x: te.maxX, y: te.midY), CGPoint(x: te.midX, y: te.minY),
                          CGPoint(x: te.midX, y: te.maxY), CGPoint(x: te.minX, y: te.maxY), CGPoint(x: te.maxX, y: te.maxY)]
            }
            spots = spots.filter { !frame.insetBy(dx: -20, dy: -20).contains($0) }
            guard let out = spots.first(where: { World.display(containing: $0) != nil && r.allows(.textEdit, World.topWindow(at: $0)) }) ?? (r.dry ? spots[0] : nil) else {
                throw DriveError.setup("no point off the shelf lands on this run's TextEdit: \(spots.map { "\(point($0)) on \(World.topWindow(at: $0)?.owner ?? "no window")" })")
            }
            let text = r.text()
            let m = r.mark()
            try pickUp(r, 0, of: page, e, since: m)
            let m2 = try letGo(r, at: out, on: .textEdit)
            let removed = try r.next("remove", since: m2)
            r.check("app log: remove \(name(app)) from \(page.title)'s cell 0, reason drag_out",
                    r.dry ? nil : removed.map { $0.app == app.bundleID && $0.page == page.id && $0.index == 0 && $0.reason == "drag_out" },
                    removed?.summary ?? "no remove within 1.5 s; saw \(r.events(since: m2).map(\.summary))")
            try expectEnded(r, "removed", since: m2)
            try expectSaved(r, since: m2, edited(pages, page.id) { $0.remove(at: 0) }, "lacks \(name(app)) on \(page.title) and keeps the other pages")
            r.check("outside: \(name(app)) is still on disk", r.dry ? nil : FileManager.default.fileExists(atPath: app.path), app.path)
            r.check("outside: the shelf stays open", r.dry ? nil : r.shelfWindow(e) != nil && !r.events(since: m).contains { $0.event == "hide" },
                    "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
            r.note(r.text() == text ? "TextEdit's text is unchanged under the drop point." : "TextEdit's text changed under the drop point (\(text.count) to \(r.text().count) characters): TextEdit took something from the drag.")
            r.observe("after the drag out")
        }
    },
    Case("J6", "filling", "A missing app's tile opens a popover instead of launching: Use and Locate\u{2026} relink it, Remove takes it off", blocked: noMissingApps) { r in
        guard let use = calculatorCopies().first, let present = Fixture.app(notes) else { return }
        let page = Fixture.Page(id: "missing", title: "Missing", items: [Fixture.App(bundleID: calculator, path: movedCalculator), gone, goneToo, present])
        try r.launching([calculator, chessID]) {
            try r.restoringFixture {
                try r.relaunch("J6") { try Fixture.write([page], to: $0) }
                var missing: [StateEvent] = []
                _ = r.dry ? false : try waitUntil(3) {
                    missing = r.events(since: r.launchMark).filter { $0.event == "missing" }
                    return missing.count >= 3
                }
                let expected = [(page.items[0], 0, "use"), (gone, 1, "locate"), (goneToo, 2, "locate")]
                r.check("app log: missing at launch: Calculator (use), Gone and Gone Too (locate)",
                        r.dry ? nil : missing.count == 3 && expected.allSatisfy { app, index, reason in missing.contains { $0.app == app.bundleID && $0.page == page.id && $0.index == index && $0.reason == reason } },
                        missing.map(\.summary).joined(separator: " | "))
                let calculators = Set(NSRunningApplication.runningApplications(withBundleIdentifier: calculator).map(\.processIdentifier))
                let m = r.mark()
                try r.shortcut()
                guard let e = try r.expectShow("hotkey", since: m) else { return }
                pageShown(r, e, page, "\u{2303}\u{2325}\u{2318}H")
                try pause(0.3)
                let useTitle = "Use " + (use as NSString).abbreviatingWithTildeInPath
                let found = Fixture.App(bundleID: calculator, path: use)
                let m2 = r.mark()
                let calc = try openMissing(r, e, 0, page.items[0], "use", title: "Calculator moved", buttons: [useTitle, "Locate\u{2026}", "Remove"])
                guard try pressPopover(r, calc, useTitle) else { return }
                try expectRelink(r, found, "use", on: page, since: m2)
                var now = edited([page], page.id) { $0[0] = found }
                try expectSaved(r, since: m2, now, "points Calculator's tile at \(use)")
                r.check("app log: nothing launches", r.dry ? nil : !r.events(since: m2).contains { $0.event == "launch" },
                        r.events(since: m2).filter { $0.event == "launch" }.map(\.summary).joined(separator: " | "))
                r.check("outside: no Calculator process started", r.dry ? nil : Set(NSRunningApplication.runningApplications(withBundleIdentifier: calculator).map(\.processIdentifier)) == calculators,
                        "Calculator pids \(NSRunningApplication.runningApplications(withBundleIdentifier: calculator).map(\.processIdentifier)), \(calculators.sorted()) before")
                _ = try r.next("popover_closed", since: m2)
                let m3 = r.mark()
                let tooButtons = try openMissing(r, e, 2, goneToo, "locate", title: "Gone Too is missing", buttons: ["Locate\u{2026}", "Remove"])
                guard try pressPopover(r, tooButtons, "Remove") else { return }
                let removed = try r.next("remove", since: m3)
                r.check("app log: remove Gone Too from cell 2, reason remove", r.dry ? nil : removed.map { $0.app == goneToo.bundleID && $0.page == page.id && $0.index == 2 && $0.reason == "remove" },
                        removed?.summary ?? "no remove within 1.5 s; saw \(r.events(since: m3).map(\.summary))")
                now = edited(now, page.id) { $0.remove(at: 2) }
                try expectSaved(r, since: m3, now, "lacks Gone Too")
                _ = try r.next("popover_closed", since: m3)
                let m4 = r.mark()
                let goneButtons = try openMissing(r, e, 1, gone, "locate", title: "Gone is missing", buttons: ["Locate\u{2026}", "Remove"])
                guard try pressPopover(r, goneButtons, "Locate\u{2026}") else { return }
                let panel = r.dry ? nil : try waitUntil(3) { r.targetWindowTitles.contains("Locate Gone") && World.frontmost()?.pid == r.targetPID }
                r.check("outside: Hotbar comes to the front with the open panel \"Locate Gone\"", panel,
                        "frontmost \(World.frontmost()?.bundle ?? "?"), Hotbar's windows \(r.targetWindowTitles)")
                r.observe("open panel")
                try pause(0.4)
                try r.panelKey("cmd+shift+g")
                try pause(0.8)
                try r.type(chess)
                try pause(0.5)
                try r.panelKey("return")
                try pause(1.0)
                try r.panelKey("return")
                let located = Fixture.App(bundleID: chessID, path: chess)
                try expectRelink(r, located, "locate", on: page, since: m4, timeout: 3)
                try expectSaved(r, since: m4, edited(now, page.id) { $0[1] = located }, "points Gone's tile at Chess")
                r.observe("after Locate")
                try r.close()
            }
        }
    },
    Case("J7", "filling", "An unreadable library is set aside and its backup restored with a notice; a newer Hotbar's library opens read-only", blocked: { r in
        r.isStandIn ? "the stand-in has no library file" : backupApps.compactMap(Fixture.app).count < 3 ? "J7's backup page needs \(backupApps) on this Mac" : nil
    }) { r in
        let page = Fixture.Page(id: "backup", title: "Backup", items: backupApps.compactMap(Fixture.app)), app = page.items[0]
        let garbage = Data("hotbar-drive J7 {\u{1}\u{2} this is not a library".utf8)
        let usual = Shelf.height([page])
        try r.restoringFixture {
            let restored = try r.relaunch("J7-restored") {
                try garbage.write(to: $0)
                try Fixture.write([page], to: $0.deletingLastPathComponent().appending(path: "library.backup.json"))
            }
            let notice = try r.next("notice", since: r.launchMark, timeout: 3)
            r.check("app log: notice restored at launch", notice.map { $0.reason == "restored" }, notice?.summary ?? "no notice within 3 s; saw \(r.events(since: r.launchMark).map(\.summary))")
            let dir = restored.deletingLastPathComponent()
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
            let kept = names.filter { $0.wholeMatch(of: /library-unreadable-\d{8}-\d{6}(-\d+)?\.json/) != nil }
            r.check("outside: the unreadable file is kept as library-unreadable-<time>.json with its bytes",
                    r.dry ? nil : kept.count == 1 && FileManager.default.contents(atPath: dir.appending(path: kept[0]).path) == garbage, "folder holds \(names)")
            let m = r.mark()
            try r.shortcut()
            guard let e = try r.expectShow("hotkey", since: m) else { return }
            pageShown(r, e, page, "\u{2303}\u{2325}\u{2318}H")
            r.check("app log: the notice makes the shelf 56 pt taller (\(Int(usual + Shelf.strip)) pt)", r.dry ? nil : e.frame[3] == usual + Shelf.strip, "height \(Int(e.frame[3])), \(Int(usual)) without a notice")
            try pause(0.3)
            r.observe("notice restored")
            let close = r.dry ? nil : r.targetButton("Close", inside: e.cg)
            r.check("AX: the notice strip has a Close button", r.dry ? nil : close != nil, close.map { "at \(rect($0))" } ?? "no AXButton titled Close inside the shelf; Hotbar's windows \(r.targetWindowTitles)")
            guard let close else { return }
            let m2 = r.mark()
            try r.click(CGPoint(x: close.midX, y: close.midY), on: .shelf)
            let closed = try r.next("notice_closed", since: m2)
            r.check("app log: notice_closed", closed != nil, closed?.summary ?? "no notice_closed within 1.5 s; saw \(r.events(since: m2).map(\.summary))")
            let shrunk = try waitUntil(1) { World.windows(pid: r.targetPID).contains { abs($0.bounds.height - usual) <= 1 && abs($0.bounds.minX - e.cg.minX) <= 1 } }
            r.check("outside: the shelf shrinks back by 56 pt at once", shrunk, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
            try r.close()
            let m3 = r.mark()
            try r.shortcut()
            guard let e2 = try r.expectShow("hotkey", since: m3) else { return }
            r.check("app log: the next show is 56 pt shorter", e2.frame[3] == e.frame[3] - Shelf.strip, "height \(Int(e2.frame[3])) after \(Int(e.frame[3]))")
            try pause(0.3)
            let m4 = r.mark()
            try pickUp(r, 0, of: page, e2, since: m4)
            try expectMove(r, app, to: page, from: page, index: 2, since: letGo(r, at: r.shelfIconPoint(2, e2), on: .shelf), edited([page], page.id) {
                $0.remove(at: 0)
                $0.insert(app, at: 2)
            })
            try r.close()
            var written: Data?
            try r.relaunch("J7-newer") {
                try Fixture.write([page], to: $0, schema: 99)
                written = FileManager.default.contents(atPath: $0.path)
            }
            let readOnly = try r.next("notice", since: r.launchMark, timeout: 3)
            r.check("app log: notice read_only at launch", readOnly.map { $0.reason == "read_only" }, readOnly?.summary ?? "no notice within 3 s; saw \(r.events(since: r.launchMark).map(\.summary))")
            let m5 = r.mark()
            try r.shortcut()
            guard let e3 = try r.expectShow("hotkey", since: m5) else { return }
            pageShown(r, e3, page, "\u{2303}\u{2325}\u{2318}H")
            try pause(0.3)
            r.observe("notice read-only")
            let m6 = r.mark()
            try pickUp(r, 0, of: page, e3, since: m6)
            try expectRefused(r, "read_only", over: page, cell: 2, e3, app: app.bundleID, since: m6)
            let m7 = r.mark()
            try r.input.mouseUp()
            try expectEnded(r, "refused", since: m7)
            r.check("app log: nothing moves or saves", try r.none("saved", since: m6, for: 0.6).map { $0 && !r.events(since: m6).contains { $0.event == "move" } },
                    r.events(since: m6).filter { $0.event == "move" || $0.event == "saved" }.map(\.summary).joined(separator: " | "))
            r.check("outside: library.json keeps its bytes", r.dry ? nil : r.libraryBytes == written, "\(r.libraryBytes?.count ?? 0) bytes, \(written?.count ?? 0) written")
            try r.close()
        }
    },
]

let cases = checklistCases + pictureCases + dockIconCases + m5Cases + pageListCases + addingCases + trayCases + onboardingCases + captureCases + localizationCases
