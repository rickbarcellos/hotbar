import AppKit
import ApplicationServices
import Synchronization

nonisolated private final class DockTrace: Sendable {
    let stop = Mutex(false)
    let rows = Mutex<[[Double]]>([])

    func start(pid: Int32, path: String) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let app = AXUIElementCreateApplication(pid)
            guard let list = AX.children(app).first(where: { AX.role($0) == "AXList" }) else { return }
            let tile = AX.children(list).first { (AX.get($0, kAXURLAttribute) as URL?)?.standardizedFileURL.path == path }
            while !stop.withLock({ $0 }) {
                let t = Double(nowNs())
                let p = CGEvent(source: nil)?.location ?? .zero
                let f = AX.frame(list)
                let icon = tile.flatMap { AX.frame($0) }
                let shape: [CGFloat] = [p.x, p.y, f?.minY ?? -1, f?.height ?? -1, icon?.width ?? -1, icon?.minY ?? -1]
                let sample = [t] + shape.map { Double($0) } + [Double(nowNs())]
                rows.withLock { $0.append(sample) }
                usleep(10_000)
            }
        }
    }

    func finish() -> [[Double]] {
        stop.withLock { $0 = true }
        return rows.withLock { $0 }
    }
}

private struct HoverTrial {
    let r: Run
    let dir: URL
    let app: URL
    let pid: Int32
    let mode: String
    let path: String
    let magnify: Bool
    let action: String

    var name: String { "\(magnify ? "zoom" : "rest")_\(mode)_\(path)_\(action)" }
    var display: CGRect { CGDisplayBounds(CGMainDisplayID()) }
    var gridWindow: Win? {
        World.windows(pid: pid).first { $0.bounds.width >= 600 && $0.bounds.height >= 180 && $0.alpha > 0.01 }
    }

    func hostGrid(since up: UInt64) -> CGRect? {
        guard let data = try? Data(contentsOf: dir.appending(path: "host.jsonl")) else { return nil }
        for line in data.split(separator: 10).reversed() {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let t = event["t"] as? UInt64, t > up, event["visible"] as? Bool == true,
                  let f = event["grid"] as? [Double], f.count == 4 else { continue }
            return CGRect(x: f[0], y: f[1], width: f[2], height: f[3])
        }
        return nil
    }

    func snapshot(_ phase: String, x: CGFloat, capture: Bool = false) {
        let dock = World.dock()
        let p = Input.pointer()
        let grid = gridWindow
        let top = World.topWindow(at: p)
        let item = dock?.items.first { $0.url?.standardizedFileURL.path == app.standardizedFileURL.path }
        var info: [String: Any] = ["trial": name, "phase": phase, "pointer": point(p), "overHost": top?.pid == pid,
                                   "list": dock.map { rect($0.list) } ?? [], "tile": item.map { rect($0.frame) } ?? [],
                                   "shelf": grid.map { rect($0.bounds) } ?? [], "text": r.textEditBounds().map(rect) ?? [],
                                   "desktop": NSScreen.screens.first.map { rect($0.visibleFrame) } ?? []]
        let front = World.frontmost()?.pid
        let focus = World.focusedPID()
        info["stockActive"] = front == r.targetPID
        info["calculatorActive"] = World.frontmost()?.bundle == "com.apple.calculator"
        info["emptyDocument"] = r.text().isEmpty
        for (key, owner) in [("front", front), ("focus", focus)] {
            info[key] = owner == r.textPID ? "editor" : owner == pid ? "host" : owner == World.dockPID ? "dock" : "other"
        }
        r.record("hover", info)
        if capture {
            let crop = CGRect(x: max(0, min(x - 575, display.width - 1000)), y: display.height - 720, width: 1000, height: 720)
            let file = dir.appending(path: "\(name)_\(phase).png")
            let saved = Shots.capture(crop, to: file) != nil
            r.record("crop", ["trial": name, "phase": phase, "rect": rect(crop), "pointer": point(Input.pointer()), "saved": saved])
        }
    }

