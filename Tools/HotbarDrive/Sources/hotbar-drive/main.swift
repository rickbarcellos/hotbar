import AppKit

let usage = """
hotbar-drive: drive Hotbar (or a stand-in) on this Mac the way a user does, and read its HOTBAR_STATE_LOG.

  doctor [--app PATH]                 permissions, displays, Dock, Stage Manager, idle, target running and logging
  launch --app PATH [--out DIR]       start TextEdit (fresh untitled doc) and the app with HOTBAR_STATE_LOG=DIR/state.jsonl
  run CASE... | all [--app PATH] [--out DIR] [--dry-run] [--idle S | --immediate] [--screenshots]
                                      run S2 checklist cases; launches and cleans up when no session is open;
                                      --screenshots saves DIR/screens/*.png at each observation when capture is granted
  cleanup                             close TextEdit's docs without saving, kill only the recorded pids, restore settings
  restore                             put back the settings snapshot of the open or crashed session
  wait-idle [--seconds S] [--timeout T]   block until HIDIdleTime >= S (default 10)
  key COMBO [--repeat N] [--interval S]   e.g. ctrl+opt+cmd+h, esc, ctrl+right
  type TEXT
  click X Y [--double]                CG global points (top-left origin)
  click-dock [--app PATH]             reveal the Dock if hidden, then a real click on the app's Dock item
  scroll --gesture DY [--steps N] [--dx DX] [--interval S]
                                      trackpad swipe at the pointer: began, N changed events of DY (and DX) points, ended
  scroll --wheel N [--interval S]     N mouse-wheel notches at the pointer, one line each; negative N moves toward later pages
  observe [--watch S]                 frontmost app, focus, the target's windows, Spaces, displays, Dock
  cases                               list the S2 cases
  screenshot PATH                     PATH_d1.png per display, only when screen capture is already granted (never prompts)
  fixture PATH [--pages N]            write the fixture library launch gives the app (HOTBAR_LIBRARY; 3 pages), each page in a
                                      color of its own, e.g. for the bench
  idle --pid N [--seconds S]          CPU time, wake-ups and footprint of a process over S seconds (default 300); posts nothing
  reorder --pid PID --from I --to J   drag the icon in cell I of PID's open shelf onto cell J with real mouse events (bench)
  capture-stand-in --marker PATH [--hotkey COMBO] [--overlay-now] [--hold S] [--quit]
                                      a screenshot tool's stand-in for the P cases: holds COMBO as CleanShot does and puts up
                                      a full-screen overlay on its press (or at once); posts nothing, writes JSON lines to PATH
  drop-stand-in --marker PATH         the other end of a drag for the T cases: a files-only zone, one for files and
                                      promises, and a web page; posts nothing, writes JSON lines to PATH
  promise-stand-in --marker PATH      an app that makes its files at the drop, for T17: a zone each for three files, two with one
                                      name, and one that can't be made; posts nothing, writes JSON lines to PATH
  look-stand-in --marker PATH --list FOLDER FILE...
                                      looks at each file, then lists FOLDER, for T11's comparison; writes JSON lines to PATH

Input commands start a listen-only guard that aborts on any event this process did not post, wait for
--idle S seconds of HIDIdleTime first (default 10; --immediate skips the wait), and accept --dry-run.
Evidence: --out DIR (default ~/Library/Logs/hotbar-drive/<time>); it survives cleanup.
"""

func appURL(_ o: Options) -> URL? {
    let path = o.flags["app"] ?? ProcessInfo.processInfo.environment["HOTBAR_APP"] ?? Store.load()?.app
    return path.map { URL(fileURLWithPath: $0).standardizedFileURL }
}

func outURL(_ o: Options) -> URL {
    if let out = o.flags["out"] { return URL(fileURLWithPath: out).standardizedFileURL }
    let f = DateFormatter()
    f.dateFormat = "yyyyMMdd_HHmmss"
    return URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Logs/hotbar-drive/\(f.string(from: Date()))")
}

