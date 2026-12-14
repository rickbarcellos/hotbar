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

private struct Position {
    let rise: Int
    let shelfRise: Int

    init(_ shot: Pixels, rest: Pixels, at p: CGPoint, search: Bool) {
        func shift(x: ClosedRange<Int>, y: ClosedRange<Int>, range: ClosedRange<Int>) -> Int {
            var best = (shift: 0, cost: Double.infinity)
            for s in range {
                var cost = 0.0
                for dy in stride(from: y.lowerBound, through: y.upperBound, by: 2) {
                    for dx in stride(from: x.lowerBound, through: x.upperBound, by: 4) {
                        let point = CGPoint(x: p.x + CGFloat(dx), y: p.y + CGFloat(dy))
                        cost += abs(rest.luma(at: point) - shot.luma(at: CGPoint(x: point.x, y: point.y - CGFloat(s))))
                    }
                }
                if cost < best.cost { best = (s, cost) }
            }
            return best.shift
        }
        let offset = search ? shift(x: -32...8, y: -68 ... -52, range: -8...8)
                            : shift(x: 76...116, y: -26...26, range: -8...8)
        shelfRise = offset
        rise = shift(x: -20...20, y: -26...26, range: (offset - 24)...(offset + 24)) - offset
    }

    func visibleGap(_ shot: Pixels, at p: CGPoint) -> Int? {
        func ink(_ dy: Int) -> Bool {
            (-32...32).contains { dx in
                shot.luma(at: CGPoint(x: p.x + CGFloat(dx), y: p.y + CGFloat(dy - shelfRise))) > 75
            }
        }
        guard let title = (-68 ... -53).last(where: ink),
              let icon = (-52 ... -24).first(where: ink) else { return nil }
        return icon - title - 1
    }
}

private func restPixels(_ r: Run, at p: CGPoint, _ label: String) -> Pixels? {
    guard !r.dry else { return nil }
    let file = URL(fileURLWithPath: r.s.out).appending(path: "screens/\(r.caseID)_\(label)_rest.png")
    let pixels = Shots.capture(CGRect(x: p.x - 40, y: p.y - 80, width: 176, height: 144), to: file)
    if pixels != nil { r.record("screenshot", ["label": "\(label) at rest", "files": [file.path]]) }
    return pixels
}

