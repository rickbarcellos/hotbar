import AppKit

struct DockClick {
    let point: CGPoint
    let list: CGRect
    let edge: DockEdge
    let host: Display?
}

/// Finds the app's Dock item in the Dock's AX tree, reveals an auto-hidden Dock by pushing the pointer
/// against its edge, follows the icon while magnification moves it, and clicks it with real mouse events.
enum DockDriver {
    static func click(_ app: URL, input: Input) throws -> DockClick {
        let c = try target(app, input: input)
        try input.click(at: c.point, glide: false)
        return c
    }

    /// Everything before the click: the pointer ends on the item, which is revealed, settled and uncovered.
    static func target(_ app: URL, input: Input) throws -> DockClick {
        guard var item = World.dockItem(app), var dock = World.dock() else { throw DriveError.setup("no Dock item for \(app.path)") }
        if !dock.revealed {
            guard let host = dock.host else { throw DriveError.setup("can't tell which display hosts the Dock (list at \(rect(dock.list)))") }
            let b = host.bounds
            let edgePoint: CGPoint = switch dock.edge {
            case .bottom: CGPoint(x: min(max(item.frame.midX, b.minX + 2), b.maxX - 2), y: b.maxY - 1)
            case .left: CGPoint(x: b.minX, y: min(max(item.frame.midY, b.minY + 2), b.maxY - 2))
            case .right: CGPoint(x: b.maxX - 1, y: min(max(item.frame.midY, b.minY + 2), b.maxY - 2))
            }
            input.trace("reveal-dock", ["edge": dock.edge.rawValue, "at": point(edgePoint)])
            try input.move(to: edgePoint)
            try input.push(dx: dock.edge == .left ? -4 : dock.edge == .right ? 4 : 0, dy: dock.edge == .bottom ? 4 : 0)
            if !input.dryRun {
                guard try waitUntil(3, { World.dock()?.revealed == true }) else { throw DriveError.setup("the Dock did not reveal") }
                try pause(0.25)
                item = World.dockItem(app) ?? item
            }
        }
        var p = CGPoint(x: item.frame.midX, y: item.frame.midY)
        for _ in 0..<6 {
            try input.move(to: p, duration: 0.08)
            try pause(0.12)
            guard let now = World.dockItem(app) else { break }
            let c = CGPoint(x: now.frame.midX, y: now.frame.midY)
            if hypot(c.x - p.x, c.y - p.y) < 3 { break }
            p = c
        }
        dock = World.dock() ?? dock
        if !input.dryRun {
            var top = World.topWindow(at: p)
            func clear() -> Bool { top == nil || top!.layer < 20 || top!.pid == World.dockPID }
            if !clear() {
                input.trace("dock-item-covered", ["by": top!.json])
                _ = try waitUntil(2.5) {
                    top = World.topWindow(at: p)
                    return clear()
                }
            }
            guard dock.revealed, dock.list.contains(p), clear() else {
                throw DriveError.refused("the Dock click at \(point(p)) is outside the revealed Dock (\(rect(dock.list))) or under \(top.map { "\($0.owner) at \(rect($0.bounds)) layer \($0.layer)" } ?? "nothing")")
            }
        }
        return DockClick(point: p, list: dock.list, edge: dock.edge, host: dock.host)
    }
}

struct Check {
    let name: String
    let ok: Bool?
    let detail: String
}

/// The environment a case needs. The runner converges to it before the case; nil keeps the snapshot value.
struct Env {
    var fullScreen = false
    var stageManager: Bool?
    var autohide: Bool?
    var orientation: DockEdge?
    var magnification: Bool?
    var clickRevealsDesktop: Bool?
}

/// Where a press may land. window is Hotbar's Settings or Feedback window, menu any menu Hotbar shows (the filter menu,
/// a menu-bar menu), menuBar an item of Hotbar's menu bar while Hotbar is the menu-bar app, textEditMenuBar the same for
/// this run's TextEdit, and dockBand bare desktop or the Dock's own background beside its icons (B7).
enum ClickTarget: String { case textEdit, shelf, pageMenu, desktop, finder, popover, window, menu, menuBar, textEditMenuBar, dockBand, standIn }

/// One item of the page menu, read from the app's AX tree.
struct PageMenuItem {
    let title: String
    let mark: String
    let key: String
    let modifiers: Int
    let frame: CGRect?
    var enabled = true
}

/// HotbarCore's ShelfLayout and PageDots in CG points from the shelf's top edge: 96 pt cells from 32 pt in and 73 pt
/// below the top, a 56 pt header, and the 56 pt notice strip above the header while one shows.
enum Shelf {
    static let width = 640.0
    static let strip = 56.0

    /// The centre of cell index.
    static func cell(_ index: Int, in frame: CGRect, strip: Double = 0) -> CGPoint {
        CGPoint(x: frame.minX + 32 + Double(index % 6) * 96 + 48, y: frame.minY + strip + 73 + Double(index / 6) * 96 + 48)
    }

    /// The shelf's height with no notice: rows for the fullest page, one to four.
    static func height(_ pages: [Fixture.Page]) -> Double {
        73 + Double(min(max(1, ((pages.map(\.items.count).max() ?? 0) + 5) / 6), 4)) * 96 + 31
    }

    /// A point in the band under the header (56 to 80 pt below the top) where a held drag turns to the previous page.
    static func topBand(in frame: CGRect, strip: Double = 0) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.minY + strip + 66)
    }

    /// The centre of page dot i while page current of n shows: the column 24 pt in from the right edge and centred on
    /// the grid, the current dot 20 pt tall and the others 6 pt, 6 pt apart.
    static func dot(_ i: Int, current: Int, of n: Int, in frame: CGRect, strip: Double = 0) -> CGPoint {
        let rows = ((frame.height - strip - 104) / 96).rounded()
        var top = frame.minY + strip + 73 + rows * 48 - Double(20 + 12 * (n - 1)) / 2
        for j in 0..<i { top += (j == current ? 20 : 6) + 6 }
        return CGPoint(x: frame.maxX - 24, y: top + (i == current ? 10 : 3))
    }
}

/// A fresh folder in hotbar-drive's cache holding a copy of one app, and the Finder window that shows it.
struct FinderCopy {
    let dir: URL
    let app: URL
    var window: AXUIElement?
}

/// One run's driver: posts input through Input, reads the app's state log, observes from outside, records checks.
final class Run {
    private(set) var s: Session
    let dry: Bool
    let log: StateLog
    private(set) var input: Input!
    private let steps: FileHandle?
    var caseID = "-"
    var screenshots = false
    private var shotIndex = 0
    var checks: [Check] = []
    var notes: [String] = []
    var env = Env()
    let te = "com.apple.TextEdit"
    /// The state-log line count when the target last launched. Page and notice state start over there.
    private(set) var launchMark = 0
    /// The process a case drags files to and from.
    var standIn: Int32 = 0