func doctor(_ o: Options) -> Int32 {
    var problems: [String] = []
    let perms: [String: Bool] = [
        "accessibility": AXIsProcessTrusted(), "post_events": CGPreflightPostEventAccess(),
        "listen_events": CGPreflightListenEventAccess(), "screen_capture": CGPreflightScreenCaptureAccess(),
    ]
    for k in ["accessibility", "post_events", "listen_events"] where perms[k] != true {
        if k == "listen_events", hostedCI { continue }
        problems.append("missing permission: \(k)")
    }
    let snap = Settings.read()
    var report: [String: Any] = [
        "permissions": perms,
        "hosted_ci": hostedCI,
        "guard": perms["listen_events"] == true ? "listen-only tap" : hostedCI ? "off on a GitHub-hosted runner without Input Monitoring" : "unavailable",
        "displays": World.displays().map(\.json),
        "settings": snap.json,
        "dock": World.dock()?.json ?? NSNull(),
        "spaces": Spaces.current(),
        "hid_idle_s": (hidIdleSeconds() * 10).rounded() / 10,
    ]
    let session = Store.load()
    if let s = session {
        let alive = s.started.map { ["pid": $0.pid, "role": $0.role, "alive": World.alive($0.pid)] as [String: Any] }
        report["session"] = ["out": s.out, "started": alive, "snapshot": s.snapshot.json, "settings_match_snapshot": snap == s.snapshot]
        if !World.alive(s.pid("target")) { problems.append("session at \(s.out) has no live target: run hotbar-drive cleanup") }
    }
    if let app = appURL(o), let bundle = Bundle(url: app)?.bundleIdentifier {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
        var target: [String: Any] = ["app": app.path, "bundle_id": bundle, "pids": running.map(\.processIdentifier)]
        if let pid = running.first?.processIdentifier {
            let log = World.environment(pid: pid)["HOTBAR_STATE_LOG"]
            let events = log.map { StateLog(path: $0).events() } ?? []
            target["started_by_session"] = session?.pid("target") == pid
            target["state_log"] = log ?? NSNull()
            target["state_log_exists"] = log.map { FileManager.default.fileExists(atPath: $0) } ?? false
            target["state_log_events"] = events.count
            target["last_event"] = events.last?.summary ?? NSNull()
            target["dock_item"] = World.dockItem(app).map { rect($0.frame) } ?? NSNull()
            if log == nil { problems.append("\(bundle) is running without HOTBAR_STATE_LOG; relaunch it with hotbar-drive launch") }
            else if target["state_log_exists"] as? Bool != true { problems.append("\(bundle) is not writing its state log") }
            if session?.pid("target") != pid { problems.append("\(bundle) pid \(pid) was not started by a hotbar-drive session") }
        } else {
            problems.append("\(bundle) is not running: hotbar-drive launch --app \(app.path)")
        }
        report["target"] = target
        let others = NSWorkspace.shared.runningApplications.filter {
            ($0.bundleIdentifier ?? "").hasPrefix("app.hotbar") && $0.bundleIdentifier != bundle
        }
        if !others.isEmpty { problems.append("other Hotbar builds are running and may hold \u{2303}\u{2325}\u{2318}H: \(others.map { "\($0.bundleIdentifier ?? "") pid \($0.processIdentifier)" })") }
    } else {
        problems.append("no target: pass --app PATH or set HOTBAR_APP")
    }
    let textEdit = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").map(\.processIdentifier)
    report["textedit_pids"] = textEdit
    if let pid = textEdit.first, session?.pid("textedit") != pid { problems.append("TextEdit pid \(pid) is not this session's; quit it before launching") }
    report["problems"] = problems
    report["ok"] = problems.isEmpty
    print(json(report, pretty: true))
    return problems.isEmpty ? 0 : 1
}

/// Common prelude for input commands: one driver at a time, the guard, then the idle gate.
func prepareInput(_ o: Options) throws -> Input {
    try Store.lock()
    try Guard.start()
    if !o.dryRun {
        print(json(["waiting_for_idle_s": o.idleGate, "hid_idle_s": hidIdleSeconds()]))
        guard waitIdle(o.idleGate, timeout: o.double("idle-timeout", 1800)) else {
            throw DriveError.refused("the Mac never sat idle for \(o.idleGate) s")
        }
    }
    return Input(dryRun: o.dryRun) { kind, fields in
        var f = fields
        f["action"] = kind
        f["dry_run"] = o.dryRun
        print(json(f))
    }
}