/// The bounce after a click: started, ended because the app finished launching, at a hop boundary, no sooner than the
/// launch finished and within one hop of it, and visibly up by about 18 pt, then back at rest.
private func expectBounce(_ r: Run, _ name: String, bundle: String, at p: CGPoint, rest: Pixels?, since m: Int, label: String,
                          click: () throws -> Void) throws {
    let capture = try rest.flatMap { try BounceFrames.start(in: $0.area) }
    defer { capture?.stop() }
    try click()
    let start = try r.next("bounce", since: m) { $0.reason == "start" && $0.app == bundle }
    r.check("app log: bounce start for \(name), 3 hops at most", r.dry ? nil : start?.index == 3, start?.summary ?? "no bounce start within 1.5 s; \(saw(r, m))")
    guard !r.dry else { return }
    var finishedAt: UInt64?
    var end: StateEvent?
    let deadline = nowNs() + 3_000_000_000
    while nowNs() < deadline {
        if finishedAt == nil, NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains(where: { $0.isFinishedLaunching }) {
            finishedAt = nowNs()
        }
        if end == nil { end = r.events(since: m).first { $0.event == "bounce_end" && $0.app == bundle } }
        if end != nil, finishedAt != nil { break }
        try pause(0.01)
    }
    r.check("app log: bounce_end for \(name), reason launched", end.map { $0.reason == "launched" && $0.app == bundle } ?? false,
            end?.summary ?? "no bounce_end within 3 s; \(saw(r, m))")
    if let start, let end, let hops = end.index {
        let took = Double(end.tNs - start.tNs) / 1e9
        r.check("app log: it landed at the end of hop \(hops) (\(hops) × 0.7 s, ±0.08 s)", (1...3).contains(hops) && abs(took - Double(hops) * 0.7) <= 0.08,
                String(format: "%.3f s from start to bounce_end, %d hops", took, hops))
        if let finished = finishedAt {
            let after = (Double(end.tNs) - Double(finished)) / 1e9
            r.check("outside: it landed after \(name) finished launching, within one hop", after >= -0.03 && after <= 0.78,
                    String(format: "bounce_end %.3f s after isFinishedLaunching was seen (polled every 10 ms; start to finish %.3f s)",
                           after, (Double(finished) - Double(start.tNs)) / 1e9))
        } else {
            r.check("outside: \(name) finished launching", false, "isFinishedLaunching never seen within 3 s")
        }
        if let launched = r.events(since: m).first(where: { $0.event == "bounce" && $0.reason == "launched" && $0.app == bundle }), let finished = finishedAt {
            r.note(String(format: "app saw \(name) finish launching %.3f s after the driver did", (Double(launched.tNs) - Double(finished)) / 1e9))
        }
    }
    guard let capture, let rest, let start, let end else {
        return r.check("pixels: a timestamped bounce was captured", false, "missing capture, start or landing")
    }
    let search = label == "results"
    try pause(0.15)
    let landed = restPixels(r, at: p, "\(label)_landed")
    let frames = capture.samples()
    var samples: [(at: UInt64, position: Position, image: CGImage)] = []
    for frame in frames where frame.at > start.tNs && frame.at < end.tNs {
        guard let image = frame.image, let shot = Pixels(image, area: rest.area) else { continue }
        samples.append((frame.at, Position(shot, rest: rest, at: p, search: search), image))
    }
    r.record("bounce-burst", ["frames": samples.map { ["t_ns": $0.at, "rise": $0.position.rise, "shelf_rise": $0.position.shelfRise] as [String: Any] },
                              "first_frame_ns": frames.first?.at ?? NSNull(), "last_frame_ns": frames.last?.at ?? NSNull(),
                              "finished_launching_ns": finishedAt ?? NSNull(), "bounce_end": end.tNs])
    let rises = samples.map(\.position.rise)
    let high = rises.max() ?? 0
    r.check("pixels: \(name)'s icon rose 10 to 19 pt at its highest capture, never down", (10...19).contains(high) && (rises.min() ?? 0) >= -1,
            "rise per displayed frame \(rises) pt")
    let after = landed.map { Position($0, rest: rest, at: p, search: search) }
    r.check("pixels: \(name)'s icon is back at rest after bounce_end", after.map { abs($0.rise) <= 1 } ?? false,
            after.map { "rise \($0.rise) pt relative to shelf, shelf rise \($0.shelfRise) pt" } ?? "unmeasured")
    guard let peak = samples.first(where: { $0.position.rise == high }) else { return }
    let file = URL(fileURLWithPath: r.s.out).appending(path: "screens/\(r.caseID)_\(label)_peak.png")
    guard let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else {
        return r.check("pixels: saved the peak frame", false, file.lastPathComponent)
    }
    CGImageDestinationAddImage(dest, peak.image, nil)
    r.check("pixels: saved the peak frame", CGImageDestinationFinalize(dest), "\(file.lastPathComponent) at \(peak.at) ns")
    if search, let shot = Pixels(peak.image, area: rest.area) {
        let gap = peak.position.visibleGap(shot, at: p)
        r.check("pixels: 18 pt peak clears the title by at least 2 pt", high == 18 && (gap ?? 0) >= 2,
                "rise \(high) pt relative to the title, \(20 - high) pt between layer boxes, \(gap.map(String.init) ?? "unknown") pt between visible marks")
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
            try expectBounce(r, "Calculator", bundle: calculatorID, at: p, rest: rest, since: m, label: "shelf") {
                try r.clickShelfIcon(icon, e)
                let launch = try r.next("launch", since: m)
                r.check("app log: launch Calculator, reason click", r.dry ? nil : launch.map { $0.app == calculatorID && $0.reason == "click" }, launch?.summary ?? saw(r, m))
                let hidden = try r.next("label_hidden", since: m)
                r.check("app log: label_hidden for Calculator", r.dry ? nil : hidden?.app == calculatorID, hidden?.summary ?? saw(r, m))
            }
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
            try expectBounce(r, "Dictionary", bundle: dictionaryID, at: p, rest: rest, since: m2, label: "results") {
                try r.click(p, on: .shelf)
                let opened = try r.next("launch", since: m2)
                r.check("app log: a click opens Dictionary from the results, reason click", r.dry ? nil : opened.map { $0.app == dictionaryID && $0.reason == "click" }, opened?.summary ?? saw(r, m2))
            }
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
