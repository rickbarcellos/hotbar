import AppKit

// MARK: Adding apps with the shelf open (1.0.3)

private let textEditID = "com.apple.TextEdit"
private let calculatorID = "com.apple.calculator"
private let chessPath = "/System/Applications/Chess.app"
private let stickiesPath = "/System/Applications/Stickies.app"

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private func lacksApps(_ r: Run) -> String? {
    if r.isStandIn { return "the stand-in has no drag and drop and no adding state" }
    return [chessPath, stickiesPath, Fixture.calculator].first { Fixture.app($0) == nil }.map { "\($0) is missing on this Mac" }
}

/// Copies of Chess and Stickies in one Finder window above where the shelf opens, with TextEdit moved beside it for the
/// case. Overlapping it, a click brings TextEdit over the icons, and a press near its edge drags TextEdit's window.
private func withTwoCopies(_ r: Run, _ body: (_ chess: FinderCopy, _ stickies: FinderCopy) throws -> Void) throws {
    var chess = try r.copyApp(chessPath)
    defer { r.removeCopy(chess) }
    let second = chess.dir.appending(path: "Stickies.app")
    if !r.dry {
        let cp = shell("/bin/cp", ["-R", stickiesPath, second.path])
        guard cp.status == 0 else { throw DriveError.setup("cp -R \(stickiesPath) \(second.path) failed: \(cp.out)") }
    }
    try r.showInFinder(&chess)
    let stickies = FinderCopy(dir: chess.dir, app: second, window: chess.window)
    guard !r.dry else { return try body(chess, stickies) }
    guard let text = World.mainWindow(pid: r.textPID), let before = AX.frame(text), let finder = chess.window.flatMap(AX.frame) else {
        throw DriveError.setup("TextEdit or Finder has no window frame")
    }
    let main = CGDisplayBounds(CGMainDisplayID())
    place(text, CGRect(x: finder.maxX + 16, y: finder.minY, width: min(before.width, main.maxX - finder.maxX - 32), height: before.height))
    defer { place(text, before) }
    try pause(0.3)
    let beside = AX.frame(text) ?? before
    r.record("textedit-window", ["frame": rect(beside)])
    guard !beside.intersects(finder) else { throw DriveError.setup("TextEdit at \(rect(beside)) overlaps Finder's window at \(rect(finder))") }
    try body(chess, stickies)
}

