import AppKit
import ApplicationServices
import CoreMedia
import ScreenCaptureKit
import Synchronization

private let probeModePath = "/tmp/hotbar_dock_probe_mode"
private let probeLogPath = "/tmp/hotbar_dock_probe.jsonl"
private let probeAway = CGPoint(x: 200, y: 80)

private struct DockSampleResult {
    var axStartS: Double?
    var axEndS: Double?
    var startMinY: Double
    var endMinY: Double
    var maxDeltaY: Double
    var revealedAtEnd: Bool
    var samples: Int
    var periodMs: Double
    var trace: [[Double]]

    var stayedUp: Bool { maxDeltaY <= 2.0 && revealedAtEnd }

    var json: [String: Any] {
        [
            "ax_start_s": axStartS ?? NSNull(),
            "ax_end_s": axEndS ?? NSNull(),
            "start_min_y": (startMinY * 10).rounded() / 10,
            "end_min_y": (endMinY * 10).rounded() / 10,
            "max_delta_y": (maxDeltaY * 10).rounded() / 10,
            "revealed_at_end": revealedAtEnd,
            "stayed_up": stayedUp,
            "samples": samples,
            "mean_period_ms": (periodMs * 100).rounded() / 100,
            "trace_s_minY": trace,
        ]
    }
}

private func dockAXList() -> AXUIElement? {
    guard let pid = World.dockPID else { return nil }
    let app = AXUIElementCreateApplication(pid)
    return AX.children(app).first { AX.role($0) == "AXList" }
}

private func sampleDockList(_ list: AXUIElement, seconds: Double, baseline: CGRect) -> DockSampleResult {
    let t0 = nowNs()
    var last = baseline
    var firstMove: Double?
    var lastMove: Double?
    var maxDelta = 0.0
    var samples = 0
    var trace: [[Double]] = []
    while true {
        let now = nowNs()
        let s = Double(now - t0) / 1e9
        if let f = AX.frame(list) {
            samples += 1
            let dy = abs(Double(f.minY - baseline.minY))
            if dy > maxDelta { maxDelta = dy }
            if dy > 1.0 && firstMove == nil { firstMove = s }
            if abs(Double(f.minY - last.minY)) > 0.5 {
                lastMove = s
                last = f
            }
            if trace.count < 300 {
                trace.append([(s * 1000).rounded() / 1000, (Double(f.minY) * 10).rounded() / 10])
            }
        }
        if s >= seconds { break }
        usleep(2000)
    }
    let elapsed = Double(nowNs() - t0) / 1e9
    let revealed = World.dock()?.revealed ?? false
    return DockSampleResult(
        axStartS: firstMove,
        axEndS: lastMove,
        startMinY: Double(baseline.minY),
        endMinY: Double(last.minY),
        maxDeltaY: maxDelta,
        revealedAtEnd: revealed,
        samples: samples,
        periodMs: samples > 0 ? elapsed * 1000 / Double(samples) : 0,
        trace: trace
    )
}