func runCommand(_ o: Options) throws -> Int32 {
    let ids = o.positional
    guard !ids.isEmpty else { throw DriveError.usage("run CASE... | all") }
    let selected = ids == ["all"] ? cases : try ids.map { id in
        guard let c = cases.first(where: { $0.id.lowercased() == id.lowercased() }) else { throw DriveError.usage("unknown case \(id); see hotbar-drive cases") }
        return c
    }
    try Store.lock()
    if !o.dryRun {
        print("waiting for \(o.idleGate) s of idle before launching (HIDIdleTime \(String(format: "%.1f", hidIdleSeconds())) s)")
        guard waitIdle(o.idleGate, timeout: o.double("idle-timeout", 1800)) else { throw DriveError.refused("the Mac never sat idle for \(o.idleGate) s") }
    }
    var launched = false
    let session: Session
    if let s = Store.load(), World.alive(s.pid("target")) {
        session = s
    } else {
        guard let app = appURL(o) else { throw DriveError.usage("run needs --app PATH (or HOTBAR_APP) when no session is open") }
        launched = true
        do {
            session = try Lifecycle.launch(app: app, out: outURL(o))
        } catch {
            if let s = Store.load() { Lifecycle.cleanup(s, note: "launch failed: \(error)") }
            throw error
        }
    }
    let out = URL(fileURLWithPath: session.out)
    try FileManager.default.createDirectory(at: out.appending(path: "cases"), withIntermediateDirectories: true)
    var finished = false
    let finish = {
        guard !finished else { return }
        finished = true
        if launched { Lifecycle.cleanup(Store.load() ?? session, note: "end of run") } else { Settings.apply(session.snapshot) }
    }
    Store.installExitHandlers(finish)
    defer { finish() }

    try Guard.start()
    let r = Run(session: session, dryRun: o.dryRun)
    r.screenshots = o.has("screenshots")
    r.record("run-start", ["cases": selected.map(\.id), "dry_run": o.dryRun, "idle_gate_s": o.idleGate, "snapshot": session.snapshot.json, "displays": World.displays().map(\.json)])
    if !o.dryRun {
        print("waiting for \(o.idleGate) s of idle (HIDIdleTime \(String(format: "%.1f", hidIdleSeconds())) s)")
        guard waitIdle(o.idleGate, timeout: o.double("idle-timeout", 1800)) else { throw DriveError.refused("the Mac never sat idle for \(o.idleGate) s") }
    }
    var rows: [[String: Any]] = []
    var aborted: String?
    for c in selected {
        r.caseID = c.id
        r.checks = []
        r.notes = []
        let start = nowNs(), from = r.mark()
        var status = "pass", reason = ""
        var trips: [[String: Any]] = []
        if aborted != nil {
            status = "not run"
            reason = "the run aborted earlier"
        } else if let why = c.blocked?(r) {
            status = "blocked"
            reason = why
        } else {
            while true {
                do {
                    try r.baseline(c.env)
                    try c.body(r)
                    if o.dryRun { status = "planned" } else if r.checks.isEmpty { status = "fail"; reason = "no checks ran" } else if r.checks.contains(where: { $0.ok != true }) { status = "fail" }
                    break
                } catch DriveError.human(let what) {
                    r.input.releaseAll()
                    Settings.apply(session.snapshot)
                    trips.append(["t_ns": nowNs(), "event": what])
                    r.record("guard-trip", ["event": what, "attempt": trips.count])
                    print("\(c.id)\tguard tripped (\(what)); settings restored, waiting for \(o.idleGate) s idle to retry")
                    guard trips.count < 20, waitIdle(o.idleGate, timeout: o.double("idle-timeout", 1800)) else {
                        aborted = what
                        status = "aborted"
                        reason = "guard tripped \(trips.count) times; last: \(what)"
                        break
                    }
                    r.checks = []
                    r.notes = []
                } catch {
                    r.input.releaseAll()
                    status = "fail"
                    reason = "\(error)"
                    if let e = error as? DriveError {
                        if case .setup = e { status = "blocked" }
                        if case .refused = e { status = "blocked" }
                        reason = e.description
                    }
                    break
                }
            }
        }
        let failed = r.checks.filter { $0.ok == false }.map(\.name)
        if reason.isEmpty, !failed.isEmpty { reason = failed.joined(separator: "; ") }
        let row: [String: Any] = [
            "id": c.id, "feature": c.feature, "title": c.title, "status": status, "reason": reason,
            "checks": r.checks.map { ["name": $0.name, "ok": $0.ok ?? NSNull(), "detail": $0.detail] as [String: Any] },
            "notes": r.notes, "guard_trips": trips, "state_log_lines": [from, r.mark()], "t_start_ns": start, "t_end_ns": nowNs(),
        ]
        try? json(row, pretty: true).write(to: out.appending(path: "cases/\(c.id).json"), atomically: true, encoding: .utf8)
        r.record("case-end", ["status": status, "reason": reason])
        rows.append(row)
        print("\(c.id)\t\(status)\t\(c.title)\(reason.isEmpty ? "" : "\t\(reason)")")
    }
    if aborted == nil, !o.dryRun {
        try? r.baseline(Env())
        try? r.restoreDockHost()
        try? r.restoreSpaces()
    }
    finish()
    Shots.finish()
    let summary: [String: Any] = [
        "app": session.app, "out": session.out, "dry_run": o.dryRun, "aborted": aborted ?? NSNull(), "guard": Guard.stats,
        "hosted_ci": hostedCI, "screenshots": r.screenshots ? (Shots.allowed ? "\(Shots.taken) captures in screens/" : "screen capture not granted") : "off",
        "cases": rows.map { ["id": $0["id"]!, "status": $0["status"]!, "reason": $0["reason"]!] },
        "settings_after": Settings.read().json, "snapshot": session.snapshot.json, "settings_match_snapshot": Settings.read() == session.snapshot,
    ]
    try? json(summary, pretty: true).write(to: out.appending(path: "summary.json"), atomically: true, encoding: .utf8)
    print("guard: \(json(Guard.stats))")
    print("evidence: \(session.out)")
    return aborted == nil ? 0 : 3
}