    init(session: Session, dryRun: Bool) {
        s = session
        dry = dryRun
        log = StateLog(path: session.stateLog)
        let path = URL(fileURLWithPath: session.out).appending(path: "steps.jsonl").path
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        steps = FileHandle(forWritingAtPath: path)
        steps?.seekToEndOfFile()
        input = Input(dryRun: dryRun) { [unowned self] kind, fields in self.record(kind, fields) }
    }

    var textPID: Int32 { s.pid("textedit") }
    var targetPID: Int32 { s.pid("target") }

    func record(_ kind: String, _ fields: [String: Any]) {
        var f = fields
        f["t_ns"] = nowNs()
        f["case"] = caseID
        f["kind"] = kind
        steps?.write(Data((json(f) + "\n").utf8))
    }

    func check(_ name: String, _ ok: Bool?, _ detail: String = "") {
        let c = Check(name: name, ok: dry ? nil : (ok ?? false), detail: dry ? "planned" : detail)
        checks.append(c)
        record("check", ["name": name, "ok": c.ok ?? NSNull(), "detail": c.detail])
    }

    func note(_ text: String) {
        notes.append(text)
        record("note", ["text": text])
    }

    @discardableResult
    func observe(_ label: String) -> [String: Any] {
        if screenshots, !dry {
            shotIndex += 1
            let name = "\(caseID)_\(String(format: "%03d", shotIndex))_\(label.replacingOccurrences(of: " ", with: "-"))"
            let files = Shots.take(URL(fileURLWithPath: s.out).appending(path: "screens/\(name)"), wait: false)
            if !files.isEmpty { record("screenshot", ["label": label, "files": files]) }
        }
        let front = World.frontmost()
        let o: [String: Any] = [
            "label": label,
            "frontmost": front.map { ["pid": $0.pid, "bundle": $0.bundle] as [String: Any] } ?? NSNull(),
            "focused": World.focused(),
            "target_windows": World.windows(pid: targetPID).map(\.json),
            "spaces": Spaces.current(),
            "pointer": point(Input.pointer()),
            "dock": World.dock()?.json ?? NSNull(),
        ]
        record("observe", o)
        return o
    }

    /// Films a window for some seconds while the case goes on, with screenshots on.
    func film(_ label: String, _ w: HotbarWindow?, seconds: Int) throws {
        guard screenshots, let w else { return }
        let file = URL(fileURLWithPath: s.out).appending(path: "screens/\(caseID)_\(label).mov")
        guard Shots.film(w.frame.insetBy(dx: -40, dy: -40), seconds: seconds, to: file) else { return note("no film: screen capture is not granted") }
        record("film", ["label": label, "file": file.path, "seconds": seconds])
        try pause(1)
    }

    // MARK: App-side evidence

    func mark() -> Int { log.events().count }
    var last: StateEvent? { log.events().last }
    func events(since m: Int) -> [StateEvent] { Array(log.events().dropFirst(m)) }

    func next(_ event: String, since m: Int, timeout: Double = 1.5, _ match: (StateEvent) -> Bool = { _ in true }) throws -> StateEvent? {
        guard !dry else { return nil }
        var hit: StateEvent?
        _ = try waitUntil(timeout) {
            hit = events(since: m).first { $0.event == event && match($0) }
            return hit != nil
        }
        return hit
    }

    /// True when no matching event arrived since m, after waiting seconds.
    func none(_ event: String, since m: Int, for seconds: Double, _ match: (StateEvent) -> Bool = { _ in true }) throws -> Bool? {
        guard !dry else { return nil }
        try pause(seconds)
        return !events(since: m).contains { $0.event == event && match($0) }
    }

    /// The latest logged state since m with the shelf open: what the checklist's readout shows, independent of
    /// whether the app logs show before or after makeKey.
    func openState(since m: Int) -> StateEvent? { dry ? nil : events(since: m).last { $0.panelVisible } }

    func shelfWindow(_ e: StateEvent?) -> Win? {
        guard let want = e?.cg else { return nil }
        return World.windows(pid: targetPID).first {
            abs($0.bounds.minX - want.minX) <= 1 && abs($0.bounds.minY - want.minY) <= 1
                && abs($0.bounds.width - want.width) <= 1 && abs($0.bounds.height - want.height) <= 1
        }
    }

    @discardableResult
    func expectShow(_ trigger: String, since m: Int) throws -> StateEvent? {
        let e = try next("show", since: m) { $0.trigger == trigger }
        check("app log: show, trigger \(trigger)", e != nil, e?.summary ?? "no show(\(trigger)) within 1.5 s; saw \(events(since: m).map(\.summary))")
        try pause(0.05)
        let w = shelfWindow(e)
        check("outside: shelf window on screen at the logged frame", w != nil,
              w.map { "window \($0.id) layer \($0.layer) at \(rect($0.bounds))" } ?? "target windows on screen: \(World.windows(pid: targetPID).map { rect($0.bounds) })")
        observe("after show")
        return e
    }

    /// The hide line, and the shelf's window gone from the screen 0.1 s later. within allows longer, for a close whose
    /// run-loop turn goes on to build a window: the window server sees the order-out only once that turn ends.
    @discardableResult
    func expectHide(_ reason: String?, since m: Int, within: Double = 0.1) throws -> StateEvent? {
        let e = try next("hide", since: m) { reason == nil || $0.reason == reason }
        check("app log: hide\(reason.map { ", reason \($0)" } ?? "")", e != nil, e?.summary ?? "no matching hide within 1.5 s; saw \(events(since: m).map(\.summary))")
        let start = Date()
        try pause(0.1)
        var gone = e != nil && shelfWindow(e) == nil
        if e != nil, !gone, within > 0.1 { gone = try waitUntil(within - 0.1) { shelfWindow(e) == nil } }
        let waited = within > 0.1 && gone ? ", gone \(Int(Date().timeIntervalSince(start) * 1000)) ms after the hide line was read" : ""
        check("outside: shelf window gone", gone, "target windows on screen: \(World.windows(pid: targetPID).map { rect($0.bounds) })\(waited)")
        return e
    }

    /// The menu-bar app right now, for "keeps focus" claims.
    func expectFrontNow(_ bundle: String, _ label: String) {
        let f = World.frontmost()
        check("outside: \(label)", f?.bundle == bundle, "frontmost \(f?.bundle ?? "?") pid \(f?.pid ?? 0)")
    }

    /// Waits for a focus hand-off to land.
    func expectFront(_ bundle: String, _ label: String, timeout: Double = 2) throws {
        var f: (pid: Int32, bundle: String)?
        let ok = dry ? nil : try waitUntil(timeout) {
            f = World.frontmost()
            return f?.bundle == bundle
        }
        check("outside: \(label)", ok, "frontmost \(f?.bundle ?? "?") pid \(f?.pid ?? 0)")
    }