private func readDockPrefsSnapshot() -> (bytes: Data, tilesize: String, autohide: String, largesize: String) {
    let plist = shell("/usr/bin/defaults", ["export", "com.apple.dock", "-"]).out
    let ts = shell("/usr/bin/defaults", ["read", "com.apple.dock", "tilesize"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
    let ah = shell("/usr/bin/defaults", ["read", "com.apple.dock", "autohide"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
    let ls = shell("/usr/bin/defaults", ["read", "com.apple.dock", "largesize"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
    return (Data(plist.utf8), ts, ah, ls)
}

private func axAttributeNames(_ el: AXUIElement) -> [String] {
    var names: CFArray?
    guard AXUIElementCopyAttributeNames(el, &names) == .success else { return [] }
    return names as? [String] ?? []
}

private func axSettable(_ el: AXUIElement, _ attr: String) -> Bool {
    var ok = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(el, attr as CFString, &ok) == .success && ok.boolValue
}

private func stretchTextEditToBottom(_ r: Run) {
    guard !r.dry, let win = World.mainWindow(pid: r.textPID), let d = World.displays().first else { return }
    var pos = CGPoint(x: d.bounds.minX + 40, y: d.bounds.minY + 60)
    var size = CGSize(width: 500, height: d.bounds.height - 70)
    if let p = AXValueCreate(.cgPoint, &pos) { AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, p) }
    if let s = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, s) }
}

private func waitForDockHidden(_ timeout: Double = 3.0) throws {
    _ = try waitUntil(timeout) { World.dock()?.revealed == false }
}

private func writeProbeMode(_ mode: String?) {
    if let mode {
        try? mode.write(toFile: probeModePath, atomically: true, encoding: .utf8)
    } else {
        try? FileManager.default.removeItem(atPath: probeModePath)
    }
}

private let dockUpProbe = Case(
    "P1", "spike",
    "Probes every candidate mechanism to hold an auto-hiding Dock up while the shelf is open (Part A)",
    env: Env(autohide: true, orientation: .bottom, magnification: false)
) { r in
    guard !r.dry else { return }
    try? FileManager.default.removeItem(atPath: probeLogPath)
    writeProbeMode(nil)
    defer { writeProbeMode(nil) }

    stretchTextEditToBottom(r)
    try pause(0.3)

    let modes = [
        "baseline",
        "appkit_presentation",
        "appkit_level_dock",
        "appkit_level_screensaver",
        "hitoolbox_menu",
        "hitoolbox_menu_nopid",
        "coredock_tilesize",
        "coredock_magsize",
        "coredock_drag_window",
        "dock_drag_notif",
        "skylight_dock_rect",
        "user_attention",
    ]

    var winners: [String] = []

    for mode in modes {
        try r.input.move(to: probeAway, duration: 0.05)
        try waitForDockHidden(3.0)
        try pause(0.3)

        let prefsBefore = readDockPrefsSnapshot()
        let teBefore = r.textEditBounds()
        let visBefore = NSScreen.screens.first?.visibleFrame ?? .zero

        writeProbeMode(mode)
        let m = r.mark()
        let click = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        try pause(0.08)

        guard let list = dockAXList(), let axBefore = AX.frame(list) else {
            r.note("mode \(mode): missing Dock AXList after clickDock")
            try r.close()
            continue
        }

        let shelfTarget = e.map { CGPoint(x: $0.cg.midX, y: $0.cg.midY) } ?? CGPoint(x: click.point.x, y: click.point.y - 220)
        try r.input.move(to: shelfTarget, duration: 0.08)
        let hold = sampleDockList(list, seconds: 1.5, baseline: axBefore)

        let teDuring = r.textEditBounds()
        let visDuring = NSScreen.screens.first?.visibleFrame ?? .zero
        let reflowed = (teBefore != teDuring) || (visBefore != visDuring)

        if hold.stayedUp {
            winners.append(mode)
            r.observe("held_\(mode)")
        }

        // Dismiss via Esc and verify Dock hides normally
        let mHide = r.mark()
        try r.esc()
        _ = try r.expectHide("esc", since: mHide)
        let afterClose = sampleDockList(list, seconds: 1.5, baseline: axBefore)
        let prefsAfter = readDockPrefsSnapshot()
        let teAfter = r.textEditBounds()
        let visAfter = NSScreen.screens.first?.visibleFrame ?? .zero

        let summary: [String: Any] = [
            "mode": mode,
            "hold": hold.json,
            "after_close": afterClose.json,
            "reflowed_during": reflowed,
            "te_before": teBefore.map(rect) ?? [],
            "te_during": teDuring.map(rect) ?? [],
            "te_after": teAfter.map(rect) ?? [],
            "vis_before": rect(visBefore),
            "vis_during": rect(visDuring),
            "vis_after": rect(visAfter),
            "prefs_bytes_changed": prefsBefore.bytes != prefsAfter.bytes,
            "tilesize_before": prefsBefore.tilesize,
            "tilesize_after": prefsAfter.tilesize,
            "largesize_before": prefsBefore.largesize,
            "largesize_after": prefsAfter.largesize,
            "autohide_after": prefsAfter.autohide,
        ]
        r.record("dock-up-candidate", summary)
        r.note("P1[\(mode)]: stayedUp=\(hold.stayedUp) (axStart=\(hold.axStartS.map { String(format: "%.3fs", $0) } ?? "nil"), maxDY=\(String(format: "%.1f", hold.maxDeltaY))) | afterCloseHid=\(!afterClose.revealedAtEnd) (axStart=\(afterClose.axStartS.map { String(format: "%.3fs", $0) } ?? "nil")) | reflow=\(reflowed) | prefsChanged=\(prefsBefore.bytes != prefsAfter.bytes) (ts: \(prefsBefore.tilesize)->\(prefsAfter.tilesize))")

        // Side-effect checks for any mode that actually held the Dock up!
        if hold.stayedUp {
            // (a) Click Hotbar's Dock icon while held up: does Dock still accept clicks & close shelf?
            try r.input.move(to: probeAway, duration: 0.05)
            try waitForDockHidden(3.0)
            let m2 = r.mark()
            let c2 = try r.clickDock()
            let e2 = try r.expectShow("dock", since: m2)
            try pause(0.08)
            let target2 = e2.map { CGPoint(x: $0.cg.midX, y: $0.cg.midY) } ?? shelfTarget
            try r.input.move(to: target2, duration: 0.08)
            try pause(0.5)
            let stillUpBeforeDockClick = World.dock()?.revealed ?? false
            let mDockClick = r.mark()
            try r.input.move(to: c2.point, duration: 0.08)
            try pause(0.08)
            try r.input.click(at: c2.point, glide: false)
            let dockClickHide = try r.next("hide", since: mDockClick, timeout: 1.5)
            try r.input.move(to: probeAway, duration: 0.08)
            try pause(1.0)
            let hidAfterDockClick = !(World.dock()?.revealed ?? true)

            // (b) Open Hotbar's own page menu while held up, then press Esc to close the menu (shelf stays open!)
            var dockAfterOwnMenu: Bool? = nil
            if let list2 = dockAXList() {
                try waitForDockHidden(3.0)
                let m3 = r.mark()
                _ = try r.clickDock()
                let e3 = try r.expectShow("dock", since: m3)
                try pause(0.08)
                if let e3 {
                    let titlePt = CGPoint(x: e3.cg.minX + 64, y: e3.cg.minY + 28)
                    try r.input.move(to: titlePt, duration: 0.08)
                    try pause(0.3)
                    let mMenu = r.mark()
                    try r.input.click(at: titlePt, glide: false)
                    _ = try r.next("menu_opened", since: mMenu, timeout: 1.0)
                    try pause(0.2)
                    try r.esc() // closes NSMenu
                    _ = try r.next("menu_closed", since: mMenu, timeout: 1.0)
                    let axBase = AX.frame(list2) ?? axBefore
                    let afterMenu = sampleDockList(list2, seconds: 1.0, baseline: axBase)
                    dockAfterOwnMenu = afterMenu.stayedUp
                }
                try r.close()
                try r.input.move(to: probeAway, duration: 0.05)
                try waitForDockHidden(3.0)
            }

            // (c) Open via hotkey while Dock is hidden: does Dock stay hidden?
            let mHk = r.mark()
            try r.shortcut()
            _ = try r.expectShow("hotkey", since: mHk)
            try pause(0.6)
            let dockStayedHiddenOnHotkey = !(World.dock()?.revealed ?? true)
            try r.close()

            let fx: [String: Any] = [
                "mode": mode,
                "still_up_before_dock_click": stillUpBeforeDockClick,
                "dock_click_closed_shelf": dockClickHide != nil,
                "dock_click_hide_reason": dockClickHide?.reason ?? NSNull(),
                "hid_after_dock_click": hidAfterDockClick,
                "dock_stayed_up_after_own_menu_closed": dockAfterOwnMenu ?? NSNull(),
                "dock_stayed_hidden_on_hotkey": dockStayedHiddenOnHotkey,
            ]
            r.record("dock-up-side-effects", fx)
            r.note("P1[\(mode) side-effects]: dockClickClosed=\(dockClickHide != nil) (\(dockClickHide?.reason ?? "nil")), hidAfterDockClick=\(hidAfterDockClick), stayedUpAfterOwnMenu=\(dockAfterOwnMenu.map(String.init) ?? "nil"), hiddenOnHotkey=\(dockStayedHiddenOnHotkey)")
        }
    }

    // Test user_attention when Hotbar is INACTIVE (hotkey open while Dock is revealed via edge hover)
    writeProbeMode("user_attention_any")
    try r.input.move(to: probeAway, duration: 0.05)
    try waitForDockHidden(3.0)
    if let d = World.dock(), let host = d.host {
        let b = host.bounds
        try r.input.move(to: CGPoint(x: b.midX, y: b.maxY - 1), duration: 0.15)
        try r.input.push(dx: 0, dy: 4)
        _ = try waitUntil(3) { World.dock()?.revealed == true }
        try pause(0.3)
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        try pause(0.08)
        if let list = dockAXList(), let axBefore = AX.frame(list) {
            try r.input.move(to: e.map { CGPoint(x: $0.cg.midX, y: $0.cg.midY) } ?? probeAway, duration: 0.08)
            let hold = sampleDockList(list, seconds: 1.5, baseline: axBefore)
            r.record("dock-up-candidate", ["mode": "user_attention_inactive", "hold": hold.json])
            r.note("P1[user_attention_inactive]: stayedUp=\(hold.stayedUp) (axStart=\(hold.axStartS.map { String(format: "%.3fs", $0) } ?? "nil"), maxDY=\(String(format: "%.1f", hold.maxDeltaY)))")
        }
        try r.close()
    }
    writeProbeMode(nil)

    // AX Inspection & AX action probes on Dock
    if let pid = World.dockPID {
        let dockApp = AXUIElementCreateApplication(pid)
        let list = AX.children(dockApp).first { AX.role($0) == "AXList" }
        let hotbarItem = list.flatMap { AX.children($0).first { (AX.get($0, kAXTitleAttribute) as String?)?.contains("Hotbar") == true } }
        var axDump: [String: Any] = [
            "app_attrs": axAttributeNames(dockApp),
            "app_actions": AX.actions(dockApp),
        ]
        if let list {
            axDump["list_attrs"] = axAttributeNames(list)
            axDump["list_actions"] = AX.actions(list)
            axDump["list_focused_settable"] = axSettable(list, kAXFocusedAttribute)
        }
        if let hotbarItem {
            axDump["item_attrs"] = axAttributeNames(hotbarItem)
            axDump["item_actions"] = AX.actions(hotbarItem)
            axDump["item_focused_settable"] = axSettable(hotbarItem, kAXFocusedAttribute)
            axDump["item_selected_settable"] = axSettable(hotbarItem, kAXSelectedAttribute)
        }
        r.record("dock-ax-inspection", axDump)
        r.note("P1[AX inspect]: listActions=\(axDump["list_actions"] ?? []), itemActions=\(axDump["item_actions"] ?? []), itemFocusedSettable=\(axDump["item_focused_settable"] ?? false)")

        // Test AXFocused = true on Hotbar's AXDockItem after opening via Dock click
        if let list, let hotbarItem {
            try r.input.move(to: probeAway, duration: 0.05)
            try waitForDockHidden(3.0)
            let m = r.mark()
            _ = try r.clickDock()
            let e = try r.expectShow("dock", since: m)
            try pause(0.08)
            let axBefore = AX.frame(list) ?? .zero
            let errFocus = AXUIElementSetAttributeValue(hotbarItem, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            let errSel = AXUIElementSetAttributeValue(hotbarItem, kAXSelectedAttribute as CFString, kCFBooleanTrue)
            try r.input.move(to: e.map { CGPoint(x: $0.cg.midX, y: $0.cg.midY) } ?? probeAway, duration: 0.08)
            let hold = sampleDockList(list, seconds: 1.5, baseline: axBefore)
            let focusNow = World.focused()
            _ = AXUIElementSetAttributeValue(hotbarItem, kAXFocusedAttribute as CFString, kCFBooleanFalse)
            try r.close()
            r.record("dock-up-candidate", [
                "mode": "ax_focused",
                "err_focus": errFocus.rawValue,
                "err_selected": errSel.rawValue,
                "focused_during": focusNow,
                "hold": hold.json,
            ])
            r.note("P1[ax_focused]: errFocus=\(errFocus.rawValue), errSel=\(errSel.rawValue), stayedUp=\(hold.stayedUp), focusedBundle=\(focusNow["bundle"] ?? "?")")

            // Test AXShowMenu on Hotbar's AXDockItem
            try r.input.move(to: probeAway, duration: 0.05)
            try waitForDockHidden(3.0)
            let m2 = r.mark()
            _ = try r.clickDock()
            let e2 = try r.expectShow("dock", since: m2)
            try pause(0.08)
            let axBefore2 = AX.frame(list) ?? .zero
            let menuOK = AX.perform(hotbarItem, "AXShowMenu")
            try r.input.move(to: e2.map { CGPoint(x: $0.cg.midX, y: $0.cg.midY) } ?? probeAway, duration: 0.08)
            let hold2 = sampleDockList(list, seconds: 1.2, baseline: axBefore2)
            r.observe("ax_show_menu")
            try r.esc() // dismiss Dock menu
            try pause(0.2)
            try r.close()
            r.record("dock-up-candidate", [
                "mode": "ax_show_menu",
                "performed": menuOK,
                "hold": hold2.json,
            ])
            r.note("P1[ax_show_menu]: performed=\(menuOK), stayedUp=\(hold2.stayedUp)")
        }
    }

    // Collect in-process probe log lines
    if let text = try? String(contentsOfFile: probeLogPath, encoding: .utf8) {
        let probeLines = text.split(separator: "\n").map(String.init)
        r.record("dock-probe-app-log", ["lines": probeLines])
    }

    r.check("spike P1 completed all candidates", true, "winners: \(winners)")
}

// MARK: - Part B: Real Dock launch bounce + "finished launching" signal measurement

nonisolated private final class PixelBounceTracker: NSObject, SCStreamOutput, @unchecked Sendable {
    struct Sample: Sendable {
        let tS: Double
        let dyPt: Double
        let minSad: Double
    }

    private let cropPt: CGRect
    private let restYOffsetPt: Double
    private let iconHeightPt: Double
    private let scale: Double
    private let t0Ns: UInt64
    private let state = Mutex<(template: [UInt8]?, tw: Int, th: Int, samples: [Sample])>((nil, 0, 0, []))

    init(cropPt: CGRect, restYOffsetPt: Double, iconHeightPt: Double, scale: Double, t0Ns: UInt64) {
        self.cropPt = cropPt
        self.restYOffsetPt = restYOffsetPt
        self.iconHeightPt = iconHeightPt
        self.scale = scale
        self.t0Ns = t0Ns
    }

    func results() -> [Sample] {
        state.withLock { $0.samples }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let ptr = base.assumingMemoryBound(to: UInt8.self)

        // Downsample 2x into luma array for fast template matching
        let dw = max(1, w / 2)
        let dh = max(1, h / 2)
        var luma = [UInt8](repeating: 0, count: dw * dh)
        for y in 0..<dh {
            let row = ptr + (y * 2) * bpr
            for x in 0..<dw {
                let px = row + (x * 2) * 4 // BGRA
                let b = Int(px[0]), g = Int(px[1]), r = Int(px[2])
                luma[y * dw + x] = UInt8((29 * b + 150 * g + 77 * r) >> 8)
            }
        }

        let pxPerPt = Double(dh) / Double(cropPt.height)
        let restTop = max(0, min(dh - 4, Int((restYOffsetPt * pxPerPt).rounded())))
        let tmplH = max(4, min(dh - restTop, Int((iconHeightPt * pxPerPt).rounded())))
        let xMargin = max(0, dw / 8)
        let xEnd = max(xMargin + 1, dw - xMargin)

        let now = nowNs()
        let tS = Double(Int64(now) - Int64(t0Ns)) / 1e9

        state.withLock { s in
            if s.template == nil {
                var tmpl = [UInt8]()
                tmpl.reserveCapacity((xEnd - xMargin) * tmplH)
                for y in restTop..<(restTop + tmplH) {
                    let rowStart = y * dw
                    for x in xMargin..<xEnd { tmpl.append(luma[rowStart + x]) }
                }
                s.template = tmpl
                s.tw = xEnd - xMargin
                s.th = tmplH
                s.samples.append(Sample(tS: tS, dyPt: 0, minSad: 0))
                return
            }
            guard let tmpl = s.template, s.samples.count < 300 else { return }
            let tw = s.tw, th = s.th
            let maxShiftPx = min(restTop, Int((60.0 * pxPerPt).rounded()))
            var sads = [Double](repeating: 0, count: maxShiftPx + 1)
            var bestShift = 0
            var bestSad = Double.infinity
            for shift in 0...maxShiftPx {
                let top = restTop - shift
                var sad = 0
                for ty in 0..<th {
                    let frameRow = (top + ty) * dw + xMargin
                    let tmplRow = ty * tw
                    for tx in 0..<tw {
                        sad += abs(Int(luma[frameRow + tx]) - Int(tmpl[tmplRow + tx]))
                    }
                }
                let mean = Double(sad) / Double(tw * th)
                sads[shift] = mean
                if mean < bestSad {
                    bestSad = mean
                    bestShift = shift
                }
            }
            var refined = Double(bestShift)
            if bestShift > 0 && bestShift < maxShiftPx {
                let a = sads[bestShift - 1], b = sads[bestShift], c = sads[bestShift + 1]
                let denom = a - 2 * b + c
                if abs(denom) > 1e-6 {
                    refined += 0.5 * (a - c) / denom
                }
            }
            s.samples.append(Sample(tS: tS, dyPt: refined / pxPerPt, minSad: bestSad))
        }
    }
}

nonisolated private final class LaunchSignalRecorder: NSObject, @unchecked Sendable {
    struct Record: Sendable {
        var bundleID: String
        var pid: Int32 = 0
        var willLaunchS: Double?
        var willLaunchFinished: Bool?
        var didLaunchS: Double?
        var didLaunchFinished: Bool?
        var kvoFinishedS: Double?
        var didActivateS: Double?
        var firstWindowS: Double?
        var openCompletionS: Double?
        var openCompletionFinished: Bool?
    }

    private let targetBundle: String
    private let t0Ns: UInt64
    private let queue = OperationQueue()
    private let lock = Mutex(Record(bundleID: ""))
    private var tokens: [any NSObjectProtocol] = []
    private var kvo: NSKeyValueObservation?
    private var observedApp: NSRunningApplication?

    init(bundleID: String, t0Ns: UInt64) {
        self.targetBundle = bundleID
        self.t0Ns = t0Ns
        super.init()
        lock.withLock { $0.bundleID = bundleID }
        queue.maxConcurrentOperationCount = 1
        let nc = NSWorkspace.shared.notificationCenter
        tokens.append(nc.addObserver(forName: NSWorkspace.willLaunchApplicationNotification, object: nil, queue: queue) { [weak self] note in
            self?.handle(note, kind: "will")
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: queue) { [weak self] note in
            self?.handle(note, kind: "did")
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: queue) { [weak self] note in
            self?.handle(note, kind: "act")
        })
    }

    private func elapsed() -> Double { Double(Int64(nowNs()) - Int64(t0Ns)) / 1e9 }

    private func handle(_ note: Notification, kind: String) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == targetBundle else { return }
        let t = elapsed()
        let fin = app.isFinishedLaunching
        let pid = app.processIdentifier
        lock.withLock { r in
            if r.pid == 0 { r.pid = pid }
            switch kind {
            case "will":
                if r.willLaunchS == nil { r.willLaunchS = t; r.willLaunchFinished = fin }
            case "did":
                if r.didLaunchS == nil { r.didLaunchS = t; r.didLaunchFinished = fin }
            case "act":
                if r.didActivateS == nil { r.didActivateS = t }
            default: break
            }
        }
        if observedApp == nil {
            observedApp = app
            if fin {
                lock.withLock { if $0.kvoFinishedS == nil { $0.kvoFinishedS = t } }
            } else {
                kvo = app.observe(\.isFinishedLaunching, options: [.new]) { [weak self] app, _ in
                    guard let self, app.isFinishedLaunching else { return }
                    let tk = self.elapsed()
                    self.lock.withLock { if $0.kvoFinishedS == nil { $0.kvoFinishedS = tk } }
                }
            }
        }
    }

    func recordOpenCompletion(app: NSRunningApplication?) {
        let t = elapsed()
        let fin = app?.isFinishedLaunching
        let pid = app?.processIdentifier ?? 0
        lock.withLock { r in
            if r.pid == 0 && pid != 0 { r.pid = pid }
            r.openCompletionS = t
            r.openCompletionFinished = fin
        }
        if let app, observedApp == nil {
            observedApp = app
            if app.isFinishedLaunching {
                lock.withLock { if $0.kvoFinishedS == nil { $0.kvoFinishedS = t } }
            } else {
                kvo = app.observe(\.isFinishedLaunching, options: [.new]) { [weak self] app, _ in
                    guard let self, app.isFinishedLaunching else { return }
                    let tk = self.elapsed()
                    self.lock.withLock { if $0.kvoFinishedS == nil { $0.kvoFinishedS = tk } }
                }
            }
        }
    }

    func pollFirstWindow() {
        let pid = lock.withLock { r -> Int32 in
            if r.firstWindowS != nil { return -1 }
            return r.pid
        }
        if pid < 0 { return }
        let effectivePID: Int32 = pid != 0 ? pid : (NSRunningApplication.runningApplications(withBundleIdentifier: targetBundle).first?.processIdentifier ?? 0)
        guard effectivePID != 0 else { return }
        let wins = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let hasWin = wins.contains {
            ($0[kCGWindowOwnerPID as String] as? Int32) == effectivePID && ($0[kCGWindowLayer as String] as? Int) == 0
        }
        if hasWin {
            let t = elapsed()
            lock.withLock { if $0.firstWindowS == nil { $0.firstWindowS = t; if $0.pid == 0 { $0.pid = effectivePID } } }
        }
    }

    func stop() -> [String: Any] {
        for t in tokens { NSWorkspace.shared.notificationCenter.removeObserver(t) }
        tokens = []
        kvo?.invalidate()
        kvo = nil
        let r = lock.withLock { $0 }
        func fmt(_ v: Double?) -> Any { v.map { ($0 * 1000).rounded() / 1000 } ?? NSNull() }
        return [
            "bundle_id": r.bundleID,
            "pid": r.pid,
            "will_launch_s": fmt(r.willLaunchS),
            "will_launch_is_finished": r.willLaunchFinished ?? NSNull(),
            "open_completion_s": fmt(r.openCompletionS),
            "open_completion_is_finished": r.openCompletionFinished ?? NSNull(),
            "did_launch_s": fmt(r.didLaunchS),
            "did_launch_is_finished": r.didLaunchFinished ?? NSNull(),
            "kvo_is_finished_s": fmt(r.kvoFinishedS),
            "did_activate_s": fmt(r.didActivateS),
            "first_window_s": fmt(r.firstWindowS),
        ]
    }
}

nonisolated private struct StreamHandle: @unchecked Sendable {
    let stream: SCStream
    let tracker: PixelBounceTracker
}

private func startBounceStream(cropPt: CGRect, restYOffsetPt: Double, iconHeightPt: Double, t0Ns: UInt64) -> (SCStream, PixelBounceTracker)? {
    guard Shots.allowed else { return nil }
    let sem = DispatchSemaphore(value: 0)
    let box = Box<StreamHandle>()
    let q = DispatchQueue(label: "hotbar.bounce.capture")
    SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
        defer { sem.signal() }
        guard let display = content?.displays.first else { return }
        let scale = Double(display.width) / Double(CGDisplayBounds(display.displayID).width)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = cropPt
        cfg.width = max(16, Int((Double(cropPt.width) * scale).rounded()))
        cfg.height = max(16, Int((Double(cropPt.height) * scale).rounded()))
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.showsCursor = false
        let tracker = PixelBounceTracker(cropPt: cropPt, restYOffsetPt: restYOffsetPt, iconHeightPt: iconHeightPt, scale: scale, t0Ns: t0Ns)
        let stream = SCStream(filter: filter, configuration: cfg, delegate: nil)
        do {
            try stream.addStreamOutput(tracker, type: .screen, sampleHandlerQueue: q)
            let startSem = DispatchSemaphore(value: 0)
            stream.startCapture { _ in startSem.signal() }
            _ = startSem.wait(timeout: .now() + 3)
            box.set(StreamHandle(stream: stream, tracker: tracker))
        } catch {}
    }
    _ = sem.wait(timeout: .now() + 4)
    return box.value.map { ($0.stream, $0.tracker) }
}

private func stopBounceStream(_ stream: SCStream) {
    let sem = DispatchSemaphore(value: 0)
    stream.stopCapture { _ in sem.signal() }
    _ = sem.wait(timeout: .now() + 3)
}

private func coreDockLaunchAnimEnabled() -> Bool? {
    guard let hi = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices", RTLD_NOW),
          let p = dlsym(hi, "CoreDockIsLaunchAnimationsEnabled") else { return nil }
    typealias Fn = @convention(c) () -> DarwinBoolean
    return unsafeBitCast(p, to: Fn.self)().boolValue
}

private func terminateBundle(_ bundleID: String) {
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
        app.terminate()
    }
    let end = Date(timeIntervalSinceNow: 3)
    while Date() < end && !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
        usleep(50_000)
    }
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
        app.forceTerminate()
    }
}