func observeCommand(_ o: Options) throws {
    let pid = Store.load()?.pid("target") ?? appURL(o).flatMap { Bundle(url: $0)?.bundleIdentifier }
        .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.processIdentifier } ?? 0
    func snapshot() -> [String: Any] {
        let front = World.frontmost()
        return [
            "t_ns": nowNs(),
            "frontmost": front.map { ["pid": $0.pid, "bundle": $0.bundle] as [String: Any] } ?? NSNull(),
            "focused": World.focused(),
            "target_pid": pid,
            "target_windows": World.windows(pid: pid).map(\.json),
            "spaces": Spaces.current(),
            "displays": World.displays().map { ["id": $0.id, "bounds": rect($0.bounds)] as [String: Any] },
            "dock": World.dock()?.json ?? NSNull(),
            "pointer": point(Input.pointer()),
        ]
    }
    guard let watch = o.flags["watch"].flatMap(Double.init) else {
        print(json(snapshot(), pretty: true))
        return
    }
    var last = ""
    let end = Date(timeIntervalSinceNow: watch)
    while Date() < end {
        var s = snapshot()
        s["t_ns"] = nil
        s["pointer"] = nil
        let key = json(s)
        if key != last {
            last = key
            s["t_ns"] = nowNs()
            print(json(s))
        }
        try pause(0.05)
    }
}