    func checkBesideDock(_ e: StateEvent?, _ c: DockClick) {
        guard let e else {
            check("shelf opens beside the clicked Dock icon", nil, "no show event")
            return
        }
        let f = e.cg
        let b = c.host?.bounds ?? .infinite
        let clampedX = f.minX <= b.minX + 9 || f.maxX >= b.maxX - 9
        let clampedY = f.minY <= b.minY + 31 || f.maxY >= b.maxY - 9
        switch c.edge {
        case .bottom:
            check("shelf centred on the clicked icon", clampedX || abs(f.midX - c.point.x) <= 2, "shelf midX \(f.midX), click x \(c.point.x), clamped \(clampedX)")
            check("shelf sits above the Dock", f.maxY <= c.list.minY + 2, "shelf bottom \(f.maxY), Dock top \(c.list.minY)")
        case .left:
            check("shelf centred on the click height", clampedY || abs(f.midY - c.point.y) <= 2, "shelf midY \(f.midY), click y \(c.point.y), clamped \(clampedY)")
            check("shelf sits right of the Dock", f.minX >= c.list.maxX - 2, "shelf left \(f.minX), Dock right \(c.list.maxX)")
        case .right:
            check("shelf centred on the click height", clampedY || abs(f.midY - c.point.y) <= 2, "shelf midY \(f.midY), click y \(c.point.y), clamped \(clampedY)")
            check("shelf sits left of the Dock", f.maxX <= c.list.minX + 2, "shelf right \(f.maxX), Dock left \(c.list.minX)")
        }
    }

    func sameFrame(_ name: String, _ a: StateEvent?, _ b: StateEvent?) {
        check(name, a.flatMap { a in b.map { a.frame == $0.frame } }, "\(a?.frame.map { Int($0) } ?? []) vs \(b?.frame.map { Int($0) } ?? [])")
    }

    // MARK: Actions (each guarded so input only reaches the shelf, this run's TextEdit, the Dock or bare desktop)

    func shortcut() throws { try input.press("ctrl+opt+cmd+h") }

    /// The default shortcut of page n, counted from 1: ⌥⌘n.
    func pageShortcut(_ n: Int) throws { try input.press("opt+cmd+\(n)") }

    func esc() throws {
        guard dry || (last?.panelVisible == true && last?.panelKey == true) else {
            throw DriveError.refused("Esc only goes to a visible, key shelf (last state: \(last?.summary ?? "none"))")
        }
        try input.press("esc")
    }

    /// Teardown: closes the shelf with Esc if it is open and key, one Esc per layer (a popover, a search, a filter)
    /// until it hides. Not a check.
    func close() throws {
        guard !dry else { return }
        for _ in 0..<4 {
            guard let l = last, l.panelVisible, l.panelKey else { break }
            try input.press("esc")
            if try waitUntil(0.8, { last?.panelVisible == false }) { break }
        }
        try pause(0.4)
    }

    /// Esc while the page menu is open. It goes only to Hotbar's menu window.
    func escMenu() throws {
        guard dry || pageMenuWindow() != nil else {
            throw DriveError.refused("Esc for the page menu needs Hotbar's menu on screen (target windows \(World.windows(pid: targetPID).map { rect($0.bounds) }))")
        }
        try input.press("esc")
    }

    func type(_ text: String) throws {
        if !dry {
            let shelfKey = last.map { $0.panelVisible && $0.panelKey } ?? false
            let ours = World.frontmost()?.pid == textPID && World.focusedPID() == textPID
            guard shelfKey || ours || panelFocused else {
                throw DriveError.refused("typing only goes to the shelf, this run's TextEdit or Hotbar's open panel; frontmost is \(World.frontmost()?.bundle ?? "?")")
            }
        }
        try input.type(text)
    }

    /// Hotbar's own windows (the open panel, Settings, Feedback) take keys while Hotbar is the menu-bar app and keyboard
    /// focus is in it.
    private var panelFocused: Bool { World.frontmost()?.pid == targetPID && World.focusedPID() == targetPID }

    /// A key press for Hotbar while it has the keyboard: the open panel's \u{2318}\u{21E7}G and Return, \u{2318}, for its
    /// menu, a combination for the shortcut recorder. Refused otherwise.
    func panelKey(_ combo: String) throws {
        guard dry || panelFocused else {
            throw DriveError.refused("\(combo) only goes to Hotbar while it has the keyboard; frontmost is \(World.frontmost()?.bundle ?? "?"), focus \(World.focused())")
        }
        try input.press(combo)
    }

    /// A key press for the open, key shelf (\u{2318}F, Return, a digit), refused otherwise.
    func shelfKey(_ combo: String) throws {
        guard dry || (last?.panelVisible == true && last?.panelKey == true) else {
            throw DriveError.refused("\(combo) only goes to a visible, key shelf (last state: \(last?.summary ?? "none"))")
        }
        try input.press(combo)
    }

    /// Holds a key down on the open, key shelf (a digit), refused otherwise. releaseKey lets go.
    func holdKey(_ key: String) throws {
        guard dry || (last?.panelVisible == true && last?.panelKey == true) else {
            throw DriveError.refused("\(key) only goes to a visible, key shelf (last state: \(last?.summary ?? "none"))")
        }
        try input.keyDown(key)
    }

    func releaseKey() throws { try input.keyUp() }

    func click(_ p: CGPoint, on target: ClickTarget, count: Int = 1) throws {
        try require(target, at: p, "a click")
        try input.click(at: p, count: count)
    }

    /// The click rule for any press or release at p: the window on top there must be the target's.
    func require(_ target: ClickTarget, at p: CGPoint, _ what: String) throws {
        guard !dry else { return }
        if target == .menuBar || target == .textEditMenuBar {
            let el = AX.element(at: p), pid = target == .menuBar ? targetPID : textPID
            guard World.frontmost()?.pid == pid, let el, AX.pid(el) == pid, AX.role(el) == kAXMenuBarItemRole else {
                throw DriveError.refused("\(what) at \(point(p)) would not land on \(target.rawValue) (frontmost \(World.frontmost()?.bundle ?? "?"), element \(el.map { "\(AX.role($0)) of pid \(AX.pid($0))" } ?? "none"))")
            }
            return
        }
        if target != .dockBand, let dock = World.dock(), dock.revealed, dock.list.contains(p) {
            throw DriveError.refused("\(what) at \(point(p)) would land on the Dock, which sits above every window, not \(target.rawValue)")
        }
        let w = World.topWindow(at: p)
        guard allows(target, w) else {
            throw DriveError.refused("\(what) at \(point(p)) would land on \(w?.owner ?? "the desktop") (layer \(w?.layer ?? 0)), not \(target.rawValue)")
        }
    }

    /// Whether a press or release on window w reaches target. The popover is any window of the target but the shelf.
    func allows(_ target: ClickTarget, _ w: Win?) -> Bool {
        switch target {
        case .textEdit: w?.pid == textPID
        case .shelf: w?.pid == targetPID
        case .pageMenu: w.map(isPageMenu) ?? false
        case .desktop: w == nil
        case .finder: w?.owner == "Finder"
        case .popover: w?.pid == targetPID && w?.id != shelfWindow(openState(since: launchMark))?.id
        case .window: w.map { $0.pid == targetPID && $0.layer == 0 && $0.id != shelfWindow(openState(since: launchMark))?.id } ?? false
        case .menu: w.map(isPageMenu) ?? false
        case .menuBar, .textEditMenuBar: false
        case .dockBand: w == nil || w?.pid == World.dockPID
        case .standIn: w?.pid == standIn
        }
    }

