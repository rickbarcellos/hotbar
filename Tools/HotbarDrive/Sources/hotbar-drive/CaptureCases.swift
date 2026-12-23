import AppKit

// MARK: Another app's capture: CleanShot's frozen screen and its shortcut (the capture fix)

/// `hotbar-drive capture-stand-in`, or another stand-in, as a child process, and its marker lines.
final class StandIn {
    let marker: URL
    private let process: Process?

    init(_ r: Run, _ name: String, _ args: [String], command: String = "capture-stand-in") throws {
        marker = URL(fileURLWithPath: r.s.out).appending(path: "stand-ins/\(r.caseID)-\(name).jsonl")
        guard !r.dry else {
            process = nil
            r.record("would-start-stand-in", ["args": args])
            return
        }
        try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
        p.arguments = [command, "--marker", marker.path] + args
        try p.run()
        process = p
        r.standIn = p.processIdentifier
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

/// The combination goes to the stand-in, which puts up its overlay, and the shelf neither opens nor turns.
private func pressGoesToStandIn(_ r: Run, _ standIn: StandIn, _ combo: String, _ name: String, presses: Int) throws {
    let m = r.mark()
    try r.input.press(combo)
    let pressed = try standIn.wait("pressed", after: presses)
    r.check("outside: the stand-in got \(name) and put up its capture overlay", r.dry ? nil : pressed != nil,
            pressed.map { json($0) } ?? "no press in \(standIn.lines)")
    if try standIn.wait("overlay_up", after: presses) != nil { r.observe("capture overlay up") }
    r.check("app log: \(name) opens no shelf", try r.none("show", since: m, for: 1.5), saw(r, m))
    r.check("app log: no trigger and no onboarding from \(name)", r.dry ? nil : !r.events(since: m).contains { ["trigger", "onboarding_opened"].contains($0.event) }, saw(r, m))
    _ = try standIn.wait("overlay_down", after: presses)
    try pause(0.4)
}

private func registered(_ r: Run, _ standIn: StandIn, _ name: String) throws {
    let line = try standIn.wait("registered")
    r.check("outside: the capture stand-in holds \(name) (a non-exclusive Carbon registration, as CleanShot's)",
            r.dry ? nil : line?["status"] as? Int == 0, line.map { json($0) } ?? "no registered line in \(standIn.marker.path)")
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

private let firstRunHoldsNone = Case("P2", "capture", "Page shortcuts are opt-in: a first run registers nothing, so a capture stand-in's \u{2325}\u{2318}1 never opens Hotbar", blocked: noStandInApp) { r in
    try r.restoringFixture(freshDefaults: true) {
        let m = r.mark()
        let file = try r.relaunch("P2", freshDefaults: true) { _ in }
        let opened = try r.next("onboarding_opened", since: m, timeout: 3)
        r.check("app log: a first run (onboarding_opened at welcome)", opened.map { $0.reason == "welcome" }, opened?.summary ?? saw(r, m))
        let hotkeys = r.dry ? nil : r.events(since: m).last { $0.event == "hotkeys" }
        r.check("app log: nothing registered: no page shortcut, no toggle", r.dry ? nil : hotkeys?.index == 0, hotkeys?.summary ?? "no hotkeys line")
        r.check("outside: no library file yet", r.dry ? nil : !FileManager.default.fileExists(atPath: file.path), file.path)
        let standIn = try StandIn(r, "hotkey", ["--hotkey", "opt+cmd+1", "--hold", "1.0"])
        defer { standIn.stop(r) }
        try registered(r, standIn, "\u{2325}\u{2318}1")
        try r.clickTextEdit(avoiding: r.dry ? nil : r.onboardingWindow?.frame)
        try r.expectFront(r.te, "TextEdit in front, the first-run window behind it")
        try pressGoesToStandIn(r, standIn, "opt+cmd+1", "\u{2325}\u{2318}1", presses: 0)
    }
}

private let addedHoldsNone = Case("P3", "capture", "A page added in Settings gets no shortcut, so a capture stand-in's \u{2325}\u{2318}4 never opens it; a shortcut the user records for it opens it", blocked: noStandInApp) { r in
    let pages = Fixture.pages()
    try r.restoringFixture {
        var w = try pagesTab(r, "P3", pages)
        let m = r.mark()
        try r.click(w?.control("Add page", roles: [kAXButtonRole]), "Add page", in: w, on: .window)
        let added = try r.next("setting_changed", since: m) { $0.reason == "page_added" }
        r.check("app log: setting_changed page_added", added != nil, added?.summary ?? saw(r, m))
        _ = try r.next("saved", since: m)
        let file = filePages(r)
        r.check("outside: the library file's added page \"Untitled\" has no shortcut",
                r.dry ? nil : file.count == pages.count + 1 && file.last?["title"] as? String == "Untitled" && fileShortcut(r, pages.count) == nil,
                "pages \(file.map { "\($0["title"] ?? "?"): \($0["shortcut"] ?? "none")" })")
        r.check("app log: adding the page registers nothing new", r.dry ? nil : !r.events(since: m).contains { $0.event == "hotkeys" }, saw(r, m))
        try r.panelKey("return")
        try pause(0.3)
        let newPage = Fixture.Page(id: added?.page ?? "added", title: "Untitled", items: [])
        w = r.dry ? nil : r.settingsWindow
        r.check("AX: the added page's recorder reads Record", r.dry ? nil : showsRecord(pill(w, newPage)), pill(w, newPage)?.summary ?? "no Untitled shortcut button")
        r.observe("added page")
        try closeSettings(r, w)

        let standIn = try StandIn(r, "hotkey", ["--hotkey", "opt+cmd+4", "--hold", "1.0"])
        do {
            try registered(r, standIn, "\u{2325}\u{2318}4")
            try r.clickTextEdit(avoiding: nil)
            try r.expectFront(r.te, "TextEdit in front")
            try pressGoesToStandIn(r, standIn, "opt+cmd+4", "\u{2325}\u{2318}4", presses: 0)
        } catch {
            standIn.stop(r)
            throw error
        }
        standIn.stop(r)

        let e = try { () throws -> StateEvent? in
            let m = r.mark()
            try r.shortcut()
            return try r.expectShow("hotkey", since: m)
        }()
        let m2 = r.mark()
        guard try r.click(r.dry ? nil : r.shelfAX(e)?.control("Settings", roles: [kAXButtonRole]), "the shelf's Settings button", in: r.dry ? nil : r.shelfAX(e), on: .shelf) else { return }
        _ = try r.next("settings_opened", since: m2)
        w = try r.expectWindow("Settings") { r.settingsWindow }
        try r.click(w?.control("Pages", roles: [kAXButtonRole, kAXRadioButtonRole, kAXCheckBoxRole]), "the Pages tab", in: w, on: .window)
        try pause(0.4)
        w = try startRecording(r, r.dry ? nil : r.settingsWindow, newPage)
        let m3 = r.mark()
        try r.panelKey("opt+cmd+4")
        let recorded = try r.next("shortcut_recorded", since: m3)
        r.check("app log: shortcut_recorded available for \u{2325}\u{2318}4 on the added page",
                recorded.map { $0.reason == "available" && $0.path == "\u{2325}\u{2318}4" && $0.page == newPage.id }, recorded?.summary ?? saw(r, m3))
        try expectHotkeys(r, pages.count + 2, since: m3)
        r.check("outside: the library file gives the added page \u{2325}\u{2318}4 (key code 21, modifiers 5)",
                r.dry ? nil : fileShortcut(r, pages.count).map { $0["keyCode"] as? Int == 21 && $0["modifiers"] as? Int == 5 } ?? false,
                "\(fileShortcut(r, pages.count) ?? [:])")
        try closeSettings(r, r.dry ? nil : r.settingsWindow)
        try r.clickTextEdit(avoiding: nil)
        try r.expectFront(r.te, "TextEdit in front again")
        let m4 = r.mark()
        try r.input.press("opt+cmd+4")
        let shown = try r.expectShow("page_shortcut", since: m4)
        r.check("app log: the recorded \u{2325}\u{2318}4 opens the added page", r.dry ? nil : shown?.page == newPage.id, shown?.summary ?? saw(r, m4))
        let m5 = r.mark()
        try r.input.press("opt+cmd+4")
        try r.expectHide("same_trigger", since: m5)
    }
}

let captureCases: [Case] = [overlayOnly, firstRunHoldsNone, addedHoldsNone]