/// hd reorder: drags the icon in cell from of the process's open shelf onto cell to, for the bench, whose Release build
/// writes no state log. The shelf is the process's on-screen window 640 pt wide, and the cells use the cases' math.
func reorderCommand(_ o: Options) throws {
    guard let pid = o.flags["pid"].flatMap(Int32.init), let from = o.flags["from"].flatMap(Int.init), let to = o.flags["to"].flatMap(Int.init),
          from >= 0, to >= 0, from != to else { throw DriveError.usage("reorder --pid PID --from I --to J") }
    let input = try prepareInput(o)
    let wins = World.windows(pid: pid)
    guard let shelf = wins.first(where: { abs($0.bounds.width - Shelf.width) <= 1 && World.display(containing: CGPoint(x: $0.bounds.midX, y: $0.bounds.midY)) != nil }) else {
        throw DriveError.setup("pid \(pid) has no shelf window on screen; its windows: \(wins.map(\.json))")
    }
    let a = Shelf.cell(from, in: shelf.bounds), b = Shelf.cell(to, in: shelf.bounds)
    for p in [a, b] where World.topWindow(at: p)?.id != shelf.id {
        throw DriveError.refused("the press and the release go only to the shelf; at \(point(p)) the top window is \(World.topWindow(at: p)?.owner ?? "none")")
    }
    print(json(["shelf": shelf.json, "from": point(a), "to": point(b)]))
    try input.move(to: a)
    try input.mouseDown(at: a)
    try input.drag(to: CGPoint(x: a.x, y: a.y - 12), duration: 0.03)
    try input.drag(to: b, duration: 0.15)
    try input.hold(0.3)
    try input.mouseUp()
}