    func clickDock() throws -> DockClick {
        let c = try DockDriver.click(s.appURL, input: input)
        record("dock-click", ["at": point(c.point), "dock_list": rect(c.list), "edge": c.edge.rawValue, "host": c.host.map { Int($0.id) } ?? NSNull()])
        return c
    }

    /// The Dock item, revealed and settled under the pointer, for a click that must follow another one at once.
    func dockTarget() throws -> DockClick { try DockDriver.target(s.appURL, input: input) }

    /// Clicks a target from dockTarget, which already checked that the Dock is on top there: one pointer move and the click.
    func clickDock(at c: DockClick) throws {
        try input.move(to: c.point, duration: 0)
        try input.click(at: c.point, glide: false)
        record("dock-click", ["at": point(c.point), "dock_list": rect(c.list), "edge": c.edge.rawValue])
    }

    func textEditBounds() -> CGRect? { World.windows(pid: textPID).first { $0.layer == 0 }?.bounds }

    func clickTextEdit(avoiding shelf: CGRect?) throws {
        guard let w = textEditBounds() else { throw DriveError.setup("TextEdit has no window on screen") }
        let preferred = [CGPoint(x: w.minX + 140, y: w.minY + 140), CGPoint(x: w.maxX - 140, y: w.minY + 140), CGPoint(x: w.midX, y: w.midY)]
        let text = stride(from: w.minY + 100, through: w.maxY - 30, by: 20).flatMap { y in
            stride(from: w.minX + 30, through: w.maxX - 30, by: 20).map { CGPoint(x: $0, y: y) }
        }
        let free = (preferred + text).filter { c in shelf.map { !$0.insetBy(dx: -12, dy: -12).contains(c) } ?? true }
        guard let p = free.first(where: { World.topWindow(at: $0)?.pid == textPID }) ?? free.first else {
            throw DriveError.setup("the shelf covers every TextEdit click point")
        }
        try click(p, on: .textEdit)
    }

    /// A point on bare desktop: no window over it, away from the Dock band and the menu bar.
    func freeDesktopPoint() throws -> CGPoint {
        let ds = World.displays()
        let wins = World.windows().filter { $0.alpha > 0.01 && !World.isOverlay($0, ds) }
        let dockList = World.dock()?.list
        for d in ds.sorted(by: { a, _ in a.id == CGMainDisplayID() }) {
            for y in stride(from: d.bounds.minY + 80, to: d.bounds.maxY - 160, by: 40) {
                for x in stride(from: d.bounds.minX + 40, to: d.bounds.maxX - 40, by: 40) {
                    let p = CGPoint(x: x, y: y)
                    if wins.contains(where: { $0.bounds.contains(p) }) { continue }
                    if let dl = dockList, dl.insetBy(dx: -30, dy: -120).contains(p) { continue }
                    return p
                }
            }
        }
        throw DriveError.setup("no bare desktop point on any display: every point is under a window")
    }

    var isStandIn: Bool { s.bundleID == "app.hotbar.spike.s2" }

    /// The pages in the library file the app runs with: the fixture launch wrote, or a filling case's own after a relaunch.
    var pages: [Fixture.Page] { Fixture.read(s.libraryURL) }

    var libraryBytes: Data? { FileManager.default.contents(atPath: s.libraryURL.path) }

    /// 56 pt while the notice strip shows: a notice line since the target launched and no notice_closed after it.
    var noticeStrip: Double {
        guard !dry else { return 0 }
        let since = events(since: launchMark)
        guard let n = since.lastIndex(where: { $0.event == "notice" }) else { return 0 }
        return since[n...].contains { $0.event == "notice_closed" } ? 0 : Shelf.strip
    }

    /// Page 1's apps, where every case before the Pages feature runs.
    var page: [Fixture.App] { pages.first?.items ?? [] }

    /// Calculator's cell: the stand-in's fixed grid puts it after Safari; the real app's fixture puts it in the second row.
    var calculatorIndex: Int? {
        if isStandIn { return FileManager.default.fileExists(atPath: "/Applications/Safari.app") ? 1 : 0 }
        return page.firstIndex { $0.path == Fixture.calculator }
    }

    /// The centre of an icon's cell in CG points, from the logged Cocoa frame. The stand-in's 6 × 4 grid of 96 pt cells
    /// starts at (24, 52) from the shelf's bottom-left corner. The real app's (HotbarCore's ShelfLayout) starts 32 pt in
    /// from the left and 73 pt below the top, under the title, so it holds whatever rows the page needs. A notice strip
    /// puts it 56 pt lower.
    func shelfIconPoint(_ index: Int, _ e: StateEvent) -> CGPoint {
        guard isStandIn else { return Shelf.cell(index, in: e.cg, strip: noticeStrip) }
        let row = Double(index / 6), column = Double(index % 6)
        return CGPoint(x: e.frame[0] + 24 + column * 96 + 48, y: CGDisplayBounds(CGMainDisplayID()).height - (e.frame[1] + 52 + (3 - row) * 96 + 48))
    }

    func clickShelfIcon(_ index: Int, _ e: StateEvent?) throws {
        guard let p = try shelfIcon(index, e, "click") else { return }
        try click(p, on: .shelf)
    }

    /// Glides onto the icon and holds the button down there; releaseMouse lets go.
    func pressShelfIcon(_ index: Int, _ e: StateEvent?) throws {
        guard let p = try shelfIcon(index, e, "press") else { return }
        try requireShelf(at: p)
        try input.move(to: p)
        try input.mouseDown(at: p)
    }

    func releaseMouse() throws { try input.mouseUp() }

    /// Puts the pointer on the icon in one move, so it crosses no other icon on the way.
    /// Returns when the move was posted, on the state log's clock, so label timing is measured from the arrival itself.
    @discardableResult
    func hoverShelfIcon(_ index: Int, _ e: StateEvent?) throws -> UInt64 {
        guard let p = try shelfIcon(index, e, "hover") else { return nowNs() }
        try requireShelf(at: p)
        let posted = nowNs()
        try input.move(to: p, duration: 0)
        return posted
    }

    /// A point in the shelf, x from its left edge and down from its top, in CG points.
    func shelfPoint(_ e: StateEvent, x: Double, down: Double) -> CGPoint {
        CGPoint(x: e.frame[0] + x, y: CGDisplayBounds(CGMainDisplayID()).height - (e.frame[1] + e.frame[3] - down))
    }

    /// Holds the button down on an icon, drags it to the title bar (28 pt below the top, mid-width) and lets go inside the
    /// shelf, so the press is logged and the drag ends with nothing moved or launched. Letting go off the shelf would
    /// take the app off the page.
    func pressAndDragToTitle(_ index: Int, _ e: StateEvent?) throws {
        guard let e else { return try pressShelfIcon(index, nil) }
        let title = shelfPoint(e, x: e.frame[2] / 2, down: noticeStrip + 28)
        try requireShelf(at: title)
        try pressShelfIcon(index, e)
        try input.drag(to: title)
        try input.mouseUp()
    }