    func target() throws -> CGPoint {
        guard let item = World.dockItem(app) else { throw DriveError.setup("missing fixture tile") }
        let edge = CGPoint(x: item.frame.midX, y: display.maxY - 1)
        try r.input.move(to: edge, duration: 0.03)
        try r.input.push(dx: 0, dy: 4, times: 4)
        guard try waitUntil(3, { World.dock()?.revealed == true }) else { throw DriveError.setup("Dock not revealed") }
        try pause(0.35)
        for _ in 0..<8 {
            guard let dock = World.dock(), let icon = World.dockItem(app) else { break }
            let p = CGPoint(x: icon.frame.midX, y: dock.list.midY)
            try r.input.move(to: p, duration: 0.02)
            try pause(0.16)
            guard let current = World.dockItem(app), current.frame.contains(p), abs(current.frame.midX - p.x) < 5 else { continue }
            let top = World.topWindow(at: p)
            guard dock.revealed, dock.list.contains(p), top == nil || top?.pid == World.dockPID || (top?.layer ?? 0) < 20 else { break }
            return p
        }
        throw DriveError.refused("the fixture tile did not settle under the pointer")
    }

    func run() throws {
        try mode.write(to: dir.appending(path: "mode"), atomically: true, encoding: .utf8)
        guard let dockPID = World.dockPID, Settings.read().autohide, Settings.read().magnification == magnify else {
            throw DriveError.setup("Dock fixture not ready")
        }
        try r.input.move(to: CGPoint(x: 250, y: 260), duration: 0)
        try pause(0.45)
        if World.frontmost()?.pid != r.textPID {
            try r.clickTextEdit(avoiding: gridWindow?.bounds)
            try pause(0.25)
        }
        snapshot("hidden", x: 0)
        let p = try target()
        try pause(0.35)
        snapshot("tile", x: p.x)
        let trace = DockTrace()
        trace.start(pid: dockPID, path: app.standardizedFileURL.path)
        var times: [String: UInt64] = [:]
        defer { r.record("hover-trace", ["trial": name, "times": times, "samples": trace.finish()]) }
        var hover = CGPoint(x: p.x, y: display.maxY - 240)
        let context = mode == "dock"
        if context {
            try r.input.otherClick(at: p, button: .right, glide: false)
            try pause(0.55)
            let candidates = World.windows(pid: dockPID).filter { $0.bounds.width < 600 && $0.bounds.height > 80 && $0.bounds.maxY <= display.maxY - 20 }
            r.record("context-windows", ["trial": name, "bounds": candidates.map { rect($0.bounds) }])
            if let f = candidates.first?.bounds { hover = CGPoint(x: f.midX, y: f.minY + 24) }
        } else {
            try r.input.mouseDown(at: p)
            try pause(0.065)
            times["up"] = nowNs()
            try r.input.mouseUp()
            times["posted"] = nowNs()
            if path == "slow" { try pause(0.45) }
        }
        times["move"] = nowNs()
        if path == "slow" || path == "quick" || path == "glide" {
            let steps = path == "slow" ? 24 : path == "glide" ? 10 : 4
            for i in 1...steps {
                let t = CGFloat(i) / CGFloat(steps)
                try r.input.move(to: CGPoint(x: p.x + t * (hover.x - p.x), y: p.y + t * (hover.y - p.y)), duration: 0)
                if path == "slow" { try pause(0.018) }
            }
        } else {
            try r.input.move(to: hover, duration: 0)
        }
        times["arrive"] = nowNs()
        try pause(1.3)
        snapshot("hover", x: p.x, capture: true)
        times["action"] = nowNs()
        let inside = gridWindow?.bounds.contains(Input.pointer()) == true && World.topWindow(at: Input.pointer())?.pid == pid
        if inside, action == "leave" {
            try r.input.move(to: CGPoint(x: 240, y: 260), duration: 0.05)
            try pause(0.8)
            snapshot("exit", x: p.x, capture: true)
        }
        if inside, action == "keys", World.frontmost()?.pid == pid, World.focusedPID() == pid {
            try r.input.wheel(-1, interval: 0.25)
            try pause(0.55)
            snapshot("wheel", x: p.x, capture: true)
            if gridWindow != nil, World.focusedPID() == pid {
                try r.input.press("c")
                try pause(0.4)
                snapshot("typed", x: p.x, capture: true)
            }
        }
        if inside, action == "right" {
            try r.input.otherClick(at: Input.pointer(), button: .right, glide: false)
            try pause(0.65)
            snapshot("context", x: p.x, capture: true)
            if World.frontmost()?.pid == pid {
                try r.input.press("esc")
                try pause(0.65)
                snapshot("afterContext", x: p.x, capture: true)
            }
        }
        if inside, action == "click", let up = times["up"], let frame = hostGrid(since: up),
           let index = r.calculatorIndex, index == Fixture.calculatorCell {
            let calculator = Shelf.cell(index, in: frame)
            try r.input.move(to: calculator, duration: 0.06)
            try pause(0.7)
            if World.topWindow(at: calculator)?.pid == pid, gridWindow?.bounds.contains(calculator) == true {
                try r.launching(["com.apple.calculator"]) {
                    try r.input.mouseDown(at: calculator)
                    try pause(0.16)
                    snapshot("pressed", x: p.x, capture: true)
                    try r.input.mouseUp()
                    _ = try waitUntil(4) { World.frontmost()?.bundle == "com.apple.calculator" }
                    try pause(0.6)
                    snapshot("launched", x: p.x, capture: true)
                }
            }
        }
        if inside, action == "neighbor", let neighbor = World.dockItem(r.s.appURL), let dock = World.dock() {
            let dest = CGPoint(x: neighbor.frame.midX, y: dock.list.midY)
            try r.input.move(to: dest, duration: 0.09)
            try pause(0.45)
            snapshot("neighbor", x: p.x, capture: true)
            let top = World.topWindow(at: dest)
            if World.dockItem(r.s.appURL)?.frame.contains(dest) == true, World.dock()?.revealed == true,
               World.dock()?.list.contains(dest) == true, top == nil || top?.pid == dockPID || (top?.layer ?? 0) < 20 {
                let m = r.mark()
                try r.input.click(at: dest, glide: false)
                try pause(0.7)
                snapshot("neighborClick", x: p.x, capture: true)
                r.record("neighbor-result", ["trial": name, "stockShow": r.log.events().dropFirst(m).contains { $0.event == "show" }])
                if World.frontmost()?.pid == r.targetPID, r.last?.panelKey == true { try r.input.press("esc") }
            } else {
                r.note("\(name) adjacent icon moved or covered, no click")
            }
            try r.input.move(to: CGPoint(x: 230, y: 240), duration: 0.04)
        }
        if inside, action == "quit" || action == "force", let host = NSRunningApplication(processIdentifier: pid),
           host.bundleIdentifier == "app.hotbar.test.hover" {
            let requested = action == "quit" ? host.terminate() : host.forceTerminate()
            let gone = try waitUntil(3) { !World.alive(pid) }
            r.record("quit-result", ["trial": name, "requested": requested, "gone": gone])
            try pause(1.2)
            snapshot("quit", x: p.x, capture: true)
            if gone {
                try r.input.move(to: CGPoint(x: 200, y: 260), duration: 0.04)
                try pause(0.65)
                snapshot("moved", x: p.x, capture: true)
            }
        }
        if context {
            try r.input.press("esc")
        } else {
            for _ in 0..<3 {
                guard gridWindow != nil, World.frontmost()?.pid == pid else { break }
                try r.input.press("esc")
                try pause(0.3)
            }
        }
        try pause(0.6)
        snapshot("released", x: p.x, capture: mode == "menu" && path == "slow")
        if gridWindow != nil { try r.clickTextEdit(avoiding: gridWindow?.bounds) }
        r.note("\(name) pointer inside host window = \(inside)")
    }
}

