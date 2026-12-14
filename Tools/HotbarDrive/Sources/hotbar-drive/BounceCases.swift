import AppKit

// MARK: The launch bounce (DESIGN.md, Motion): 18 pt, 700 ms a hop, up to three, until the app finishes launching

private let calculatorID = "com.apple.calculator"
private let chess = "/System/Applications/Chess.app"
private let dictionary = "/System/Applications/Dictionary.app"
private let away = CGPoint(x: 200, y: 60)
/// GitHub's macOS image has Reduce Motion on; a Debug build ignores it for the bounce with this (LaunchBounces).
private let fullMotion = ["HOTBAR_IGNORE_REDUCE_MOTION": "1"]

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private func bundleID(_ path: String) -> String { Bundle(path: path)?.bundleIdentifier ?? "" }

private func notRunning(_ r: Run, _ bundle: String, _ name: String) {
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).filter { !$0.isTerminated }
    r.check("outside: \(name) isn't running before the click", r.dry ? nil : running.isEmpty, "pids \(running.map(\.processIdentifier))")
}

private func openShelf(_ r: Run) throws -> StateEvent? {
    let m = r.mark()
    try r.shortcut()
    let e = try r.expectShow("hotkey", since: m)
    try pause(0.3)
    return e
}

private func library(_ r: Run, _ name: String, stayOpen: String, env: [String: String]) throws {
    try r.relaunch(name, env: env) { try Fixture.write(Fixture.pages(), to: $0, settings: ["stayOpen": stayOpen]) }
}

/// Region captures around an icon while it bounces, each started without waiting, with the launched app's
/// `isFinishedLaunching` polled every 10 ms in between. Ends at `bounce_end` or after `limit` seconds.
private struct Burst {
    var shots: [(file: URL, at: UInt64)] = []
    var finishedAt: UInt64?
    var end: StateEvent?

    static func area(around p: CGPoint) -> CGRect {
        CGRect(x: p.x - 40, y: p.y - 72, width: 80, height: 128).integral
    }
}

private func burst(_ r: Run, around p: CGPoint, bundle: String, since m: Int, label: String, limit: Double = 3.0) throws -> Burst {
    var b = Burst()
    guard !r.dry else { return b }
    let area = Burst.area(around: p)
    var processes: [Process] = []
    let started = nowNs()
    var lastShot: UInt64 = 0
    while Double(nowNs() - started) / 1e9 < limit {
        let now = nowNs()
        if b.finishedAt == nil, NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains(where: { $0.isFinishedLaunching }) {
            b.finishedAt = now
        }
        if b.end == nil, let end = r.events(since: m).first(where: { $0.event == "bounce_end" }) { b.end = end }
        if b.end != nil, b.finishedAt != nil { break }
        if Shots.allowed, Double(now - lastShot) / 1e9 >= 0.09 {
            let file = URL(fileURLWithPath: r.s.out).appending(path: "screens/\(r.caseID)_\(label)_\(String(format: "%02d", b.shots.count)).png")
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-t", "png", "-R\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))", file.path]
            if (try? shot.run()) != nil {
                processes.append(shot)
                b.shots.append((file, now))
                lastShot = now
            }
        }
        try pause(0.01)
    }
    for shot in processes { shot.waitUntilExit() }
    r.record("bounce-burst", ["shots": b.shots.map { ["file": $0.file.path, "t_ns": $0.at] }, "finished_launching_ns": b.finishedAt ?? NSNull(),
                              "bounce_end": b.end?.summary ?? NSNull()])
    return b
}

/// How far up the icon at p sits in `file` against `rest`, in points (negative is down): the shift of the icon's
/// 40 × 52 pt box that matches the rest image best, in whole points from −24 to 24.
private func rise(_ rest: Pixels?, _ file: URL, at p: CGPoint) -> Double? {
    guard let rest, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let shot = Pixels(image, area: rest.area) else { return nil }
    var best: (shift: Double, cost: Double)?
    for s in -24...24 {
        var cost = 0.0, n = 0
        for dy in stride(from: -26.0, through: 26.0, by: 2) {
            for dx in stride(from: -20.0, through: 20.0, by: 4) {
                let a = rest.luma(at: CGPoint(x: p.x + dx, y: p.y + dy)), b = shot.luma(at: CGPoint(x: p.x + dx, y: p.y + dy - Double(s)))
                guard a >= 0, b >= 0 else { continue }
                cost += abs(a - b)
                n += 1
            }
        }
        guard n > 0 else { continue }
        let mean = cost / Double(n)
        if best == nil || mean < best!.cost { best = (Double(s), mean) }
    }
    return best?.shift
}