    /// A trackpad swipe over the middle of the grid: `steps` changed events of (dx, dy) points. Negative dy goes to later pages.
    func swipe(_ e: StateEvent?, dy: Int32, dx: Int32 = 0, steps: Int, interval: Double = 0.016) throws {
        try pointAtGrid(e)
        try input.swipe(dy: dy, dx: dx, steps: steps, interval: interval)
    }

    /// Mouse-wheel notches over the middle of the grid, 0.3 s apart. Negative notches go to later pages.
    func wheel(_ e: StateEvent?, _ notches: Int) throws {
        try pointAtGrid(e)
        try input.wheel(notches, interval: 0.3)
    }

    /// Puts the pointer on the middle of the grid and refuses unless the shelf's window is the one under it, so scroll
    /// events reach only the shelf.
    private func pointAtGrid(_ e: StateEvent?) throws {
        guard let e else {
            if dry { record("would-point-at-grid", [:]); return }
            throw DriveError.setup("no shelf frame to find the grid in")
        }
        let p = shelfPoint(e, x: e.frame[2] / 2, down: (e.frame[3] + 73 - 31) / 2)
        if Input.pointer() != p { try input.move(to: p, duration: 0) }
        guard !dry else { return }
        let shelf = shelfWindow(openState(since: launchMark)), top = World.topWindow(at: p)
        guard let shelf, top?.id == shelf.id else {
            throw DriveError.refused("scroll events go only to the shelf; at \(point(p)) the top window is \(top.map { "\($0.owner) layer \($0.layer)" } ?? "none")\(shelf == nil ? " and no shelf window is on screen" : "")")
        }
    }

    /// Hotbar's page menu: a window of the target at menu level or above that is neither the shelf nor a 1 pt anchor.
    func isPageMenu(_ w: Win) -> Bool {
        w.pid == targetPID && w.layer >= Int(CGWindowLevelForKey(.mainMenuWindow)) && w.bounds.width > 20 && w.bounds.height > 20
            && w.id != shelfWindow(openState(since: launchMark))?.id
    }

    func pageMenuWindow() -> Win? { World.windows(pid: targetPID).first(where: isPageMenu) }

    /// The open page menu's items in menu order, from the app's AX tree outside its menu bar.
    func pageMenuItems() -> [PageMenuItem] {
        let roots = AX.children(AXUIElementCreateApplication(targetPID)).filter { AX.role($0) != kAXMenuBarRole }
        guard let menu = roots.lazy.compactMap({ AX.find($0, depth: 3) { AX.role($0) == kAXMenuRole } }).first else { return [] }
        return AX.children(menu).filter { AX.role($0) == kAXMenuItemRole }.map { item in
            PageMenuItem(title: AX.get(item, kAXTitleAttribute) ?? "", mark: AX.get(item, kAXMenuItemMarkCharAttribute) ?? "",
                         key: AX.get(item, kAXMenuItemCmdCharAttribute) ?? "",
                         modifiers: (AX.get(item, kAXMenuItemCmdModifiersAttribute) as NSNumber?)?.intValue ?? -1, frame: AX.frame(item),
                         enabled: (AX.get(item, kAXEnabledAttribute) as Bool?) ?? true)
        }
    }

    /// Puts the pointer on the shelf's title bar: inside the panel, outside the grid, so no name label is pending.
    func hoverShelfHeader(_ e: StateEvent?) throws {
        guard let e else {
            if dry { record("would-hover-shelf-header", [:]); return }
            throw DriveError.setup("no shelf frame to find the header in")
        }
        let p = CGPoint(x: e.frame[0] + e.frame[2] / 2, y: CGDisplayBounds(CGMainDisplayID()).height - (e.frame[1] + e.frame[3] - 28 - noticeStrip))
        try requireShelf(at: p)
        try input.move(to: p, duration: 0)
    }

    private func shelfIcon(_ index: Int, _ e: StateEvent?, _ action: String) throws -> CGPoint? {
        guard let e else {
            if dry { record("would-\(action)-shelf-icon", ["index": index]); return nil }
            throw DriveError.setup("no shelf frame to find icon \(index) in")
        }
        return shelfIconPoint(index, e)
    }

    private func requireShelf(at p: CGPoint) throws {
        guard !dry else { return }
        let w = World.topWindow(at: p)
        guard w?.pid == targetPID else {
            throw DriveError.refused("the pointer at \(point(p)) would land on \(w?.owner ?? "the desktop") (layer \(w?.layer ?? 0)), not shelf")
        }
    }

    func text() -> String { World.text(pid: textPID) ?? "" }

    /// Lines of the stand-in's own TSV log (data/s2_log_*.tsv next to the bundle) whose event column is event.
    func tsvCount(_ event: String) -> Int? {
        let dir = s.appURL.deletingLastPathComponent().appending(path: "data")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.filter { $0.hasPrefix("s2_log_") }.sorted() ?? []
        guard let newest = files.last, let body = try? String(contentsOf: dir.appending(path: newest), encoding: .utf8) else { return nil }
        return body.split(separator: "\n").filter { $0.split(separator: "\t").dropFirst().first == Substring(event) }.count
    }

    func parkPointer() throws {
        guard let w = textEditBounds() else { return }
        try input.move(to: CGPoint(x: w.minX + 120, y: w.midY), duration: 0.2)
    }

    func external() throws -> Display {
        guard let d = World.displays().first(where: { !$0.builtin && $0.id != CGMainDisplayID() }) ?? World.displays().dropFirst().first else {
            throw DriveError.setup("one display connected")
        }
        return d
    }

    var builtin: Display? { World.displays().first { $0.builtin } ?? World.displays().first }

    func center(_ d: Display) -> CGPoint { CGPoint(x: d.bounds.midX, y: d.bounds.midY) }

    /// Moves the bottom Dock to display d by pushing against its bottom edge, as a user does.
    func moveDock(to d: Display) throws {
        if !dry, World.dock()?.host?.id == d.id { return }
        for _ in 0..<3 {
            try input.move(to: CGPoint(x: d.bounds.midX, y: d.bounds.maxY - 1), duration: 0.25)
            try input.push(dx: 0, dy: 6, times: 12)
            if dry { return }
            if try waitUntil(1.5, { World.dock()?.host?.id == d.id }) { return }
        }
        throw DriveError.setup("the Dock did not move to \(d.name)")
    }

    func restoreDockHost() throws {
        guard let uuid = s.dockHost, let d = World.displays().first(where: { $0.uuid == uuid }) else { return }
        try moveDock(to: d)
    }