private func place(_ window: AXUIElement, _ frame: CGRect) {
    var origin = frame.origin, size = frame.size
    AX.set(window, kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
    AX.set(window, kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
    AX.set(window, kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
}

/// Empty space right of both icons in the copies' Finder window, where letting go of one of them moves only its icon.
private func finderSpace() -> CGPoint {
    let main = CGDisplayBounds(CGMainDisplayID())
    return CGPoint(x: main.minX + 450, y: main.minY + 140)
}

private func open(_ r: Run, page n: Int? = nil) throws -> StateEvent? {
    let m = r.mark()
    if let n { try r.pageShortcut(n) } else { try r.shortcut() }
    let e = try r.expectShow(n == nil ? "hotkey" : "page_shortcut", since: m)
    try pause(0.3)
    return e
}

private func expectAdding(_ r: Run, _ event: String, _ reason: String, since m: Int) throws {
    let e = try r.next(event, since: m)
    r.check("app log: \(event), reason \(reason)", r.dry ? nil : e?.reason == reason, e?.summary ?? "no \(event) within 1.5 s; \(saw(r, m))")
}

private func expectOpen(_ r: Run, _ e: StateEvent?, _ what: String, since m: Int, for seconds: Double = 0.6) throws {
    r.check("app log: \(what) leaves the shelf open", try r.none("hide", since: m, for: seconds), saw(r, m))
    r.check("outside: after \(what) the shelf is on screen at its frame", r.dry ? nil : r.shelfWindow(e) != nil,
            "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
}

/// Drags the copy from Finder onto a cell and lets go: it lands there and the shelf stays.
private func dropIn(_ r: Run, _ copy: FinderCopy, cell: Int, lands index: Int, on page: String, _ e: StateEvent?) throws {
    guard let e else { return }
    let m = r.mark()
    try r.startFinderDrag(copy)
    let p = r.shelfIconPoint(cell, e)
    try r.require(.shelf, at: p, "letting go")
    try r.input.drag(to: p, duration: 0.15)
    try r.input.hold(0.4)
    try r.input.mouseUp()
    let add = try r.next("add", since: m)
    let name = copy.app.lastPathComponent
    r.check("app log: add \(name) to \(page) at \(index)", r.dry ? nil : add.map { $0.page == page && $0.index == index && $0.path == copy.app.path },
            add?.summary ?? "no add within 1.5 s; \(saw(r, m))")
    let saved = try r.next("saved", since: m)
    r.check("outside: the library file holds \(name) at \(index)", r.dry ? nil : saved != nil && r.pages.first { $0.id == page }?.items[safe: index]?.path == copy.app.path,
            "\(r.pages.map { "\($0.id): \($0.items.count) apps" })")
    try expectOpen(r, e, "dropping \(name)", since: m, for: 0.4)
}

private func pressHeader(_ r: Run, _ label: String, _ e: StateEvent?) throws {
    let shelf = r.dry ? nil : r.shelfAX(e)
    try r.click(shelf?.control(label, roles: [kAXButtonRole]), "the shelf's \(label) button", in: shelf, on: .shelf)
}

private let dragsStay = Case("N4", "closes-on", "Click away: a drag never closes the shelf, two apps go in one after another, Done ends adding, and then a click closes it as the button comes up", blocked: lacksApps) { r in
    let pages = Fixture.pages(), second = pages[1]
    try r.restoringFixture {
        try r.relaunch("N4") { try Fixture.write(pages, to: $0) }
        try withTwoCopies(r) { chess, stickies in
            try r.clickTextEdit(avoiding: nil)
            let e = try open(r, page: 2)
            let m = r.mark()
            try r.startFinderDrag(chess)
            try expectOpen(r, e, "a Finder press that became a drag", since: m, for: 0.3)
            try r.require(.finder, at: finderSpace(), "letting go")
            try r.input.drag(to: finderSpace(), duration: 0.15)
            try r.input.hold(0.2)
            try r.input.mouseUp()
            try expectOpen(r, e, "a drag let go back in Finder", since: m)
            r.check("app log: a drag that never landed starts no adding", r.dry ? nil : !r.events(since: m).contains { $0.event == "adding_started" }, saw(r, m))

            let m2 = r.mark()
            try dropIn(r, chess, cell: 3, lands: 3, on: second.id, e)
            try expectAdding(r, "adding_started", "drop", since: m2)
            r.observe("adding after a drop")
            let m3 = r.mark()
            try r.clickTextEdit(avoiding: e?.cg)
            try expectOpen(r, e, "a click in TextEdit while adding", since: m3)
            try r.expectFront(textEditID, "the click gives TextEdit the menu bar")
            try dropIn(r, stickies, cell: 4, lands: 4, on: second.id, e)

            let m4 = r.mark()
            try pressHeader(r, "Done", e)
            try expectAdding(r, "adding_ended", "done", since: m4)
            try expectOpen(r, e, "Done", since: m4, for: 0.4)

            guard let box = r.textEditBounds(), let shelf = e?.cg ?? (r.dry ? .zero : nil) else { throw DriveError.setup("TextEdit has no window on screen") }
            let candidates = [CGPoint(x: box.minX + 140, y: box.minY + 140), CGPoint(x: box.maxX - 140, y: box.minY + 140), CGPoint(x: box.midX, y: box.midY)]
            guard let p = candidates.first(where: { r.dry || (!shelf.insetBy(dx: -12, dy: -12).contains($0) && World.topWindow(at: $0)?.pid == r.textPID) }) else {
                throw DriveError.setup("no free TextEdit point to hold the button on")
            }
            let m5 = r.mark()
            try r.require(.textEdit, at: p, "a press")
            try r.input.move(to: p)
            try r.input.mouseDown(at: p)
            try expectOpen(r, e, "a press that's still held", since: m5, for: 0.3)
            try r.input.mouseUp()
            try r.expectHide("outside_click", since: m5)
            r.expectFrontNow(textEditID, "TextEdit has the click")
        }
    }
}

private let emptyPage = Case("N5", "closes-on", "An empty page starts adding by itself and floats through other windows; opening an app ends it, and so does turning away before an app lands", blocked: lacksApps) { r in
    guard let calculator = Fixture.app(Fixture.calculator) else { return }
    let pages = [Fixture.Page(id: "empty", title: "Empty", items: []), Fixture.Page(id: "tools", title: "Tools", items: [calculator]),
                 Fixture.Page(id: "blank", title: "Blank", items: [])]
    try r.restoringFixture {
        try r.relaunch("N5") { try Fixture.write(pages, to: $0) }
        try withTwoCopies(r) { chess, _ in
            try r.clickTextEdit(avoiding: nil)
            let m = r.mark()
            let e = try open(r)
            try expectAdding(r, "adding_started", "empty_page", since: m)
            let shelf = r.dry ? nil : r.shelfAX(e)
            r.check("AX: Stays open, Done and Settings, with no Search or Filter", r.dry ? nil : shelf.map { s in ["Stays open", "Done", "Settings"].allSatisfy(s.has) && !["Search", "Filter"].contains(where: s.has) },
                    shelf?.texts.joined(separator: " | ") ?? "no shelf in the AX tree")
            let floating = Int(CGWindowLevelForKey(.floatingWindow))
            r.check("outside: the shelf floats (window layer \(floating))", r.dry ? nil : r.shelfWindow(e)?.layer == floating, "layer \(r.shelfWindow(e)?.layer ?? -1)")
            r.observe("empty page")
            let m2 = r.mark()
            try r.clickTextEdit(avoiding: e?.cg)
            try expectOpen(r, e, "a click in TextEdit", since: m2)
            try dropIn(r, chess, cell: 0, lands: 0, on: "empty", e)
            let m3 = r.mark()
            try r.pageShortcut(2)
            let turned = try r.next("page", since: m3)
            r.check("app log: \u{2325}\u{2318}2 turns to Tools", r.dry ? nil : turned?.page == "tools", turned?.summary ?? saw(r, m3))
            r.check("app log: once an app landed, turning the page keeps adding", try r.none("adding_ended", since: m3, for: 0.3), saw(r, m3))
            try r.launching([calculatorID]) {
                let m4 = r.mark()
                try r.clickShelfIcon(0, e)
                try expectAdding(r, "adding_ended", "launch", since: m4)
                try r.expectHide("launch", since: m4)
                try r.expectFront(calculatorID, "Calculator comes to the front", timeout: 5)
            }
            try pause(0.5)
            try r.clickTextEdit(avoiding: nil)
            let m5 = r.mark()
            let e2 = try open(r, page: 3)
            try expectAdding(r, "adding_started", "empty_page", since: m5)
            let m6 = r.mark()
            try r.pageShortcut(2)
            try expectAdding(r, "adding_ended", "page", since: m6)
            let m7 = r.mark()
            try r.clickTextEdit(avoiding: e2?.cg)
            try r.expectHide("outside_click", since: m7)
        }
    }
}

private let pointerAdding = Case("N6", "closes-on", "Pointer leaves: + keeps the shelf open with the pointer away, Done gives the setting back, and a drag that crossed the shelf holds it until the button comes up", blocked: lacksApps) { r in
    let away = CGPoint(x: 200, y: 60)
    try r.restoringFixture {
        try r.relaunch("N6") { try Fixture.write(Fixture.pages(), to: $0, settings: ["stayOpen": "whilePointerInside", "pinned": false]) }
        try withTwoCopies(r) { chess, _ in
            try r.clickTextEdit(avoiding: nil)
            let e = try open(r, page: 2)
            let m = r.mark()
            try pressHeader(r, "Add apps", e)
            try expectAdding(r, "adding_started", "plus", since: m)
            r.observe("adding from the header")
            let m2 = r.mark()
            try r.input.move(to: away)
            try expectOpen(r, e, "the pointer leaving while adding", since: m2)
            try r.clickTextEdit(avoiding: e?.cg)
            try expectOpen(r, e, "a click in TextEdit while adding", since: m2)
            let m3 = r.mark()
            try pressHeader(r, "Done", e)
            try expectAdding(r, "adding_ended", "done", since: m3)
            try expectOpen(r, e, "Done with the pointer on the shelf", since: m3, for: 0.3)
            try r.input.move(to: away)
            try r.expectHide("pointer_left", since: m3)

            let e2 = try open(r, page: 2)
            guard let e2 else { return }
            let m4 = r.mark()
            try r.startFinderDrag(chess)
            try r.input.drag(to: r.shelfIconPoint(3, e2), duration: 0.15)
            let entered = try r.next("drag_entered", since: m4)
            r.check("app log: the drag reached the shelf", entered != nil, entered?.summary ?? saw(r, m4))
            try r.require(.finder, at: finderSpace(), "letting go")
            try r.input.drag(to: finderSpace(), duration: 0.15)
            try r.input.hold(0.4)
            try expectOpen(r, e2, "a drag that left the shelf with the button down", since: m4, for: 0)
            try r.input.mouseUp()
            try r.expectHide("pointer_left", since: m4)
        }
    }
}

private let settingsWhileAdding = Case("N7", "closes-on", "Settings stays beside Done while adding and opens from there; back on the shelf, an empty page is adding again and a page with apps isn't", blocked: { $0.isStandIn ? "the stand-in has no adding state" : nil }) { r in
    guard let calculator = Fixture.app(Fixture.calculator) else { return }
    let pages = [Fixture.Page(id: "empty", title: "Empty", items: []), Fixture.Page(id: "tools", title: "Tools", items: [calculator])]
    @MainActor func gear(_ e: StateEvent?) -> CGRect? { r.dry ? nil : r.shelfAX(e)?.control("Settings", roles: [kAXButtonRole])?.frame }
    @MainActor func visitSettings(_ e: StateEvent?) throws {
        let m = r.mark()
        let w = try openSettingsFromGear(r, e)
        try expectAdding(r, "adding_ended", "close", since: m)
        try closeSettings(r, w)
        try r.clickTextEdit(avoiding: nil)
    }
    try r.restoringFixture {
        try r.relaunch("N7") { try Fixture.write(pages, to: $0) }
        try r.clickTextEdit(avoiding: nil)
        var e = try open(r)
        let beside = gear(e), done = r.dry ? nil : r.shelfAX(e)?.control("Done", roles: [kAXButtonRole])?.frame
        r.check("AX: Settings sits just right of Done", r.dry ? nil : beside.flatMap { b in done.map { (4...12).contains(b.minX - $0.maxX) } } ?? false,
                "Done \(done.map(rect) ?? []), Settings \(beside.map(rect) ?? [])")
        r.observe("settings beside done")
        try visitSettings(e)

        var m = r.mark()
        e = try open(r)
        try expectAdding(r, "adding_started", "empty_page", since: m)
        try pressHeader(r, "Done", e)
        try expectAdding(r, "adding_ended", "done", since: m)
        r.check("AX: Settings doesn't move when adding ends", r.dry ? nil : beside != nil && gear(e) == beside, "Settings \(gear(e).map(rect) ?? [])")
        try r.pageShortcut(2)
        m = r.mark()
        try pressHeader(r, "Add apps", e)
        try expectAdding(r, "adding_started", "plus", since: m)
        try visitSettings(e)

        m = r.mark()
        e = try open(r)
        r.check("app log: the page with apps opens without adding", r.dry ? nil : e?.page == "tools" && !r.events(since: m).contains { $0.event == "adding_started" }, saw(r, m))
        r.observe("back on a page with apps")
        try r.clickTextEdit(avoiding: e?.cg)
        try r.expectHide("outside_click", since: m)
    }
}

private let dockToAnotherApp = Case("A12", "dock-click", "A Dock-opened shelf closes on a click on another app's Dock icon, and that app keeps the focus", blocked: lacksApps) { r in
    let calculator = URL(fileURLWithPath: Fixture.calculator)
    try r.launching([calculatorID]) {
        if !r.dry { _ = shell("/usr/bin/open", ["-a", calculator.path]) }
        try r.expectFront(calculatorID, "Calculator is running and in front", timeout: 5)
        for round in 1...3 {
            try r.clickTextEdit(avoiding: nil)
            try r.expectFront(textEditID, "round \(round): TextEdit in front")
            let m = r.mark()
            _ = try r.clickDock()
            try r.expectShow("dock", since: m)
            try r.expectFront(r.s.bundleID, "round \(round): the Dock click makes Hotbar active")
            try pause(0.3)
            let m2 = r.mark()
            _ = try DockDriver.click(calculator, input: r.input)
            try r.expectHide("outside_click", since: m2)
            try r.expectFront(calculatorID, "round \(round): Calculator comes to the front")
            try pause(0.8)
            r.expectFrontNow(calculatorID, "round \(round): Calculator stays in front")
        }
    }
}

private let menuBarClick = Case("A13", "outside-click", "A click on another app's menu bar closes the shelf and leaves the menu open", blocked: { $0.isStandIn ? "the stand-in closes as the button goes down" : nil }) { r in
    _ = try open(r)
    let m = r.mark()
    let file = r.dry ? nil : r.menuBarItem("File", pid: r.textPID)
    guard let frame = file?.frame ?? (r.dry ? .zero : nil) else { throw DriveError.setup("TextEdit's menu bar has no File item") }
    try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .textEditMenuBar)
    try r.expectHide("outside_click", since: m)
    r.expectFrontNow(textEditID, "TextEdit keeps the menu bar")
    try pause(0.3)
    let menus = World.windows(pid: r.textPID).filter { $0.layer == Int(CGWindowLevelForKey(.popUpMenuWindow)) }
    r.check("outside: the File menu stays open", r.dry ? nil : !menus.isEmpty, "TextEdit's windows \(World.windows(pid: r.textPID).map(\.json))")
    r.observe("File menu")
    try r.input.press("esc")
    try pause(0.3)
}

let addingCases: [Case] = [dragsStay, emptyPage, pointerAdding, settingsWhileAdding, dockToAnotherApp, menuBarClick]

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