setvbuf(stdout, nil, _IOLBF, 0)
let argv = Array(CommandLine.arguments.dropFirst())
let command = argv.first ?? "help"
let options = Options(Array(argv.dropFirst()))
do {
    switch command {
    case "doctor":
        exit(doctor(options))
    case "launch":
        try Store.lock()
        guard let app = appURL(options) else { throw DriveError.usage("launch --app PATH") }
        do {
            let s = try Lifecycle.launch(app: app, out: outURL(options))
            print(json(["out": s.out, "state_log": s.stateLog, "started": s.started.map { ["pid": $0.pid, "role": $0.role, "bundle": $0.bundleID] }, "snapshot": s.snapshot.json], pretty: true))
        } catch {
            if let s = Store.load() { Lifecycle.cleanup(s, note: "launch failed: \(error)") }
            throw error
        }
    case "cleanup":
        try Store.lock()
        guard let s = Store.load() else {
            print("no open session")
            break
        }
        print(json(Lifecycle.cleanup(s, note: "hotbar-drive cleanup"), pretty: true))
    case "restore":
        guard let s = Store.load() else {
            print("no open session; nothing to restore")
            break
        }
        let changed = Settings.apply(s.snapshot)
        idle(1)
        print(json(["changed": changed, "snapshot": s.snapshot.json, "now": Settings.read().json, "match": Settings.read() == s.snapshot], pretty: true))
    case "wait-idle":
        let seconds = options.double("seconds", 10)
        let ok = waitIdle(seconds, timeout: options.double("timeout", 600))
        print(json(["idle_s": hidIdleSeconds(), "reached": ok]))
        exit(ok ? 0 : 1)
    case "key":
        guard let combo = options.positional.first else { throw DriveError.usage("key COMBO") }
        let input = try prepareInput(options)
        let n = options.int("repeat", 1), interval = options.double("interval", 0.6)
        var done = 0, trips = 0
        while done < n {
            do {
                try input.press(combo)
                done += 1
                if done < n { try pause(interval) }
            } catch DriveError.human(let what) {
                trips += 1
                print(json(["guard_trip": what, "presses_done": done, "waiting_for_idle_s": options.idleGate]))
                guard trips < 50, waitIdle(options.idleGate, timeout: options.double("idle-timeout", 1800)) else { throw DriveError.human(what) }
            }
        }
        print(json(["presses_done": done, "guard_trips": trips]))
        print("guard: \(json(Guard.stats))")
    case "type":
        guard let text = options.positional.first else { throw DriveError.usage("type TEXT") }
        try prepareInput(options).type(text)
        print("guard: \(json(Guard.stats))")
    case "click":
        guard options.positional.count == 2, let x = Double(options.positional[0]), let y = Double(options.positional[1]) else { throw DriveError.usage("click X Y") }
        let p = CGPoint(x: x, y: y)
        let input = try prepareInput(options)
        print(json(["window_under_point": World.topWindow(at: p).map { $0.json as Any } ?? "desktop"]))
        try input.click(at: p, count: options.has("double") ? 2 : 1)
        print("guard: \(json(Guard.stats))")
    case "click-dock":
        guard let app = appURL(options) else { throw DriveError.usage("click-dock --app PATH") }
        let input = try prepareInput(options)
        let c = try DockDriver.click(app, input: input)
        print(json(["clicked": point(c.point), "dock_list": rect(c.list), "edge": c.edge.rawValue, "host_display": c.host.map { Int($0.id) } ?? NSNull()]))
        print("guard: \(json(Guard.stats))")
    case "scroll":
        let gesture = options.flags["gesture"].flatMap(Int32.init), notches = options.flags["wheel"].flatMap(Int.init)
        guard (gesture == nil) != (notches == nil), notches != 0 else { throw DriveError.usage("scroll --gesture DY [--steps N] [--dx DX] [--interval S] | --wheel N [--interval S]") }
        let input = try prepareInput(options)
        print(json(["window_under_pointer": World.topWindow(at: Input.pointer()).map { $0.json as Any } ?? "desktop"]))
        if let gesture {
            try input.swipe(dy: gesture, dx: options.flags["dx"].flatMap(Int32.init) ?? 0, steps: options.int("steps", 12), interval: options.double("interval", 0.016))
        } else if let notches {
            try input.wheel(notches, interval: options.double("interval", 0.3))
        }
        print("guard: \(json(Guard.stats))")
    case "observe":
        try observeCommand(options)
    case "run":
        exit(try runCommand(options))
    case "cases":
        for c in cases { print("\(c.id)\t\(c.feature)\t\(c.title)") }
    case "fixture":
        guard let path = options.positional.first else { throw DriveError.usage("fixture PATH [--pages N]") }
        let count = options.int("pages", Fixture.defaultPages)
        guard count >= 1 else { throw DriveError.usage("fixture --pages N needs N >= 1") }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        try Fixture.write(Fixture.colored(Fixture.pages(count), ["tide", "fern", "ember", "original"]), to: url)
        print(json(["file": url.path, "pages": Fixture.read(url).map { ["id": $0.id, "title": $0.title, "apps": $0.items.map(\.path)] }], pretty: true))
    case "reorder":
        try reorderCommand(options)
        print("guard: \(json(Guard.stats))")
    case "idle":
        guard let pid = options.flags["pid"].flatMap(Int32.init) else { throw DriveError.usage("idle --pid N [--seconds S]") }
        let report = try Idle.measure(pid: pid, seconds: options.double("seconds", 300))
        print(json(report, pretty: true))
        exit(report["ok"] as? Bool == true ? 0 : 1)
    case "capture-stand-in":
        try CaptureStandIn.run(options)
    case "drop-stand-in":
        try DropStandIn.run(options)
    case "promise-stand-in":
        try PromiseStandIn.run(options)
    case "look-stand-in":
        try LookStandIn.run(options)
    case "installer-window":
        guard let path = options.positional.first else { throw DriveError.usage("installer-window PATH") }
        try Shots.installerWindow(to: path)
    case "installer-appearance":
        guard let label = options.positional.first else { throw DriveError.usage("installer-appearance Light|Dark") }
        try Shots.installerAppearance(label)
    case "screenshot":
        guard let path = options.positional.first else { throw DriveError.usage("screenshot PATH") }
        guard Shots.allowed else { throw DriveError.refused("screen capture is not granted to this process; nothing captured, nothing requested") }
        let base = URL(fileURLWithPath: path).standardizedFileURL
        print(json(["files": Shots.take(base.pathExtension == "png" ? base.deletingPathExtension() : base, wait: true)]))
    default:
        print(usage)
        exit(command == "help" || command == "--help" ? 0 : 2)
    }
} catch {
    FileHandle.standardError.write(Data("hotbar-drive: \(error)\n".utf8))
    exit(1)
}