    /// Puts each display back on the Space it started on, with the user's ⌃← / ⌃→.
    func restoreSpaces() throws {
        for (uuid, start) in s.spaces {
            guard let cur = Spaces.current()[uuid], cur != start, let list = Spaces.list()[uuid],
                  let i = list.firstIndex(where: { $0.id == cur }), let j = list.firstIndex(where: { $0.id == start }),
                  let d = World.displays().first(where: { $0.uuid == uuid }) else { continue }
            try input.move(to: center(d), duration: 0.2)
            for _ in 0..<abs(j - i) {
                try input.press(j > i ? "ctrl+right" : "ctrl+left")
                try pause(0.8)
            }
        }
    }

    struct DesktopSwitch {
        let back: String
        let from: Int
        let to: Int
        let uuid: String
    }

    /// Switches the built-in display to a neighbouring desktop with the user's ⌃← / ⌃→ shortcut.
    func switchDesktop() throws -> DesktopSwitch {
        guard let d = builtin else { throw DriveError.setup("no display") }
        try input.move(to: center(d), duration: 0.2)
        var list = Spaces.list()[d.uuid] ?? []
        let cur = Spaces.current()[d.uuid] ?? 0
        guard var i = list.firstIndex(where: { $0.id == cur }) else { throw DriveError.setup("current Space \(cur) not in the Space list") }
        if !dry, !(i + 1 < list.count && list[i + 1].type == 0), !(i > 0 && list[i - 1].type == 0) {
            let shot = screenshots && !dry ? URL(fileURLWithPath: s.out).appending(path: "screens/\(caseID)_mission-control") : nil
            let id = try MissionControl.addDesktop(on: d, shot: shot)
            s.addedDesktop = id
            Store.save(s)
            list = Spaces.list()[d.uuid] ?? []
            i = list.firstIndex { $0.id == cur } ?? i
            record("desktop-added", ["space": id, "display": d.name, "spaces": list.map(\.id)])
        }
        let go: String, back: String, target: Int
        if i + 1 < list.count, list[i + 1].type == 0 {
            (go, back, target) = ("ctrl+right", "ctrl+left", list[i + 1].id)
        } else if i > 0, list[i - 1].type == 0 {
            (go, back, target) = ("ctrl+left", "ctrl+right", list[i - 1].id)
        } else {
            throw DriveError.setup("no neighbouring desktop on \(d.name)")
        }
        try input.press(go)
        if !dry {
            guard try waitUntil(3, { Spaces.current()[d.uuid] == target }) else { throw DriveError.setup("\(go) did not switch desktops") }
            try pause(0.8)
        }
        observe("on the other desktop")
        return DesktopSwitch(back: back, from: cur, to: target, uuid: d.uuid)
    }

    func switchBack(_ sw: DesktopSwitch) throws {
        try input.press(sw.back)
        if !dry {
            _ = try waitUntil(3) { Spaces.current()[sw.uuid] == sw.from }
            try pause(0.8)
        }
    }

    func requireStageManager() throws {
        guard dry || Settings.read().stageManager else { throw DriveError.setup("Stage Manager is off after the baseline turned it on") }
    }