private let launchBounceProbe = Case(
    "P2", "spike",
    "Measures the real Dock's launch bounce via AX + 60 fps ScreenCaptureKit and compares NSWorkspace / KVO isFinishedLaunching signals (Part B)",
    env: Env(autohide: false, orientation: .bottom, magnification: false)
) { r in
    guard !r.dry else { return }

    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let launchAnim = coreDockLaunchAnimEnabled()
    r.record("bounce-env", [
        "reduce_motion": reduceMotion,
        "core_dock_launch_anim": launchAnim ?? NSNull(),
        "shots_allowed": Shots.allowed,
    ])
    r.note("P2 env: reduceMotion=\(reduceMotion), CoreDockIsLaunchAnimationsEnabled=\(launchAnim.map(String.init) ?? "nil"), shots=\(Shots.allowed)")

    // 1. Inspect Dock items and find cold apps to click in the real Dock
    guard let dockPID = World.dockPID else {
        r.check("Dock running", false, "no Dock PID")
        return
    }
    let dockApp = AXUIElementCreateApplication(dockPID)
    guard let list = AX.children(dockApp).first(where: { AX.role($0) == "AXList" }) else {
        r.check("Dock AXList present", false, "no AXList")
        return
    }
    let itemEls = AX.children(list)
    struct CandidateItem {
        let title: String
        let bundleID: String
        let url: URL
        let el: AXUIElement
        let frame: CGRect
    }
    var inventory: [[String: Any]] = []
    var coldItems: [CandidateItem] = []
    let skipBundles: Set<String> = ["com.apple.finder", "com.apple.TextEdit", r.s.bundleID]
    let preferOrder = ["Safari", "Maps", "Calendar", "System Settings", "Music", "Photos", "Notes", "Freeform", "Reminders", "Contacts", "Mail", "TV", "News", "Preview", "Calculator", "App Store"]

    for el in itemEls {
        let title: String = AX.get(el, kAXTitleAttribute) ?? ""
        let url: URL? = AX.get(el, kAXURLAttribute)
        let f = AX.frame(el) ?? .zero
        let bid = url.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? ""
        let running = !bid.isEmpty && !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty
        inventory.append(["title": title, "bundle_id": bid, "frame": rect(f), "running": running])
        if let url, !bid.isEmpty, !running, !skipBundles.contains(bid), url.pathExtension == "app", f.width > 10, f.height > 10 {
            coldItems.append(CandidateItem(title: title, bundleID: bid, url: url, el: el, frame: f))
        }
    }
    r.record("dock-inventory", ["items": inventory])

    coldItems.sort { a, b in
        let ia = preferOrder.firstIndex(of: a.title) ?? 999
        let ib = preferOrder.firstIndex(of: b.title) ?? 999
        return ia < ib
    }
    let chosenDock = Array(coldItems.prefix(3))
    r.note("P2 Dock cold candidates chosen: \(chosenDock.map { "\($0.title) (\($0.bundleID))" }.joined(separator: ", "))")

    for item in chosenDock {
        try r.input.move(to: probeAway, duration: 0.05)
        try pause(0.3)
        let restFrame = AX.frame(item.el) ?? item.frame
        let padTop: CGFloat = 70
        let crop = CGRect(x: restFrame.minX, y: max(0, restFrame.minY - padTop), width: restFrame.width, height: restFrame.height + padTop)
        let t0 = nowNs()
        let sig = LaunchSignalRecorder(bundleID: item.bundleID, t0Ns: t0)
        let streamPair = startBounceStream(cropPt: crop, restYOffsetPt: Double(restFrame.minY - crop.minY), iconHeightPt: Double(restFrame.height), t0Ns: t0)
        // Wait until tracker has captured a clean rest template before click (up to 0.6 s)
        if let (_, tracker) = streamPair {
            _ = try waitUntil(0.6) { !tracker.results().isEmpty }
        }
        try pause(0.05)

        let clickPt = CGPoint(x: restFrame.midX, y: restFrame.midY)
        let tClick = Double(Int64(nowNs()) - Int64(t0)) / 1e9
        try r.input.move(to: clickPt, duration: 0.04)
        try r.input.click(at: clickPt, glide: false)
        // Move pointer off the Dock immediately so magnification doesn't perturb the icon
        try r.input.move(to: CGPoint(x: clickPt.x, y: max(80, clickPt.y - 240)), duration: 0.04)

        var axTrace: [[Double]] = []
        var axMinY = Double(restFrame.minY), axMaxY = Double(restFrame.minY)
        let endNs = nowNs() + 3_000_000_000
        while nowNs() < endNs {
            let s = Double(Int64(nowNs()) - Int64(t0)) / 1e9
            if let f = AX.frame(item.el) {
                let y = Double(f.minY)
                if y < axMinY { axMinY = y }
                if y > axMaxY { axMaxY = y }
                if axTrace.count < 400 {
                    axTrace.append([(s * 1000).rounded() / 1000, (y * 10).rounded() / 10])
                }
            }
            sig.pollFirstWindow()
            usleep(5000)
        }

        var pixelTrace: [[Double]] = []
        var pixelPeak = 0.0
        if let (stream, tracker) = streamPair {
            stopBounceStream(stream)
            let samples = tracker.results()
            pixelPeak = samples.map(\.dyPt).max() ?? 0
            pixelTrace = samples.map { [($0.tS * 1000).rounded() / 1000, ($0.dyPt * 100).rounded() / 100, ($0.minSad * 10).rounded() / 10] }
        }
        let signals = sig.stop()
        let axDelta = axMaxY - axMinY

        r.record("dock-launch-bounce", [
            "app": item.title,
            "bundle_id": item.bundleID,
            "rest_frame": rect(restFrame),
            "click_s": (tClick * 1000).rounded() / 1000,
            "ax_delta_y": (axDelta * 10).rounded() / 10,
            "ax_trace_s_minY": axTrace,
            "pixel_peak_dy_pt": (pixelPeak * 100).rounded() / 100,
            "pixel_sample_count": pixelTrace.count,
            "pixel_trace_s_dy_sad": pixelTrace,
            "signals": signals,
        ])
        r.note("P2[Dock \(item.title)]: restH=\(String(format: "%.1f", restFrame.height)) axDeltaY=\(String(format: "%.1f", axDelta)) pixelPeakDY=\(String(format: "%.1f", pixelPeak))pt (\(pixelTrace.count) frames) | signals: will=\(signals["will_launch_s"] ?? "nil"), did=\(signals["did_launch_s"] ?? "nil"), kvo=\(signals["kvo_is_finished_s"] ?? "nil"), win=\(signals["first_window_s"] ?? "nil")")

        terminateBundle(item.bundleID)
        try pause(0.4)
    }

    // 2. Measure NSWorkspace.shared.openApplication timing (Hotbar's exact launch call)
    let openCandidates = [
        "/System/Applications/Calculator.app",
        "/System/Applications/Calendar.app",
        "/System/Applications/Preview.app",
        "/System/Applications/Notes.app",
        "/System/Applications/System Settings.app",
    ]
    var testedOpen = 0
    for path in openCandidates where testedOpen < 3 {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path),
              let bid = Bundle(url: url)?.bundleIdentifier else { continue }
        terminateBundle(bid)
        try pause(0.2)
        guard NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty else { continue }

        testedOpen += 1
        let t0 = nowNs()
        let sig = LaunchSignalRecorder(bundleID: bid, t0Ns: t0)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { app, _ in
            sig.recordOpenCompletion(app: app)
        }
        let endNs = nowNs() + 3_000_000_000
        while nowNs() < endNs {
            sig.pollFirstWindow()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        let coldSignals = sig.stop()

        // Also check already-running detection while it's still running
        let runningCheck = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
        let alreadyRunning = runningCheck.contains { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL && !$0.isTerminated }
        let anyFinished = runningCheck.first?.isFinishedLaunching

        r.record("open-application-signals", [
            "path": path,
            "cold": coldSignals,
            "already_running_match": alreadyRunning,
            "already_running_is_finished": anyFinished ?? NSNull(),
        ])
        r.note("P2[openApplication \(url.lastPathComponent)]: will=\(coldSignals["will_launch_s"] ?? "nil") (fin=\(coldSignals["will_launch_is_finished"] ?? "nil")), comp=\(coldSignals["open_completion_s"] ?? "nil") (fin=\(coldSignals["open_completion_is_finished"] ?? "nil")), did=\(coldSignals["did_launch_s"] ?? "nil") (fin=\(coldSignals["did_launch_is_finished"] ?? "nil")), kvo=\(coldSignals["kvo_is_finished_s"] ?? "nil"), act=\(coldSignals["did_activate_s"] ?? "nil"), win=\(coldSignals["first_window_s"] ?? "nil") | alreadyRunning=\(alreadyRunning)")

        terminateBundle(bid)
        try pause(0.3)
    }

    r.check("spike P2 completed bounce & launch-signal measurements", testedOpen > 0, "dockApps=\(chosenDock.count), openApps=\(testedOpen)")
}

let dockSpikeCases: [Case] = [dockUpProbe, launchBounceProbe]
