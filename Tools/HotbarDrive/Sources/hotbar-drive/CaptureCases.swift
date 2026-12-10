import AppKit

// MARK: Another app's capture: CleanShot's frozen screen and its shortcut (the capture fix)

/// `hotbar-drive capture-stand-in` as a child process, and its marker lines.
private final class StandIn {
    let marker: URL
    private let process: Process?

    init(_ r: Run, _ name: String, _ args: [String]) throws {
        marker = URL(fileURLWithPath: r.s.out).appending(path: "stand-ins/\(r.caseID)-\(name).jsonl")
        guard !r.dry else {
            process = nil
            r.record("would-start-stand-in", ["args": args])
            return
        }
        try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
        p.arguments = ["capture-stand-in", "--marker", marker.path] + args
        try p.run()
        process = p
        r.record("stand-in", ["pid": Int(p.processIdentifier), "args": args, "marker": marker.path])
    }

    var lines: [[String: Any]] {
        guard let data = try? Data(contentsOf: marker) else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }

    func count(_ event: String) -> Int { lines.filter { $0["event"] as? String == event }.count }

    /// The first line of event after the first `after` of them.
    func wait(_ event: String, after: Int = 0, timeout: Double = 3) throws -> [String: Any]? {
        guard process != nil else { return nil }
        var hit: [String: Any]?
        _ = try waitUntil(timeout) {
            let all = lines.filter { $0["event"] as? String == event }
            hit = all.count > after ? all[after] : nil
            return hit != nil
        }
        return hit
    }

    func stop(_ r: Run) {
        guard let process else { return }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
        r.record("stand-in-stopped", ["pid": Int(process.processIdentifier), "lines": lines])
    }
}

private func noStandInApp(_ r: Run) -> String? { r.isStandIn ? "the stand-in app has no page shortcuts" : nil }

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private func registered(_ r: Run, _ standIn: StandIn) throws {
    let line = try standIn.wait("registered")
    r.check("outside: the capture stand-in holds \u{2325}\u{2318}1 (a non-exclusive Carbon registration, as CleanShot's)",
            r.dry ? nil : line?["status"] as? Int == 0, line.map { json($0) } ?? "no registered line in \(standIn.marker.path)")
}

/// ⌥⌘1 goes to the stand-in, which puts up its overlay, and the shelf neither opens nor turns.
private func pressGoesToStandIn(_ r: Run, _ standIn: StandIn, presses: Int) throws {
    let m = r.mark()
    try r.pageShortcut(1)
    let pressed = try standIn.wait("pressed", after: presses)
    r.check("outside: the stand-in got \u{2325}\u{2318}1 and put up its capture overlay", r.dry ? nil : pressed != nil,
            pressed.map { json($0) } ?? "no press in \(standIn.lines)")
    if try standIn.wait("overlay_up", after: presses) != nil { r.observe("capture overlay up") }
    r.check("app log: \u{2325}\u{2318}1 opens no shelf while another app holds it", try r.none("show", since: m, for: 1.5), saw(r, m))
    r.check("app log: no trigger from \u{2325}\u{2318}1", r.dry ? nil : !r.events(since: m).contains { $0.event == "trigger" }, saw(r, m))
    _ = try standIn.wait("overlay_down", after: presses)
    try pause(0.4)
}

private let overlayOnly = Case("P1", "capture", "Another app's frozen-screen capture: a borderless window over the whole screen, above everything and on every Space, takes the keyboard, activates its app and quits, and the shelf never opens") { r in
    let m = r.mark()
    let standIn = try StandIn(r, "overlay", ["--overlay-now", "--hold", "1.2", "--quit"])
    defer { standIn.stop(r) }
    let up = try standIn.wait("overlay_up")
    r.check("outside: the stand-in's overlay went up", r.dry ? nil : up != nil, "\(standIn.lines)")
    r.observe("capture overlay up")
    if let state = try standIn.wait("overlay_state") { r.note("stand-in overlay: \(json(state))") }
    let quit = try standIn.wait("quit", timeout: 4)
    r.check("outside: the stand-in took its overlay down and quit", r.dry ? nil : quit != nil, "\(standIn.lines)")
    r.check("app log: no show while the overlay was up or after it went", try r.none("show", since: m, for: 1.0), saw(r, m))
    r.check("app log: no trigger at all", r.dry ? nil : !r.events(since: m).contains { $0.event == "trigger" }, saw(r, m))
    r.observe("after the overlay")
}

private let takenAfter = Case("P2", "capture", "Another app registers \u{2325}\u{2318}1 after Hotbar did (CleanShot's capture): the press is that app's capture and never opens the shelf; the shortcut, \u{2325}\u{2318}2 and a Dock click still work", blocked: noStandInApp) { r in
    try r.restoringFixture {
        let standIn = try StandIn(r, "hotkey", ["--hotkey", "opt+cmd+1", "--hold", "1.0", "--time-checks", "200"])
        defer { standIn.stop(r) }
        try registered(r, standIn)
        if let t = try standIn.wait("time_checks") { r.note("press-time ownership check (give up, exclusive test, take back), 200 rounds: \(json(t))") }
        let m = r.mark()
        try pressGoesToStandIn(r, standIn, presses: 0)
        let given = try r.next("hotkeys", since: m)
        r.check("app log: Hotbar lets \u{2325}\u{2318}1 go (hotkeys, reason \u{2325}\u{2318}1)", r.dry ? nil : given?.reason?.contains("\u{2325}\u{2318}1") == true,
                given?.summary ?? saw(r, m))
        try pressGoesToStandIn(r, standIn, presses: 1)

        let m2 = r.mark()
        try r.shortcut()
        _ = try r.expectShow("hotkey", since: m2)
        let pages = r.pages
        let m3 = r.mark()
        try r.pageShortcut(2)
        let turned = try r.next("page", since: m3)
        r.check("app log: \u{2325}\u{2318}2 still turns to page 2", r.dry ? nil : pages.count > 1 && turned?.page == pages[1].id, turned?.summary ?? saw(r, m3))
        try r.close()
        let m4 = r.mark()
        _ = try r.clickDock()
        _ = try r.expectShow("dock", since: m4)
        try r.close()
    }
}

private let takenBefore = Case("P3", "capture", "Another app holds \u{2325}\u{2318}1 before Hotbar starts: Hotbar leaves it alone at launch and the press opens nothing; once that app is gone, Hotbar takes \u{2325}\u{2318}1 back on its next launch", blocked: noStandInApp) { r in
    try r.restoringFixture {
        let standIn = try StandIn(r, "hotkey", ["--hotkey", "opt+cmd+1", "--hold", "0.8"])
        do {
            try registered(r, standIn)
            let m = r.mark()
            try r.relaunchKeeping(r.s.fixtureURL)
            let launch = r.events(since: m).first { $0.event == "hotkeys" }
            r.check("app log: at launch Hotbar skips \u{2325}\u{2318}1 (hotkeys, reason \u{2325}\u{2318}1)", r.dry ? nil : launch?.reason?.contains("\u{2325}\u{2318}1") == true,
                    launch?.summary ?? saw(r, m))
            try pressGoesToStandIn(r, standIn, presses: 0)
        } catch {
            standIn.stop(r)
            throw error
        }
        standIn.stop(r)
        try pause(0.5)
        try r.relaunchKeeping(r.s.fixtureURL)
        let m2 = r.mark()
        try r.pageShortcut(1)
        _ = try r.expectShow("page_shortcut", since: m2)
        try r.close()
    }
}

let captureCases: [Case] = [overlayOnly, takenAfter, takenBefore]