    /// Runs body, then terminates any process of these bundles that appeared meanwhile: this run caused it.
    func launching(_ bundles: [String], _ body: () throws -> Void) throws {
        let before = Set(bundles.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }.map(\.processIdentifier))
        defer {
            for bundle in bundles {
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) where !before.contains(app.processIdentifier) {
                    record("terminate", ["pid": app.processIdentifier, "bundle": bundle, "how": Lifecycle.terminate(app.processIdentifier)])
                }
            }
        }
        try body()
    }

    // MARK: Own libraries (filling cases)

    /// Writes this case's library into a fresh folder, <out>/libraries/<name>/ (write gets its library.json), relaunches
    /// the app on it with any extra environment, on an empty preferences domain when freshDefaults, and converges to the
    /// case's environment again. The app keeps its backup and any file it sets aside in the same folder, which the
    /// evidence keeps.
    @discardableResult
    func relaunch(_ name: String, env extra: [String: String] = [:], freshDefaults: Bool = false, languages: [String] = [], _ write: (URL) throws -> Void) throws -> URL {
        let file = URL(fileURLWithPath: s.out).appending(path: "libraries/\(name)/library.json")
        guard !dry else {
            record("would-relaunch", ["library": file.path, "env": extra, "fresh_defaults": freshDefaults])
            return file
        }
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(file)
        try relaunch(on: file, env: extra, freshDefaults: freshDefaults, languages: languages)
        try baseline(env)
        return file
    }

    /// Like relaunch, and types letters one at a time into TextEdit from the moment the open is requested, as a user
    /// typing through a login launch does. Each letter goes out only while TextEdit is the menu-bar app and holds keyboard
    /// focus, so nothing is typed into Hotbar. Returns the letters it posted.
    func relaunchTyping(_ name: String, letters: String, _ write: (URL) throws -> Void) throws -> String {
        let file = URL(fileURLWithPath: s.out).appending(path: "libraries/\(name)/library.json")
        guard !dry else {
            record("would-relaunch-typing", ["library": file.path, "letters": letters])
            try input.type(letters)
            return letters
        }
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(file)
        var typed = ""
        var stopped: [String: Any]?
        let pid = textPID
        let input: Input = self.input
        try relaunch(on: file) {
            for ch in letters {
                guard World.frontmost()?.pid == pid, World.focusedPID() == pid else {
                    stopped = ["after": typed, "frontmost": World.frontmost()?.bundle ?? "?", "focused": World.focused()]
                    return
                }
                try input.type(String(ch))
                typed.append(ch)
            }
        }
        if let stopped { record("typing-stopped", stopped) }
        try pause(0.3)
        return typed
    }

    /// Quits and opens the app again on the library it has now, keeping its preferences: a user quitting and coming back.
    /// With files, they are what opens it.
    func relaunchKeeping(_ library: URL, languages: [String] = [], files: [URL] = []) throws {
        guard !dry else { return record("would-relaunch", ["library": library.path, "keeps": true]) }
        try relaunch(on: library, languages: languages, files: files)
        try baseline(env)
    }

    private func relaunch(on library: URL, env extra: [String: String] = [:], freshDefaults: Bool = false, languages: [String] = [], files: [URL] = [], whileOpening: () throws -> Void = {}) throws {
        let old = targetPID
        let r = try Lifecycle.relaunch(&s, library: library, env: extra, freshDefaults: freshDefaults, languages: languages, files: files, whileOpening: whileOpening)
        launchMark = r.mark
        record("relaunch", ["old_pid": old, "quit": r.quit, "pid": r.pid, "library": library.path, "state_log_line": r.mark, "env": extra, "fresh_defaults": freshDefaults])
    }

    /// Runs body, then relaunches the app on a fresh copy of the standard fixture whatever body did, so the cases after
    /// it find the three pages launch wrote, unedited.
    func restoringFixture(freshDefaults: Bool = false, _ body: () throws -> Void) throws {
        var failure: Error?
        do { try body() } catch { failure = error }
        if !dry {
            input.releaseAll()
            try Fixture.write(to: s.fixtureURL)
            try relaunch(on: s.fixtureURL, freshDefaults: freshDefaults)
        }
        if let failure { throw failure }
    }

    // MARK: Finder (drags in)

    /// Copies the app with cp -R into a fresh folder, ~/Library/Caches/hotbar-drive/finder/<case>-<time>/, a path with no
    /// symlink in it, so the path the app logs is the one written here.
    func copyApp(_ source: String) throws -> FinderCopy {
        let f = DateFormatter()
        f.dateFormat = "HHmmss"
        let dir = Store.dir.appending(path: "finder/\(caseID)-\(f.string(from: Date()))")
        let copy = FinderCopy(dir: dir, app: dir.appending(path: URL(fileURLWithPath: source).lastPathComponent))
        record("copy-app", ["from": source, "to": copy.app.path])
        guard !dry else { return copy }
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cp = shell("/bin/cp", ["-R", source, copy.app.path])
        guard cp.status == 0 else { throw DriveError.setup("cp -R \(source) \(copy.app.path) failed: \(cp.out)") }
        return copy
    }

    /// Opens the copy's folder in its own Finder window and puts that window at the main display's top-left, 440 × 260,
    /// so the icon is clear of TextEdit and above where the shelf opens. A second window goes beside the first. More than
    /// four items need a taller one: an icon out of sight has no spot of its own to press.
    func showInFinder(_ copy: inout FinderCopy, second: Bool = false, height: CGFloat = 260) throws {
        record("action", ["open": copy.dir.path])
        guard !dry else { return }
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier else {
            throw DriveError.setup("Finder is not running")
        }
        let app = AXUIElementCreateApplication(finder)
        _ = shell("/usr/bin/open", [copy.dir.path])
        var window: AXUIElement?
        _ = try waitUntil(5) {
            window = (AX.get(app, kAXWindowsAttribute) as [AXUIElement]?)?.first { (AX.get($0, kAXTitleAttribute) as String?) == copy.dir.lastPathComponent }
            return window != nil
        }
        guard let window else { throw DriveError.setup("Finder opened no window titled \(copy.dir.lastPathComponent)") }
        copy.window = window
        let main = CGDisplayBounds(CGMainDisplayID())
        var origin = CGPoint(x: main.minX + (second ? 524 : 16), y: main.minY + 40), size = CGSize(width: 440, height: height)
        AX.set(window, kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
        AX.set(window, kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
        try pause(0.6)
        record("finder-window", ["title": copy.dir.lastPathComponent, "frame": AX.frame(window).map { rect($0) as Any } ?? NSNull()])
    }

    /// Teardown: closes the copy's Finder window and deletes its folder. Not a check.
    func removeCopy(_ copy: FinderCopy) {
        guard !dry else { return }
        cancelDrag()
        if let w = copy.window, let close: AXUIElement = AX.get(w, kAXCloseButtonAttribute) { AX.press(close) }
        try? FileManager.default.removeItem(at: copy.dir)
        record("copy-removed", ["dir": copy.dir.path, "gone": !FileManager.default.fileExists(atPath: copy.dir.path)])
    }

    /// Ends a drag that a stopped case left going, with Esc so nothing is dropped. Finder hangs in a drag whose file is
    /// deleted under it, and then opens no window for any later case.
    func cancelDrag() {
        guard input.isDragging else { return }
        try? input.press("esc")
        try? pause(0.3)
        input.releaseAll()
        try? pause(0.5)
    }

    /// Brings a drag to a spot as a hand does, slowing over the last few points. When the pointer stops dead as it gets
    /// there, the window can hear nothing of the drag until the button comes up.
    func bringDrag(to p: CGPoint, duration: Double = 0.2) throws {
        try input.drag(to: CGPoint(x: p.x - 8, y: p.y), duration: duration)
        try pause(0.1)
        try input.drag(to: p, duration: 0.1)
    }

    /// Presses the copy's icon in its Finder window and drags it 30 pt, so Finder starts a drag session. The button stays
    /// down. A Finder drag starts only on a Finder window. The first one on a fresh Mac can take a second to begin, and
    /// moving on before it has begun drags nothing. A press Finder ignores is tried once more.
    func startFinderDrag(_ copy: FinderCopy) throws {
        let p = try finderItem(copy)
        try require(.finder, at: p, "a Finder drag")
        let drags = NSPasteboard(name: .drag).changeCount
        for attempt in 1...2 {
            try input.move(to: p)
            try input.mouseDown(at: p)
            try pause(0.2)
            try input.drag(to: CGPoint(x: p.x + 30, y: p.y), duration: 0.1)
            if try dry || waitUntil(3, { NSPasteboard(name: .drag).changeCount != drags }) { break }
            record("finder-drag", ["began": false, "attempt": attempt, "windows": World.windows().filter { $0.owner == "Finder" }.map(\.json)])
            observe("no Finder drag \(attempt)")
            guard attempt == 1 else { break }
            try input.mouseUp()
            try pause(1)
        }
        try pause(0.2)
    }

    /// The copy's icon in its Finder window: the centre of the element Finder's AX tree names it by (an image before a
    /// label), else the first icon's spot in the content area, the widest scroll area, 60 pt in and 50 pt down.
    func finderItem(_ copy: FinderCopy) throws -> CGPoint {
        guard !dry else { return .zero }
        guard let w = copy.window else { throw DriveError.setup("no Finder window shows \(copy.dir.path)") }
        let folder = copy.dir.lastPathComponent
        if let title = AX.get(w, kAXTitleAttribute) as String?, title != folder {
            // A drag that rests on a folder opens it, and a drop there leaves the window in it.
            record("finder-back", ["from": title, "to": folder])
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            try input.press("cmd+[")
            guard try waitUntil(3, { (AX.get(w, kAXTitleAttribute) as String?) == folder }) else { throw DriveError.setup("Finder's window shows \(title), not \(folder)") }
            try pause(0.5)
        }
        let names: Set = [copy.app.lastPathComponent, copy.app.deletingPathExtension().lastPathComponent]
        let labels = [kAXTitleAttribute, kAXFilenameAttribute, kAXValueAttribute, kAXDescriptionAttribute]
        var hits: [(role: String, frame: CGRect)] = []
        _ = try waitUntil(3) {
            hits = AX.all(w, depth: 14) { el in AX.role(el) != kAXWindowRole && labels.contains { names.contains((AX.get(el, $0) as String?) ?? "") } }
                .compactMap { el in AX.frame(el).flatMap { $0.width > 0 && $0.height > 0 ? (AX.role(el), $0) : nil } }
            return !hits.isEmpty
        }
        let rank = [kAXImageRole, kAXTextFieldRole, kAXStaticTextRole]
        if let hit = hits.min(by: { (rank.firstIndex(of: $0.role) ?? rank.count) < (rank.firstIndex(of: $1.role) ?? rank.count) }) {
            record("finder-item", ["how": "ax", "role": hit.role, "frame": rect(hit.frame)])
            return CGPoint(x: hit.frame.midX, y: hit.frame.midY)
        }
        guard let content = AX.all(w, depth: 8, { AX.role($0) == kAXScrollAreaRole }).compactMap(AX.frame).max(by: { $0.width < $1.width }) else {
            throw DriveError.setup("Finder's window names no \(copy.app.lastPathComponent) and has no content area; tree \(json(AX.dump(w, depth: 5)).prefix(2500))")
        }
        let p = CGPoint(x: content.minX + 60, y: content.minY + 50)
        record("finder-item", ["how": "geometry", "content": rect(content), "at": point(p)])
        return p
    }

    // MARK: Hotbar's own controls (AX)

    /// The target's AX windows, its menu bar left out: the shelf, the missing-app popover, the open panel.
    var targetWindows: [AXUIElement] { AX.children(AXUIElementCreateApplication(targetPID)).filter { AX.role($0) != kAXMenuBarRole } }

    /// The frame of a target button by its accessibility title (the notice strip's "Close"), inside area when given.
    func targetButton(_ title: String, inside area: CGRect?) -> CGRect? {
        targetWindows.flatMap { AX.all($0, depth: 8) { AX.role($0) == kAXButtonRole && AX.label($0) == title } }
            .compactMap(AX.frame).first { f in area.map { $0.insetBy(dx: -1, dy: -1).contains(f) } ?? true }
    }

    /// The missing-app popover: the static texts and the buttons, with frames, of the target window holding a Remove button.
    func missingPopover() -> (texts: [String], buttons: [String: CGRect])? {
        let isRemove = { (el: AXUIElement) in AX.role(el) == kAXButtonRole && AX.label(el) == "Remove" }
        guard let w = targetWindows.first(where: { AX.find($0, depth: 8, isRemove) != nil }) else { return nil }
        let texts = AX.all(w, depth: 8) { AX.role($0) == kAXStaticTextRole }.compactMap { AX.get($0, kAXValueAttribute) as String? }
        var buttons: [String: CGRect] = [:]
        for b in AX.all(w, depth: 8, { AX.role($0) == kAXButtonRole }) { buttons[AX.label(b)] = AX.frame(b) }
        return (texts, buttons)
    }

    /// The titles of the target's AX windows, for finding the open panel and for evidence.
    var targetWindowTitles: [String] { targetWindows.compactMap { AX.get($0, kAXTitleAttribute) as String? } }

    /// The page the app last committed, from the newest show, hide or page line since its launch. Edit, drag and missing
    /// lines name the page they touched, which needn't be the committed one.
    var lastPage: String? { events(since: launchMark).last { ["show", "hide", "page"].contains($0.event) && $0.page != nil }?.page }

    /// With the shelf closed on another page, ⌥⌘1 opens it on page 1 and ⌥⌘1 again closes it, so every case
    /// starts on page 1. Builds without pages log no page and skip this.
    private func resetPage() throws {
        guard !dry, let first = pages.first?.id, let from = lastPage, from != first, last?.panelVisible == false else { return }
        let m = mark()
        try pageShortcut(1)
        guard try waitUntil(1.5, { events(since: m).contains { $0.event == "show" && $0.page == first } }) else {
            throw DriveError.setup("the page reset's ⌥⌘1 did not open the shelf on \(first); saw \(events(since: m).map(\.summary))")
        }
        try pause(0.3)
        let m2 = mark()
        try pageShortcut(1)
        guard try waitUntil(1.5, { events(since: m2).contains { $0.event == "hide" } }) else {
            throw DriveError.setup("the page reset's second ⌥⌘1 did not close the shelf; saw \(events(since: m2).map(\.summary))")
        }
        try pause(0.4)
        record("page-reset", ["from": from, "to": first, "state_log_lines": [m, mark()]])
    }

    // MARK: Baseline

    /// Converges to env: settings, shelf closed, TextEdit full screen or not, TextEdit frontmost with the caret at the end.
    func baseline(_ env: Env) throws {
        self.env = env
        var want = s.snapshot
        if let v = env.autohide { want.autohide = v }
        if let v = env.orientation { want.orientation = Snapshot.orientation(v) }
        if let v = env.magnification { want.magnification = v }
        if let v = env.stageManager { want.stageManager = v }
        if let v = env.clickRevealsDesktop { want.clickRevealsDesktop = v }
        if dry {
            if want != Settings.read() { record("would-apply-settings", want.json) }
        } else {
            if want.stageManager != Settings.read().stageManager {
                let toggled = StageManager.set(want.stageManager)
                record("stage-manager", toggled)
                guard toggled["ok"] as? Bool == true else {
                    throw DriveError.setup("Stage Manager did not turn \(want.stageManager ? "on" : "off") from its Control Center toggle: \(toggled["error"] as? String ?? "the WindowManager preference never changed"); see steps.jsonl")
                }
            }
            let changed = Settings.apply(want)
            if !changed.isEmpty {
                record("settings", ["changed": changed, "now": want.json])
                try pause(1.2)
                if changed.contains("dock_orientation") { _ = try waitUntil(3) { World.dock().map { $0.edge == want.edge && $0.host != nil } ?? false } }
            }
        }
        if !dry, pageMenuWindow() != nil {
            try input.press("esc")
            _ = try waitUntil(1) { pageMenuWindow() == nil }
        }
        if !dry, let l = last, l.panelVisible, World.displays().contains(where: { $0.bounds.intersects(l.cg) }) {
            if l.panelKey { try input.press("esc") }
            _ = try waitUntil(1.5) { last?.panelVisible == false }
        }
        try resetPage()
        if let w = World.mainWindow(pid: textPID), ((AX.get(w, "AXFullScreen") as Bool?) ?? false) != env.fullScreen {
            if dry {
                record("would-set-full-screen", ["value": env.fullScreen])
            } else {
                AX.set(w, "AXFullScreen", env.fullScreen ? kCFBooleanTrue : kCFBooleanFalse)
                _ = try waitUntil(4) { ((AX.get(w, "AXFullScreen") as Bool?) ?? false) == env.fullScreen }
                try pause(1.2)
            }
        }
        guard !dry else { return }
        if World.frontmost()?.pid != textPID {
            AX.set(AXUIElementCreateApplication(textPID), kAXFrontmostAttribute, kCFBooleanTrue)
            if let w = World.mainWindow(pid: textPID) { AXUIElementPerformAction(w, kAXRaiseAction as CFString) }
            if try !waitUntil(1.5, { World.frontmost()?.pid == textPID }) {
                record("activate-fallback", ["open": "-a \(Lifecycle.textEdit.path)"])
                _ = shell("/usr/bin/open", ["-a", Lifecycle.textEdit.path])
            }
            guard try waitUntil(3, { World.frontmost()?.pid == textPID }) else {
                throw DriveError.setup("could not bring TextEdit to the front (frontmost \(World.frontmost()?.bundle ?? "?"))")
            }
        }
        if let t = World.textArea(pid: textPID) {
            AX.set(t, kAXFocusedAttribute, kCFBooleanTrue)
            var range = CFRange(location: text().utf16.count, length: 0)
            AX.set(t, kAXSelectedTextRangeAttribute, AXValueCreate(.cfRange, &range)!)
        }
        try pause(0.3)
        observe("baseline")
    }
}