private func restPixels(_ r: Run, at p: CGPoint, _ label: String) -> Pixels? {
    guard !r.dry else { return nil }
    let file = URL(fileURLWithPath: r.s.out).appending(path: "screens/\(r.caseID)_\(label)_rest.png")
    let pixels = Shots.capture(Burst.area(around: p), to: file)
    if pixels != nil { r.record("screenshot", ["label": "\(label) at rest", "files": [file.path]]) }
    return pixels
}

/// The bounce after a click: started, ended because the app finished launching, at a hop boundary, no sooner than the
/// launch finished and within one hop of it, and visibly up by about 18 pt, then back at rest.
private func expectBounce(_ r: Run, _ name: String, bundle: String, at p: CGPoint, rest: Pixels?, since m: Int, label: String) throws {
    let start = try r.next("bounce", since: m) { $0.reason == "start" && $0.app == bundle }
    r.check("app log: bounce start for \(name), 3 hops at most", r.dry ? nil : start?.index == 3, start?.summary ?? "no bounce start within 1.5 s; \(saw(r, m))")
    let b = try burst(r, around: p, bundle: bundle, since: m, label: label)
    guard !r.dry else { return }
    let end = b.end
    r.check("app log: bounce_end for \(name), reason launched", end.map { $0.reason == "launched" && $0.app == bundle } ?? false,
            end?.summary ?? "no bounce_end within 3 s; \(saw(r, m))")
    if let start, let end, let hops = end.index {
        let took = Double(end.tNs - start.tNs) / 1e9
        r.check("app log: it landed at the end of hop \(hops) (\(hops) × 0.7 s, ±0.08 s)", (1...3).contains(hops) && abs(took - Double(hops) * 0.7) <= 0.08,
                String(format: "%.3f s from start to bounce_end, %d hops", took, hops))
        if let finished = b.finishedAt {
            let after = (Double(end.tNs) - Double(finished)) / 1e9
            r.check("outside: it landed after \(name) finished launching, within one hop", after >= -0.03 && after <= 0.78,
                    String(format: "bounce_end %.3f s after isFinishedLaunching was seen (polled every 10 ms; start to finish %.3f s)",
                           after, (Double(finished) - Double(start.tNs)) / 1e9))
        } else {
            r.check("outside: \(name) finished launching", false, "isFinishedLaunching never seen within 3 s")
        }
        if let launched = r.events(since: m).first(where: { $0.event == "bounce" && $0.reason == "launched" && $0.app == bundle }), let finished = b.finishedAt {
            r.note(String(format: "app saw \(name) finish launching %.3f s after the driver did", (Double(launched.tNs) - Double(finished)) / 1e9))
        }
    }
    let rises = b.shots.compactMap { shot in rise(rest, shot.file, at: p).map { (shot.at, $0) } }
    let during = rises.filter { at, _ in (start.map { at > $0.tNs } ?? true) && (end.map { at < $0.tNs } ?? true) }.map(\.1)
    if !Shots.allowed {
        r.note("no screen capture on this runner, so the rise isn't measured in pixels")
    } else {
        r.check("pixels: \(name)'s icon rose 10 to 19 pt at its highest capture, never down", (during.max() ?? 0) >= 10 && (during.max() ?? 0) <= 19 && (during.min() ?? 0) >= -1,
                "rise per capture \(during.map { Int($0) }) pt (\(rises.count) captures, about one per 90 ms)")
        let after = restPixels(r, at: p, "\(label)_landed").flatMap { _ in rise(rest, URL(fileURLWithPath: r.s.out).appending(path: "screens/\(r.caseID)_\(label)_landed_rest.png"), at: p) }
        r.check("pixels: \(name)'s icon is back at rest after bounce_end", after.map { abs($0) <= 1 } ?? false, "rise \(after.map { "\($0)" } ?? "unmeasured") pt")
    }
}

private func blocked(_ r: Run) -> String? {
    if r.isStandIn { return "the stand-in has no launch bounce" }
    if r.calculatorIndex == nil { return "Calculator is not on this run's page" }
    if !FileManager.default.fileExists(atPath: chess) || !FileManager.default.fileExists(atPath: dictionary) { return "Chess or Dictionary isn't on this Mac" }
    return nil
}