let dockHover = Case("Q1", "dock", "Compare panel, custom menu, popover and Dock menu on the hosted fixture",
                     env: Env(autohide: true, orientation: .bottom, magnification: false)) { r in
    guard hostedCI, !r.dry else { return }
    let dir = URL(fileURLWithPath: r.s.out).appending(path: "hover")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let build = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
    let result = shell("/bin/bash", ["Tools/DockHover/build.sh", build.path])
    if result.status != 0 {
        for line in result.out.split(separator: "\n").filter({ $0.contains("error:") }).prefix(10) {
            r.note(String(line.suffix(260)))
        }
        r.check("custom host built", false)
        return
    }
    let app = build.appending(path: "build/Build/Products/Debug/Hotbar.app")
    func startHost() throws -> Int32 {
        let launch = shell("/usr/bin/open", ["-g", "-n", "--env", "HOVER_FIXTURE=\(dir.path)", "--env", "HOTBAR_LIBRARY=\(r.s.fixtureURL.path)", app.path])
        func instance() -> NSRunningApplication? {
            NSRunningApplication.runningApplications(withBundleIdentifier: "app.hotbar.test.hover").first
        }
        guard launch.status == 0, try waitUntil(8, { instance() != nil }), let host = instance() else {
            throw DriveError.setup("test host launch failed")
        }
        let pid = host.processIdentifier
        guard try waitUntil(8, { World.dockItem(app) != nil }) else {
            if World.alive(pid) { _ = Lifecycle.terminate(pid) }
            throw DriveError.setup("no Dock tile for the test host")
        }
        try pause(1)
        return pid
    }
    var pid = try startHost()
    defer { if World.alive(pid) { _ = Lifecycle.terminate(pid) } }
    r.record("hover-config", ["timing": DockTiming.read().label, "settings": Settings.read().json])
    if let w = World.mainWindow(pid: r.textPID) {
        var pos = CGPoint(x: 40, y: 60)
        var size = CGSize(width: 500, height: CGDisplayBounds(CGMainDisplayID()).height - 70)
        if let p = AXValueCreate(.cgPoint, &pos) { AX.set(w, kAXPositionAttribute, p) }
        if let s = AXValueCreate(.cgSize, &size) { AX.set(w, kAXSizeAttribute, s) }
    }
    for magnify in [false, true] {
        if magnify { try r.baseline(Env(autohide: true, orientation: .bottom, magnification: true)) }
        var trials = [
            ("stock", "slow", "esc"), ("menu", "slow", "esc"), ("menu", "glide", "esc"), ("menu", "quick", "esc"), ("menu", "fast", "esc"),
            ("entry", "slow", "esc"), ("clear", "slow", "esc"), ("unwind", "slow", "esc"),
            ("menu", "slow", "keys"), ("leave", "slow", "leave"), ("menu", "slow", "click"),
            ("menu", "slow", "neighbor"), ("menu", "slow", "right")
        ]
        if !magnify { trials.append(("panel", "slow", "keys")) }
        trials.append(("menu", "slow", magnify ? "force" : "quit"))
        let before = Settings.read()
        let prefs = shell("/usr/bin/defaults", ["export", "com.apple.dock", "-"])
        for (mode, path, action) in trials {
            if !World.alive(pid) { pid = try startHost() }
            let fixture = mode != "stock"
            let trial = HoverTrial(r: r, dir: dir, app: fixture ? app : r.s.appURL, pid: fixture ? pid : r.targetPID,
                                   mode: mode, path: path, magnify: magnify, action: action)
            do {
                try trial.run()
            } catch DriveError.refused(let s) {
                r.note("\(trial.name) refused: \(s)")
            } catch DriveError.setup(let s) {
                r.note("\(trial.name) not measured: \(s)")
            }
        }
        let after = shell("/usr/bin/defaults", ["export", "com.apple.dock", "-"])
        r.record("prefs", ["magnified": magnify, "read": prefs.status == 0 && after.status == 0, "equal": prefs.out == after.out])
        r.check("Dock settings unchanged during \(magnify ? "magnified" : "normal") trials", Settings.read() == before)
    }
}
