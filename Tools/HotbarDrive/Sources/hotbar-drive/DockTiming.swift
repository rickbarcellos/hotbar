import AppKit

/// One auto-hide of the real Dock, timed from the pointer leaving it in a single move. `start` is the first sample
/// whose frame moved and `end` the last change before it settled, both in seconds after the move was posted, read
/// from the Dock's AX list (`ax`) and from its CGWindowList windows (`cg`).
struct DockHide {
    var axStart: Double?
    var axEnd: Double?
    var cgStart: Double?
    var cgEnd: Double?
    var samples = 0
    var period = 0.0

    var start: Double? { axStart ?? cgStart }
    var json: [String: Any] {
        ["ax_start_s": axStart ?? NSNull(), "ax_end_s": axEnd ?? NSNull(), "cg_start_s": cgStart ?? NSNull(), "cg_end_s": cgEnd ?? NSNull(),
         "samples": samples, "mean_period_ms": period * 1000]
    }
}

/// The Dock's `autohide-delay` and `autohide-time-modifier`, nil for unset (the macOS default).
struct DockTiming: Equatable {
    var delay: Double?
    var modifier: Double?

    static let unset = DockTiming()
    var label: String { "delay \(delay.map { "\($0)" } ?? "unset"), modifier \(modifier.map { "\($0)" } ?? "unset")" }

    static func read() -> DockTiming {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        func value(_ key: String) -> Double? { (CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) as? NSNumber)?.doubleValue }
        return DockTiming(delay: value("autohide-delay"), modifier: value("autohide-time-modifier"))
    }
}

extension Run {
    /// Writes the two keys (deleting unset ones) and restarts the Dock, as `defaults write` plus `killall Dock` does,
    /// then waits for its list to come back.
    func setDockTiming(_ t: DockTiming) throws {
        guard !dry else { return record("would-set-dock-timing", ["timing": t.label]) }
        for (key, value) in [("autohide-delay", t.delay), ("autohide-time-modifier", t.modifier)] {
            if let value {
                _ = shell("/usr/bin/defaults", ["write", "com.apple.dock", key, "-float", "\(value)"])
            } else {
                _ = shell("/usr/bin/defaults", ["delete", "com.apple.dock", key])
            }
        }
        try restartDock()
        record("dock-timing", ["timing": t.label, "read_back": DockTiming.read().label])
    }

    private func restartDock() throws {
        let old = World.dockPID
        _ = shell("/usr/bin/killall", ["Dock"])
        guard try waitUntil(8, { World.dockPID != nil && World.dockPID != old && World.dock() != nil }) else {
            throw DriveError.setup("the Dock didn't come back after killall")
        }
        try pause(1.5)
    }

    /// Runs body with Hotbar kept in the Dock, as Options › Keep in Dock does, so its icon stays after a quit. Then puts
    /// the Dock's own list back.
    func keptInDock(_ body: () throws -> Void) throws {
        guard !dry else { return try body() }
        let domain = "com.apple.dock" as CFString, key = "persistent-apps" as CFString
        CFPreferencesAppSynchronize(domain)
        let before = CFPreferencesCopyAppValue(key, domain)
        func set(_ list: CFPropertyList?) throws {
            CFPreferencesSetAppValue(key, list, domain)
            CFPreferencesAppSynchronize(domain)
            try restartDock()
        }
        let tile: [String: Any] = ["tile-type": "file-tile", "tile-data": ["file-data": ["_CFURLString": s.appURL.absoluteString, "_CFURLStringType": 15]]]
        defer { try? set(before) }
        try set(((before as? [Any] ?? []) + [tile]) as CFArray)
        record("kept-in-dock", ["item": World.dockItem(s.appURL).map { rect($0.frame) } ?? []])
        try body()
    }

    /// Reveals the auto-hiding bottom Dock, rests the pointer on its icons, leaves in one move to the display's middle,
    /// and samples the Dock's frame until it has settled for 0.5 s (at most 6 s).
    func measureDockHide(_ label: String) throws -> DockHide? {
        guard !dry else { record("would-measure-dock-hide", ["label": label]); return nil }
        guard let d = World.dock(), let host = d.host ?? builtin, d.edge == .bottom, let pid = World.dockPID else {
            throw DriveError.setup("the Dock hide measurement needs a bottom Dock on a display")
        }
        let b = host.bounds
        try input.move(to: CGPoint(x: b.midX, y: b.maxY - 1), duration: 0.3)
        guard try waitUntil(4, { World.dock()?.revealed == true }) else { throw DriveError.setup("the auto-hidden Dock didn't reveal") }
        try pause(0.8)
        guard let shown = World.dock()?.list else { throw DriveError.setup("no Dock list") }
        try input.move(to: CGPoint(x: shown.midX, y: shown.midY), duration: 0.1)
        try pause(0.6)
        let app = AXUIElementCreateApplication(pid)
        guard let list = AX.children(app).first(where: { AX.role($0) == "AXList" }) else { throw DriveError.setup("no Dock AX list") }
        let displays = World.displays()
        func cgFrames() -> [CGRect] {
            World.windows(pid: pid).filter { !World.isOverlay($0, displays) }.map(\.bounds).sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
        }
        let axBefore = AX.frame(list)
        let cgBefore = cgFrames()
        let t0 = nowNs()
        try input.move(to: CGPoint(x: b.midX, y: b.midY), duration: 0)
        var hide = DockHide()
        var axLast = axBefore, cgLast = cgBefore
        var lastChange = t0
        var trace: [[Any]] = []
        while true {
            let now = nowNs()
            let s = Double(now - t0) / 1e9
            let ax = AX.frame(list), cg = cgFrames()
            hide.samples += 1
            if ax != axLast {
                if hide.axStart == nil { hide.axStart = s }
                hide.axEnd = s
                axLast = ax
                lastChange = now
            }
            if cg != cgLast {
                if hide.cgStart == nil { hide.cgStart = s }
                hide.cgEnd = s
                cgLast = cg
                lastChange = now
            }
            if trace.count < 400 { trace.append([s, ax.map { Double($0.minY) } ?? -1, cg.first.map { Double($0.minY) } ?? -1]) }
            let moved = hide.axStart != nil || hide.cgStart != nil
            if moved, Double(now - lastChange) / 1e9 > 0.5 { break }
            if s > 6 { break }
            usleep(1000)
        }
        hide.period = hide.samples > 0 ? Double(nowNs() - t0) / 1e9 / Double(hide.samples) : 0
        record("dock-hide", ["label": label, "timing": DockTiming.read().label, "hide": hide.json, "ax_before": axBefore.map(rect) ?? [],
                             "cg_before": cgBefore.map(rect), "trace_s_axY_cgY": trace])
        try parkPointer()
        try pause(0.5)
        return hide
    }

    /// Three hides at the current timing; the median start and end of each reading.
    func measureDockHides(_ label: String, trials: Int = 3) throws -> DockHide? {
        let all = try (0..<trials).compactMap { try measureDockHide("\(label) #\($0 + 1)") }
        guard !all.isEmpty else { return nil }
        func median(_ xs: [Double?]) -> Double? {
            let v = xs.compactMap { $0 }.sorted()
            return v.isEmpty ? nil : v[v.count / 2]
        }
        return DockHide(axStart: median(all.map(\.axStart)), axEnd: median(all.map(\.axEnd)), cgStart: median(all.map(\.cgStart)),
                        cgEnd: median(all.map(\.cgEnd)), samples: all.map(\.samples).reduce(0, +), period: all.map(\.period).reduce(0, +) / Double(all.count))
    }
}