private let shelfBounce = Case("Q1", "launch-bounce", "Pointer leaves: a click on a not-running app bounces its icon like the Dock (18 pt, 0.7 s a hop) until it finishes launching, with its name label hidden; a click once it runs doesn't bounce", blocked: blocked) { r in
    let icon = r.calculatorIndex ?? 0
    try r.restoringFixture {
        try library(r, "Q1", stayOpen: "whilePointerInside", env: fullMotion)
        r.note("system Reduce Motion \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? "on" : "off"); this launch sets HOTBAR_IGNORE_REDUCE_MOTION=1")
        notRunning(r, calculatorID, "Calculator")
        try r.launching([calculatorID]) {
            try r.input.move(to: away)
            let e = try openShelf(r)
            let p = e.map { r.shelfIconPoint(icon, $0) } ?? .zero
            let rest = restPixels(r, at: p, "shelf")
            let mh = r.mark()
            _ = try r.hoverShelfIcon(icon, e)
            let label = try r.next("label", since: mh, timeout: 2) { $0.app == calculatorID }
            r.check("app log: Calculator's name label shows after the rest", label != nil, label?.summary ?? saw(r, mh))
            r.observe("label before the click")
            let m = r.mark()
            try r.clickShelfIcon(icon, e)
            let launch = try r.next("launch", since: m)
            r.check("app log: launch Calculator, reason click", r.dry ? nil : launch.map { $0.app == calculatorID && $0.reason == "click" }, launch?.summary ?? saw(r, m))
            let hidden = try r.next("label_hidden", since: m)
            r.check("app log: label_hidden for Calculator", r.dry ? nil : hidden?.app == calculatorID, hidden?.summary ?? saw(r, m))
            try expectBounce(r, "Calculator", bundle: calculatorID, at: p, rest: rest, since: m, label: "shelf")
            r.check("app log: no name label again while the pointer rests on the icon, through the bounce and 1 s after",
                    try r.none("label", since: m, for: 1.0) { $0.app == calculatorID }, saw(r, m))
            r.check("app log: the shelf stayed open", r.dry ? nil : !r.events(since: m).contains { $0.event == "hide" }, saw(r, m))
            r.observe("after the bounce")
            let open = r.shelfWindow(e) != nil
            r.check("outside: Hotbar survived the launch with the shelf visible", open)
            guard r.dry || open else { return }
            let m2 = r.mark()
            try r.clickShelfIcon(icon, e)
            let again = try r.next("launch", since: m2)
            r.check("app log: a second click activates the running Calculator", r.dry ? nil : again.map { $0.app == calculatorID && $0.reason == "click" }, again?.summary ?? saw(r, m2))
            r.check("app log: no bounce for an app that's already running", try r.none("bounce", since: m2, for: 1.0), saw(r, m2))
        }
        try r.input.move(to: away)
        try library(r, "Q1-pinned", stayOpen: "untilClicked", env: fullMotion)
        notRunning(r, calculatorID, "Calculator")
        try r.launching([calculatorID]) {
            let e = try openShelf(r)
            let m = r.mark()
            try r.clickShelfIcon(icon, e)
            let start = try r.next("bounce", since: m) { $0.reason == "start" && $0.app == calculatorID }
            r.check("Click Hotbar: a click starts the bounce", r.dry ? nil : start != nil, start?.summary ?? saw(r, m))
            try r.shortcut()
            try r.expectHide("same_trigger", since: m)
            let end = r.events(since: m).first { $0.event == "bounce_end" && $0.app == calculatorID }
            r.check("Click Hotbar: closing the shelf stops the bounce", r.dry ? nil : end?.reason == "hidden", end?.summary ?? saw(r, m))
        }
        try r.input.move(to: away)
    }
}

