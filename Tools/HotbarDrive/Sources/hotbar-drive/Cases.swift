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

private func noSpaceSwitch(_ r: Run, since m: Int, spaces: [String: Int], wait: Double = 0.6) throws {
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
    try r.close()
    try pause(0.6)
    let back = r.events(since: m).last { $0.event == "hand_back" }
    r.check("app log: Hotbar steps aside instead of activating an app with no window here", back.map { $0.reason == "hide" } ?? true,
            back?.summary ?? "no hand_back: Hotbar wasn't active")
    r.check("outside: Esc leaves the Spaces as they were", Spaces.current() == spaces,
            "before \(spaces) after \(Spaces.current()), frontmost \(World.frontmost()?.bundle ?? "?")")
}

/// C cases: a non-Dock reopen anchors like the shortcut (same frame) and never at the pointer.
private func anchoredLikeShortcut(_ r: Run, _ e: StateEvent?) throws {
    let pointer = Input.pointer()
    r.check("not anchored at the pointer", e.map { abs($0.cg.midX - pointer.x) > 4 }, "shelf midX \(e?.cg.midX ?? 0), pointer x \(pointer.x)")
    try r.close()
    let m = r.mark()
    try r.shortcut()
    let s = try r.expectShow("hotkey", since: m)
    r.sameFrame("anchored like the shortcut: same frame as a shortcut open at the same pointer", e, s)
    try r.close()
}

/// A10 and F2: after a close of a shelf Hotbar was active for, Hotbar names TextEdit as the app it hands focus back to,
/// TextEdit takes the menu bar and keyboard focus, and Finder never comes forward.
private func expectHandBack(_ r: Run, _ when: String, since m: Int) throws {
    let back = try r.next("hand_back", since: m)
    r.check("app log: \(when): hand_back to TextEdit", back.map { $0.app == textEdit }, back?.summary ?? "no hand_back within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    try r.expectFront(textEdit, "\(when): TextEdit in front")
    r.check("outside: \(when): keyboard focus in TextEdit", r.dry ? nil : World.focusedPID() == r.textPID, "\(World.focused())")
    r.check("app log: \(when): Finder never comes forward", try r.none("app_activated", since: m, for: 0.6) { $0.frontmost == finder },
            r.events(since: m).filter { $0.event == "app_activated" }.map(\.summary).joined(separator: " | "))
}

private let finder = "com.apple.finder"

private func noPages(_ r: Run) -> String? {
    if r.isStandIn { return "the stand-in has one page" }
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

/// Holds cell 0 down, drags off the shelf and lets go: the press names the page that takes clicks, and nothing launches.
private func expectCellZero(_ r: Run, _ page: Fixture.Page, _ e: StateEvent?) throws {
    let app = page.items[0]
    let m = r.mark()
    try r.pressAndDragOff(0, e)
    let press = try r.next("press", since: m)
    r.check("app log: a press on cell 0 hits \(page.title)'s \(name(app))", r.dry ? nil : press?.app == app.bundleID,
            press?.summary ?? "no press within 1.5 s; saw \(r.events(since: m).map(\.summary))")
    let quiet = try r.none("launch", since: m, for: 0.4)
    r.check("app log: letting go off the shelf launches nothing and keeps it open", quiet.map { $0 && !r.events(since: m).contains { $0.event == "hide" } },
            r.events(since: m).filter { $0.event == "launch" || $0.event == "hide" }.map(\.summary).joined(separator: " | "))
}

/// Opens the page menu with a click on the title and checks it from both sides.
private func openPageMenu(_ r: Run, _ e: StateEvent?) throws {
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

private func checkPageMenu(_ r: Run, _ pages: [Fixture.Page], current: Int) -> [PageMenuItem] {
    let items = r.dry ? [] : r.pageMenuItems()
    r.check("AX: the menu lists the pages in order", items.map(\.title) == pages.map(\.title), "\(items.map(\.title))")
    r.check("AX: \u{2713} on \(pages[current].title) only", items.count == pages.count && items.indices.allSatisfy { (items[$0].mark == "\u{2713}") == ($0 == current) },
            items.map { "\($0.title): \($0.mark.debugDescription)" }.joined(separator: ", "))
    r.check("AX: key equivalents \u{2325}\u{2318}1 to \u{2325}\u{2318}\(pages.count)", items.count == pages.count && items.indices.allSatisfy { items[$0].key == "\($0 + 1)" && items[$0].modifiers == 2 },
            items.map { "\($0.title): \($0.key.debugDescription) modifiers \($0.modifiers)" }.joined(separator: ", "))
    return items
}

private func expectMenuClosed(_ r: Run, since m: Int) throws {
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

let cases: [Case] = [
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
        r.note("Window-server stacking, not pixels: screen capture is not permitted on this Mac.")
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
        try anchoredLikeShortcut(r, e)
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
        try anchoredLikeShortcut(r, e)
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
        let arrived = nowNs()
        try r.hoverShelfIcon(8, e)
        r.check("app log: no name label in the first 300 ms", try r.none("label", since: m2, for: 0.3))
        let first = try r.next("label", since: m2, timeout: 1.5)
        let wait = ms(arrived, first?.tNs)
        r.check("app log: \(name(8))'s label after about 500 ms", r.dry ? nil : first?.app == page[8].bundleID && (300...1000).contains(wait ?? 0),
                "after \(wait.map { String(format: "%.0f ms", $0) } ?? "never"): \(first?.summary ?? "no label")")
        r.observe("name label")
        let m3 = r.mark()
        let moved = nowNs()
        try r.hoverShelfIcon(9, e)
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
]