private let resultsBounce = Case("Q2", "launch-bounce", "Pointer leaves: Return on a not-running search result opens it with no bounce; a click on another not-running result bounces it in the results, clear of the section title", blocked: blocked) { r in
    let chessID = bundleID(chess), dictionaryID = bundleID(dictionary)
    try r.restoringFixture {
        try library(r, "Q2", stayOpen: "whilePointerInside", env: fullMotion)
        notRunning(r, chessID, "Chess")
        notRunning(r, dictionaryID, "Dictionary")
        try r.launching([chessID, dictionaryID]) {
            try r.input.move(to: away)
            var e = try openShelf(r)
            try r.type("chess")
            try pause(0.4)
            let m = r.mark()
            try r.shelfKey("return")
            let launch = try r.next("launch", since: m)
            r.check("app log: Return opens Chess, reason return", r.dry ? nil : launch.map { $0.app == chessID && $0.reason == "return" }, launch?.summary ?? saw(r, m))
            r.check("app log: no bounce for a keyboard launch", try r.none("bounce", since: m, for: 1.2), saw(r, m))
            if r.dry || r.last?.panelVisible == true {
                let mc = r.mark()
                try r.shortcut()
                _ = try r.next("hide", since: mc)
                try pause(0.3)
            }
            try r.input.move(to: away)
            e = try openShelf(r)
            try r.type("dictionary")
            try pause(0.5)
            let ax = r.dry ? nil : r.shelfAX(e)
            let tile = ax?.control("Dictionary")
            r.check("AX: a Dictionary result", r.dry ? nil : tile != nil, ax.map { $0.controls.map(\.summary).prefix(20).joined(separator: "; ") } ?? "no shelf")
            guard r.dry || tile != nil else { return }
            let p = e.map { r.shelfPoint($0, x: 80, down: 137) } ?? .zero
            try r.input.move(to: away)
            let rest = restPixels(r, at: p, "results")
            r.observe("search results")
            let m2 = r.mark()
            try r.click(p, on: .shelf)
            let opened = try r.next("launch", since: m2)
            r.check("app log: a click opens Dictionary from the results, reason click", r.dry ? nil : opened.map { $0.app == dictionaryID && $0.reason == "click" }, opened?.summary ?? saw(r, m2))
            try expectBounce(r, "Dictionary", bundle: dictionaryID, at: p, rest: rest, since: m2, label: "results")
            r.check("app log: no page label over the result", !r.events(since: m2).contains { $0.event == "label" }, saw(r, m2))
            r.observe("results after the bounce")
        }
        try r.input.move(to: away)
    }
}

private let noBounce = Case("Q3", "launch-bounce", "Click away closes on launch with no bounce; with the system's Reduce Motion on, Pointer leaves doesn't bounce either", blocked: blocked) { r in
    let icon = r.calculatorIndex ?? 0
    try r.restoringFixture {
        try library(r, "Q3", stayOpen: "standard", env: fullMotion)
        notRunning(r, calculatorID, "Calculator")
        try r.launching([calculatorID]) {
            try r.input.move(to: away)
            let e = try openShelf(r)
            let m = r.mark()
            try r.clickShelfIcon(icon, e)
            let launch = try r.next("launch", since: m)
            r.check("app log: launch Calculator, reason click", r.dry ? nil : launch.map { $0.app == calculatorID && $0.reason == "click" }, launch?.summary ?? saw(r, m))
            try r.expectHide("launch", since: m)
            r.check("app log: no bounce in Click away", try r.none("bounce", since: m, for: 1.0), saw(r, m))
        }
        guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            return r.note("Reduce Motion is off on this Mac, so its no-bounce half didn't run")
        }
        try r.input.move(to: away)
        try library(r, "Q3-reduce", stayOpen: "whilePointerInside", env: [:])
        _ = try waitUntil(3) { NSRunningApplication.runningApplications(withBundleIdentifier: calculatorID).allSatisfy(\.isTerminated) }
        notRunning(r, calculatorID, "Calculator")
        try r.launching([calculatorID]) {
            let e = try openShelf(r)
            let m = r.mark()
            try r.clickShelfIcon(icon, e)
            let launch = try r.next("launch", since: m)
            r.check("app log: launch Calculator with Reduce Motion on, reason click", r.dry ? nil : launch.map { $0.app == calculatorID && $0.reason == "click" }, launch?.summary ?? saw(r, m))
            r.check("app log: no bounce with Reduce Motion on", try r.none("bounce", since: m, for: 1.0), saw(r, m))
            r.check("app log: the shelf stays open (Pointer leaves)", r.dry ? nil : !r.events(since: m).contains { $0.event == "hide" }, saw(r, m))
        }
        try r.input.move(to: away)
    }
}

let bounceCases: [Case] = [shelfBounce, resultsBounce, noBounce]
