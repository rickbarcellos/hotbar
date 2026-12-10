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

// MARK: - P1B: Deep-Dive Edge Cases on Working Part A Mechanisms + AXList Focus

private func sampleDockAxis(_ list: AXUIElement, seconds: Double, baseline: CGRect, edge: DockEdge) -> DockSampleResult {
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
            let val = edge == .bottom ? Double(f.minY) : Double(f.minX)
            let base = edge == .bottom ? Double(baseline.minY) : Double(baseline.minX)
            let lastVal = edge == .bottom ? Double(last.minY) : Double(last.minX)
            let dy = abs(val - base)
            if dy > maxDelta { maxDelta = dy }
            if dy > 1.0 && firstMove == nil { firstMove = s }
            if abs(val - lastVal) > 0.5 {
                lastMove = s
                last = f
            }
            if trace.count < 300 {
                trace.append([(s * 1000).rounded() / 1000, (val * 10).rounded() / 10])
            }
        }
        if s >= seconds { break }
        usleep(2000)
    }
    let elapsed = Double(nowNs() - t0) / 1e9
    let revealed = World.dock()?.revealed ?? false
    let startAxis = edge == .bottom ? Double(baseline.minY) : Double(baseline.minX)
    let endAxis = edge == .bottom ? Double(last.minY) : Double(last.minX)
    return DockSampleResult(
        axStartS: firstMove,
        axEndS: lastMove,
        startMinY: startAxis,
        endMinY: endAxis,
        maxDeltaY: maxDelta,
        revealedAtEnd: revealed,
        samples: samples,
        periodMs: samples > 0 ? elapsed * 1000 / Double(samples) : 0,
        trace: trace
    )
}

private func findDockItem(bundleID: String) -> (el: AXUIElement, frame: CGRect)? {
    guard let list = dockAXList() else { return nil }
    for el in AX.children(list) {
        let url: URL? = AX.get(el, kAXURLAttribute)
        if let url, Bundle(url: url)?.bundleIdentifier == bundleID, let f = AX.frame(el), f.width > 5 {
            return (el, f)
        }
    }
    return nil
}

private func restartDockAndWait() throws {
    _ = shell("/usr/bin/killall", ["Dock"])
    try pause(0.8)
    _ = try waitUntil(8.0) {
        guard let list = dockAXList(), let f = AX.frame(list), f.width > 100 || f.height > 100 else { return false }
        return World.dock()?.host != nil
    }
    try pause(0.6)
}

private let dockUpDeepDiveProbe = Case(
    "P1B", "spike",
    "Part A edge cases (magnification, fast-flick race, other Dock icon, own menu repost, left Dock, SIGKILL, AXList focus)",
    env: Env(autohide: true, orientation: .bottom, magnification: false)
) { r in
    guard !r.dry else { return }
    defer {
        writeProbeMode(nil)
        _ = try? r.baseline(Env(autohide: true, orientation: .bottom, magnification: false))
    }
    try? FileManager.default.removeItem(atPath: probeLogPath)

    @MainActor func shelfBounds() -> CGRect? {
        World.windows(pid: r.targetPID).first { $0.bounds.width > 200 && $0.bounds.height > 150 }?.bounds
    }

    @MainActor func isShelfOpen() -> Bool {
        shelfBounds() != nil
    }

    @MainActor func closeAndWaitHidden() throws -> Bool {
        if isShelfOpen() {
            try r.input.press("esc")
            _ = try waitUntil(1.5) { !isShelfOpen() }
        }
        try r.input.move(to: probeAway, duration: 0.05)
        return try waitUntil(2.5) { World.dock()?.revealed == false }
    }

    @MainActor func revealAndClickHotbarDock(magnified: Bool = false) throws -> CGRect? {
        if !magnified {
            _ = try r.clickDock()
            return dockAXList().flatMap { AX.frame($0) }
        }
        guard var item = World.dockItem(r.s.appURL), var dock = World.dock(), let host = dock.host else {
            throw DriveError.setup("no Dock item or host")
        }
        if !dock.revealed {
            let b = host.bounds
            let edgePt = CGPoint(x: min(max(item.frame.midX, b.minX + 2), b.maxX - 2), y: b.maxY - 1)
            try r.input.move(to: edgePt)
            try r.input.push(dx: 0, dy: 4)
            _ = try waitUntil(3.0) { World.dock()?.revealed == true }
            try pause(0.25)
            item = World.dockItem(r.s.appURL) ?? item
            dock = World.dock() ?? dock
        }
        // Aim inside the Dock's base bar height (y = dock.list.midY) while horizontally following magnification
        var p = CGPoint(x: item.frame.midX, y: dock.list.midY)
        for _ in 0..<5 {
            try r.input.move(to: p, duration: 0.08)
            try pause(0.12)
            guard let now = World.dockItem(r.s.appURL) else { break }
            let nextX = now.frame.midX
            if abs(nextX - p.x) < 3 { break }
            p = CGPoint(x: nextX, y: dock.list.midY)
        }
        try r.input.click(at: p, glide: false)
        return dockAXList().flatMap { AX.frame($0) }
    }

    // 1. hitoolbox_menu + Magnification ON
    do {
        try r.baseline(Env(autohide: true, orientation: .bottom, magnification: true))
        writeProbeMode("hitoolbox_menu")
        try r.input.move(to: probeAway, duration: 0.05)
        try waitForDockHidden(2.5)
        let m = r.mark()
        _ = try revealAndClickHotbarDock(magnified: true)
        _ = try r.expectShow("dock", since: m)
        try pause(0.08)
        guard let list = dockAXList(), let base = AX.frame(list), let shelf = shelfBounds() else {
            throw DriveError.setup("P1B.1 missing dock list or shelf")
        }
        let magItemBefore = World.dockItem(r.s.appURL)?.frame ?? .zero
        try r.input.move(to: CGPoint(x: shelf.midX, y: shelf.midY), duration: 0.12)
        let hold = sampleDockAxis(list, seconds: 1.5, baseline: base, edge: .bottom)
        let magItemDuring = World.dockItem(r.s.appURL)?.frame ?? .zero
        r.observe("p1b_hitoolbox_mag")
        let hid = try closeAndWaitHidden()
        r.record("p1b-hitoolbox-mag", [
            "hold": hold.json,
            "hotbar_dock_item_before": rect(magItemBefore),
            "hotbar_dock_item_during": rect(magItemDuring),
            "after_close_hid": hid,
        ])
        r.note("P1B.1[hitoolbox_menu+mag]: stayedUp=\(hold.stayedUp) maxDY=\(String(format: "%.1f", hold.maxDeltaY)) itemW: \(String(format: "%.1f", magItemBefore.width))->\(String(format: "%.1f", magItemDuring.width)) afterCloseHid=\(hid)")
    }

    // 2. hitoolbox_menu + 0 ms immediate fast-flick timing race (5 trials)
    do {
        try r.baseline(Env(autohide: true, orientation: .bottom, magnification: false))
        writeProbeMode("hitoolbox_menu")
        var trialResults: [[String: Any]] = []
        var stayedCount = 0
        for trial in 1...5 {
            try r.input.move(to: probeAway, duration: 0.04)
            try waitForDockHidden(2.5)
            let click = try DockDriver.target(r.s.appURL, input: r.input)
            guard let list = dockAXList(), let base = AX.frame(list) else { continue }
            // Click and IMMEDIATELY fling pointer straight up off the Dock (0 ms pause!)
            try r.input.click(at: click.point, glide: false)
            try r.input.move(to: CGPoint(x: click.point.x, y: max(80, click.point.y - 220)), duration: 0.03)
            let opened = try waitUntil(1.0) { isShelfOpen() }
            let hold = sampleDockAxis(list, seconds: 1.2, baseline: base, edge: .bottom)
            if hold.stayedUp { stayedCount += 1 }
            let hid = try closeAndWaitHidden()
            trialResults.append(["trial": trial, "opened": opened, "stayed_up": hold.stayedUp, "max_delta_y": hold.maxDeltaY, "after_close_hid": hid])
        }
        r.record("p1b-hitoolbox-fastrace", ["trials": trialResults, "stayed_count": stayedCount])
        r.note("P1B.2[hitoolbox_menu fast-flick 0ms]: stayedUp=\(stayedCount)/5 details=\(trialResults.map { "\($0["stayed_up"] ?? "?")(dy=\($0["max_delta_y"] ?? "?"))" }.joined(separator: ", "))")
    }

    // 3. hitoolbox_menu + clicking ANOTHER Dock icon (Finder) while held
    do {
        writeProbeMode("hitoolbox_menu")
        try r.input.move(to: probeAway, duration: 0.04)
        try waitForDockHidden(2.5)
        let m = r.mark()
        _ = try r.clickDock()
        _ = try r.expectShow("dock", since: m)
        try pause(0.08)
        if let shelf = shelfBounds() {
            try r.input.move(to: CGPoint(x: shelf.midX, y: shelf.midY), duration: 0.1)
        }
        try pause(0.5)
        let stillRevealedBeforeClick = World.dock()?.revealed ?? false
        var clickedFinder = false
        var shelfClosed = false
        var frontAfter = ""
        var hidAfter = false
        if let finder = findDockItem(bundleID: "com.apple.finder") {
            let pt = CGPoint(x: finder.frame.midX, y: finder.frame.midY)
            try r.input.move(to: pt, duration: 0.08)
            try r.input.click(at: pt, glide: false)
            clickedFinder = true
            shelfClosed = try waitUntil(1.5) { !isShelfOpen() }
            try pause(0.25)
            frontAfter = World.frontmost()?.bundle ?? "nil"
            try r.input.move(to: probeAway, duration: 0.06)
            hidAfter = try waitUntil(2.5) { World.dock()?.revealed == false }
        }
        r.record("p1b-hitoolbox-other-dock-icon", [
            "revealed_before_click": stillRevealedBeforeClick,
            "clicked_finder": clickedFinder,
            "shelf_closed": shelfClosed,
            "frontmost_after": frontAfter,
            "dock_hid_after": hidAfter,
        ])
        r.note("P1B.3[hitoolbox_menu click Finder icon]: revealedBefore=\(stillRevealedBeforeClick) closed=\(shelfClosed) front=\(frontAfter) hidAfter=\(hidAfter)")
        _ = try closeAndWaitHidden()
    }

    // 4. hitoolbox_menu_repost + Hotbar's own NSMenu open & close
    do {
        writeProbeMode("hitoolbox_menu_repost")
        try r.input.move(to: probeAway, duration: 0.04)
        try waitForDockHidden(2.5)
        let m = r.mark()
        _ = try r.clickDock()
        _ = try r.expectShow("dock", since: m)
        try pause(0.08)
        guard let list = dockAXList(), let base = AX.frame(list), let shelf = shelfBounds() else {
            throw DriveError.setup("P1B.4 missing dock list or shelf")
        }
        try r.input.move(to: CGPoint(x: shelf.midX, y: shelf.midY), duration: 0.1)
        try pause(0.4)
        let titlePt = CGPoint(x: shelf.minX + 60, y: shelf.minY + 34)
        try r.input.move(to: titlePt, duration: 0.06)
        try r.input.click(at: titlePt, glide: false)
        try pause(0.3)
        try r.input.press("esc")
        try pause(0.1)
        let shelfStillOpen = isShelfOpen()
        let holdAfterMenu = sampleDockAxis(list, seconds: 1.2, baseline: base, edge: .bottom)
        let hidAfter = try closeAndWaitHidden()
        r.record("p1b-hitoolbox-repost-own-menu", [
            "shelf_still_open": shelfStillOpen,
            "hold_after_menu": holdAfterMenu.json,
            "hid_after_close": hidAfter,
        ])
        r.note("P1B.4[hitoolbox_menu_repost own NSMenu]: shelfOpen=\(shelfStillOpen) stayedUpAfterMenu=\(holdAfterMenu.stayedUp) maxDY=\(String(format: "%.1f", holdAfterMenu.maxDeltaY)) hidAfter=\(hidAfter)")
    }

    // 5. hitoolbox_menu + Left-side Dock
    do {
        try r.baseline(Env(autohide: true, orientation: .left, magnification: false))
        writeProbeMode("hitoolbox_menu")
        try r.input.move(to: probeAway, duration: 0.05)
        try waitForDockHidden(2.5)
        let m = r.mark()
        _ = try r.clickDock()
        _ = try r.expectShow("dock", since: m)
        try pause(0.08)
        guard let list = dockAXList(), let base = AX.frame(list), let shelf = shelfBounds() else {
            throw DriveError.setup("P1B.5 missing left dock list or shelf")
        }
        try r.input.move(to: CGPoint(x: shelf.midX, y: shelf.midY), duration: 0.12)
        let hold = sampleDockAxis(list, seconds: 1.5, baseline: base, edge: .left)
        r.observe("p1b_hitoolbox_left")
        let hid = try closeAndWaitHidden()
        r.record("p1b-hitoolbox-left-dock", ["hold": hold.json, "after_close_hid": hid])
        r.note("P1B.5[hitoolbox_menu left Dock]: stayedUp=\(hold.stayedUp) maxDX=\(String(format: "%.1f", hold.maxDeltaY)) afterCloseHid=\(hid)")
        try r.baseline(Env(autohide: true, orientation: .bottom, magnification: false))
    }

    // 6. hitoolbox_menu (with PID) + SIGKILL (kill -9) crash recovery
    do {
        writeProbeMode("hitoolbox_menu")
        try r.input.move(to: probeAway, duration: 0.04)
        try waitForDockHidden(2.5)
        let m = r.mark()
        _ = try r.clickDock()
        _ = try r.expectShow("dock", since: m)
        try pause(0.08)
        if let shelf = shelfBounds() {
            try r.input.move(to: CGPoint(x: shelf.midX, y: shelf.midY), duration: 0.1)
        }
        try pause(0.5)
        let heldBeforeKill = World.dock()?.revealed ?? false
        let killedPID = r.targetPID
        kill(killedPID, SIGKILL)
        try pause(0.25)
        try r.input.move(to: probeAway, duration: 0.05)
        let hidAfterKill = try waitUntil(3.0) { World.dock()?.revealed == false }
        r.record("p1b-hitoolbox-sigkill", [
            "killed_pid": killedPID,
            "held_before_kill": heldBeforeKill,
            "dock_hid_after_sigkill": hidAfterKill,
        ])
        r.note("P1B.6[hitoolbox_menu SIGKILL]: heldBefore=\(heldBeforeKill) dockHidAfterKill9=\(hidAfterKill)")
        try r.relaunchKeeping(r.s.libraryURL)
    }

    // 7. coredock_tilesize_rounded: magnification + drift/prefs check + 0ms fast-flick + SIGKILL recovery
    do {
        try r.baseline(Env(autohide: true, orientation: .bottom, magnification: true))
        writeProbeMode("coredock_tilesize_rounded")
        try r.input.move(to: probeAway, duration: 0.05)
        try waitForDockHidden(2.5)
        let m = r.mark()
        _ = try revealAndClickHotbarDock(magnified: true)
        _ = try r.expectShow("dock", since: m)
        try pause(0.08)
        guard let list = dockAXList(), let base = AX.frame(list), let shelf = shelfBounds() else {
            throw DriveError.setup("P1B.7a missing dock list or shelf")
        }
        let magItemBefore = World.dockItem(r.s.appURL)?.frame ?? .zero
        try r.input.move(to: CGPoint(x: shelf.midX, y: shelf.midY), duration: 0.12)
        let holdMag = sampleDockAxis(list, seconds: 1.5, baseline: base, edge: .bottom)
        let magItemDuring = World.dockItem(r.s.appURL)?.frame ?? .zero
        r.observe("p1b_tilesize_mag")
        let hidMag = try closeAndWaitHidden()
        r.record("p1b-tilesize-mag", [
            "hold": holdMag.json,
            "hotbar_dock_item_before": rect(magItemBefore),
            "hotbar_dock_item_during": rect(magItemDuring),
            "after_close_hid": hidMag,
        ])
        r.note("P1B.7a[tilesize_rounded+mag]: stayedUp=\(holdMag.stayedUp) maxDY=\(String(format: "%.1f", holdMag.maxDeltaY)) itemW: \(String(format: "%.1f", magItemBefore.width))->\(String(format: "%.1f", magItemDuring.width)) afterCloseHid=\(hidMag)")

        // 7b: Rounded drift + com.apple.dock.plist mutation + 0ms fast-flick (3 trials)
        try r.baseline(Env(autohide: true, orientation: .bottom, magnification: false))
        _ = shell("/usr/bin/defaults", ["delete", "com.apple.dock", "tilesize"])
        try restartDockAndWait()
        let prefsBefore = readDockPrefsSnapshot()
        var fastCount = 0
        var fastDetails: [[String: Any]] = []
        for trial in 1...3 {
            try r.input.move(to: probeAway, duration: 0.04)
            try waitForDockHidden(2.5)
            let click = try DockDriver.target(r.s.appURL, input: r.input)
            guard let list2 = dockAXList(), let base2 = AX.frame(list2) else { continue }
            try r.input.click(at: click.point, glide: false)
            try r.input.move(to: CGPoint(x: click.point.x, y: max(80, click.point.y - 220)), duration: 0.03)
            _ = try waitUntil(1.0) { isShelfOpen() }
            let hold = sampleDockAxis(list2, seconds: 1.0, baseline: base2, edge: .bottom)
            if hold.stayedUp { fastCount += 1 }
            let hid = try closeAndWaitHidden()
            fastDetails.append(["trial": trial, "stayed_up": hold.stayedUp, "max_delta_y": hold.maxDeltaY, "after_close_hid": hid])
        }
        let prefsAfter = readDockPrefsSnapshot()
        r.record("p1b-tilesize-rounded-drift-and-race", [
            "tilesize_before": prefsBefore.tilesize,
            "tilesize_after": prefsAfter.tilesize,
            "prefs_bytes_changed": prefsBefore.bytes != prefsAfter.bytes,
            "fast_stayed_count": fastCount,
            "fast_trials": fastDetails,
        ])
        r.note("P1B.7b[tilesize_rounded drift+race]: tilesize '\(prefsBefore.tilesize)'->'\(prefsAfter.tilesize)' prefsChanged=\(prefsBefore.bytes != prefsAfter.bytes) fastFlick=\(fastCount)/3")

        // 7c: SIGKILL crash recovery (does Dock stay permanently stuck up?)
        try r.input.move(to: probeAway, duration: 0.04)
        try waitForDockHidden(2.5)
        let mKill = r.mark()
        _ = try r.clickDock()
        _ = try r.expectShow("dock", since: mKill)
        try pause(0.08)
        if let shelf2 = shelfBounds() {
            try r.input.move(to: CGPoint(x: shelf2.midX, y: shelf2.midY), duration: 0.1)
        }
        try pause(0.5)
        let heldBeforeKill = World.dock()?.revealed ?? false
        let killedPID = r.targetPID
        kill(killedPID, SIGKILL)
        try pause(0.25)
        try r.input.move(to: probeAway, duration: 0.05)
        let hidAfterKill = try waitUntil(2.5) { World.dock()?.revealed == false }
        // Try opening and closing Apple menu to see if normal UI clears overrideShowType 0x10
        try r.input.move(to: CGPoint(x: 20, y: 12), duration: 0.05)
        try r.input.click(at: CGPoint(x: 20, y: 12), glide: false)
        try pause(0.25)
        try r.input.press("esc")
        try r.input.move(to: probeAway, duration: 0.05)
        let hidAfterMenu = try waitUntil(2.0) { World.dock()?.revealed == false }
        r.record("p1b-tilesize-sigkill", [
            "killed_pid": killedPID,
            "held_before_kill": heldBeforeKill,
            "dock_hid_after_sigkill": hidAfterKill,
            "dock_hid_after_apple_menu": hidAfterMenu,
        ])
        r.note("P1B.7c[tilesize_rounded SIGKILL]: heldBefore=\(heldBeforeKill) hidAfterKill9=\(hidAfterKill) hidAfterAppleMenu=\(hidAfterMenu)")
        if !hidAfterMenu {
            try restartDockAndWait()
        }
        writeProbeMode(nil)
        try r.relaunchKeeping(r.s.libraryURL)
    }

    // 8. AXList AXFocused = true (DockKeyFocus overrideShowType = 0x20)
    do {
        writeProbeMode(nil)
        try r.baseline(Env(autohide: true, orientation: .bottom, magnification: false))
        try r.input.move(to: probeAway, duration: 0.04)
        try waitForDockHidden(2.5)
        let m = r.mark()
        _ = try r.clickDock()
        _ = try r.expectShow("dock", since: m)
        try pause(0.08)
        guard let list = dockAXList(), let base = AX.frame(list), let shelf = shelfBounds() else {
            throw DriveError.setup("P1B.8 missing dock list or shelf")
        }
        let setErr = AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let focusedPIDAfterSet = World.focusedPID()
        try r.input.move(to: CGPoint(x: shelf.midX, y: shelf.midY), duration: 0.1)
        let hold = sampleDockAxis(list, seconds: 1.5, baseline: base, edge: .bottom)
        try r.input.press("esc")
        try pause(0.25)
        let shelfClosedOnEsc = !isShelfOpen()
        _ = AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanFalse)
        let hidAfter = try closeAndWaitHidden()
        r.record("p1b-ax-list-focused", [
            "ax_set_rc": Int(setErr.rawValue),
            "focused_pid_after_set": focusedPIDAfterSet ?? NSNull(),
            "dock_pid": World.dockPID ?? NSNull(),
            "hotbar_pid": r.targetPID,
            "hold": hold.json,
            "shelf_closed_on_escape": shelfClosedOnEsc,
            "hid_after_clear": hidAfter,
        ])
        r.note("P1B.8[AXList AXFocused]: setRC=\(setErr.rawValue) focusedPID=\(focusedPIDAfterSet ?? -1) (dock=\(World.dockPID ?? -1) hotbar=\(r.targetPID)) stayedUp=\(hold.stayedUp) escClosedShelf=\(shelfClosedOnEsc) hidAfter=\(hidAfter)")
    }

    if let logText = try? String(contentsOfFile: probeLogPath, encoding: .utf8) {
        let lines = logText.split(separator: "\n").map(String.init)
        r.record("p1b-probe-app-log", ["line_count": lines.count, "lines": lines])
    }

    r.check("spike P1B completed all deep-dive edge cases", true, "8 edge-case experiments recorded")
}

// MARK: - P3: Throwaway Part B CAKeyframeAnimation Launch-Bounce Bench & Geometry Screenshots

private let launchBounceBenchCase = Case(
    "P3", "spike",
    "Part B CAKeyframeAnimation launch-bounce bench and 18pt vs 32pt peak geometry screenshots",
    env: Env(autohide: false, orientation: .bottom, magnification: false)
) { r in
    guard !r.dry else { return }
    writeProbeMode(nil)
    if let app = NSRunningApplication(processIdentifier: r.targetPID) {
        app.terminate()
        _ = try waitUntil(3.0) { app.isTerminated }
    }

    let execURL = r.s.appURL.appending(path: "Contents/MacOS/Hotbar")
    let csvPath = URL(fileURLWithPath: r.s.out).appending(path: "bounce_bench.csv").path
    try? FileManager.default.removeItem(atPath: csvPath)

    // 1. Run HOTBAR_BOUNCE_BENCH
    let proc = Process()
    proc.executableURL = execURL
    var env = ProcessInfo.processInfo.environment
    env["HOTBAR_LIBRARY"] = r.s.libraryURL.path
    env["HOTBAR_BOUNCE_BENCH"] = csvPath
    proc.environment = env
    let errPipe = Pipe()
    proc.standardError = errPipe
    try proc.run()
    let deadline = Date(timeIntervalSinceNow: 60)
    while proc.isRunning && Date() < deadline {
        try pause(0.2)
    }
    if proc.isRunning {
        proc.terminate()
        try pause(0.5)
        if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
    }
    let exitCode = proc.terminationStatus
    let csvText = (try? String(contentsOfFile: csvPath, encoding: .utf8)) ?? ""
    let rows = csvText.split(separator: "\n").dropFirst()

    var timestamps: [Double] = []
    var handlers: [Double] = []
    var commitsTotal = 0
    var commitsLate = 0
    var startUs: [Double] = []
    var stopUs: [Double] = []
    var retargetJumps: [Double] = []
    var curveErrors: [Double] = []
    var seqSet: Set<String> = []
    var scenarioPeakDY: [String: Double] = [:]

    var prevTS: Double?
    var allIntervals: [Double] = []
    var activeIntervals: [Double] = []

    for row in rows {
        let cols = row.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard cols.count >= 13 else { continue }
        let seq = cols[0]
        let scenario = cols[1]
        let phase = cols[2]
        guard let ts = Double(cols[3]), let target = Double(cols[4]), let handler = Double(cols[5]) else { continue }
        let commit = Double(cols[6])
        let pDY = Double(cols[7]) ?? 0
        let eDY = Double(cols[8]) ?? 0
        if let sUs = Double(cols[9]) { startUs.append(sUs) }
        if let stUs = Double(cols[10]) { stopUs.append(stUs) }
        if let rj = Double(cols[11]) { retargetJumps.append(rj) }

        timestamps.append(ts)
        handlers.append(handler)
        if let prev = prevTS {
            let dt = ts - prev
            allIntervals.append(dt)
            if phase != "idle" && !seq.isEmpty {
                activeIntervals.append(dt)
            }
        }
        prevTS = ts

        if !seq.isEmpty {
            seqSet.insert(seq)
            if pDY > (scenarioPeakDY[scenario] ?? 0) { scenarioPeakDY[scenario] = pDY }
        }
        if phase == "bouncing" || phase == "retarget" {
            if pDY > 0.01 && eDY > 0.01 {
                curveErrors.append(abs(pDY - eDY))
            }
        }
        if let commit {
            commitsTotal += 1
            if commit > target { commitsLate += 1 }
        }
    }

    func pct(_ xs: [Double], _ p: Double) -> Double {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        let k = Double(s.count - 1) * p
        let f = Int(k)
        let c = min(f + 1, s.count - 1)
        return s[f] + (s[c] - s[f]) * (k - Double(f))
    }

    let period = pct(allIntervals, 0.5)
    let hitches = period > 0 ? activeIntervals.filter { $0 > 1.5 * period }.count : 0
    let dropped = period > 0 ? activeIntervals.reduce(0) { $0 + max(Int((($1 / period).rounded())) - 1, 0) } : 0
    let summary: [String: Any] = [
        "exit_code": Int(exitCode),
        "csv_path": csvPath,
        "total_ticks": timestamps.count,
        "sequences": seqSet.count,
        "period_ms": ((period / 1000.0) * 1000).rounded() / 1000,
        "fps_est": period > 0 ? (1e6 / period).rounded() : 0,
        "active_interval_p50_ms": ((pct(activeIntervals, 0.5) / 1000.0) * 1000).rounded() / 1000,
        "active_interval_p95_ms": ((pct(activeIntervals, 0.95) / 1000.0) * 1000).rounded() / 1000,
        "active_interval_max_ms": (((activeIntervals.max() ?? 0) / 1000.0) * 1000).rounded() / 1000,
        "hitches": hitches,
        "dropped_frames": dropped,
        "commits_total": commitsTotal,
        "commits_late": commitsLate,
        "handler_p50_us": (pct(handlers, 0.5) * 10).rounded() / 10,
        "handler_max_us": ((handlers.max() ?? 0) * 10).rounded() / 10,
        "start_anim_p50_us": (pct(startUs, 0.5) * 10).rounded() / 10,
        "start_anim_max_us": ((startUs.max() ?? 0) * 10).rounded() / 10,
        "stop_retarget_p50_us": (pct(stopUs, 0.5) * 10).rounded() / 10,
        "stop_retarget_max_us": ((stopUs.max() ?? 0) * 10).rounded() / 10,
        "retarget_jump_count": retargetJumps.count,
        "retarget_jump_max_pt": ((retargetJumps.max() ?? 0) * 10000).rounded() / 10000,
        "curve_err_p50_pt": (pct(curveErrors, 0.5) * 1000).rounded() / 1000,
        "curve_err_p95_pt": (pct(curveErrors, 0.95) * 1000).rounded() / 1000,
        "curve_err_max_pt": ((curveErrors.max() ?? 0) * 1000).rounded() / 1000,
        "scenario_peak_dy": scenarioPeakDY,
    ]
    r.record("p3-bounce-bench-summary", summary)
    r.note("P3[bounce bench]: seq=\(seqSet.count) ticks=\(timestamps.count) period=\(summary["period_ms"] ?? 0)ms (\(summary["fps_est"] ?? 0)Hz) p50=\(summary["active_interval_p50_ms"] ?? 0) p95=\(summary["active_interval_p95_ms"] ?? 0) max=\(summary["active_interval_max_ms"] ?? 0)ms hitches=\(hitches) dropped=\(dropped) lateCommits=\(commitsLate)/\(commitsTotal) startP50=\(summary["start_anim_p50_us"] ?? 0)us stopP50=\(summary["stop_retarget_p50_us"] ?? 0)us retargetMaxJump=\(summary["retarget_jump_max_pt"] ?? 0)pt curveErrP50=\(summary["curve_err_p50_pt"] ?? 0)pt")

    // 2. Peak geometry comparison screenshots: 18 pt (real Dock proportional lift) vs 32 pt (Paper 20s half-tile lift)
    for lift in [18, 32] {
        let p = Process()
        p.executableURL = execURL
        var e = ProcessInfo.processInfo.environment
        e["HOTBAR_LIBRARY"] = r.s.libraryURL.path
        e["HOTBAR_BOUNCE_STILL"] = "\(lift)"
        p.environment = e
        try p.run()
        try pause(1.6)
        r.observe("p3_still_\(lift)pt")
        p.terminate()
        let end = Date(timeIntervalSinceNow: 2)
        while p.isRunning && Date() < end { try pause(0.1) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        try pause(0.2)
    }

    try r.relaunchKeeping(r.s.libraryURL)
    r.check("spike P3 bounce bench ran all sequences cleanly", seqSet.count >= 18 && exitCode == 0, "sequences=\(seqSet.count), exit=\(exitCode), hitches=\(hitches), lateCommits=\(commitsLate)/\(commitsTotal)")
}


private let dockUpFinalChecks = Case(
    "P1C", "spike",
    "Part A remaining checks: coredock_tilesize_rounded drift+prefs+race+SIGKILL, plus AXList AXFocused",
    env: Env(autohide: true, orientation: .bottom, magnification: false)
) { r in
    guard !r.dry else { return }
    defer {
        writeProbeMode(nil)
        _ = try? r.baseline(Env(autohide: true, orientation: .bottom, magnification: false))
    }
    try? FileManager.default.removeItem(atPath: probeLogPath)

    @MainActor func shelfBounds() -> CGRect? {
        World.windows(pid: r.targetPID).first { $0.bounds.width > 200 && $0.bounds.height > 150 }?.bounds
    }

    @MainActor func isShelfOpen() -> Bool {
        shelfBounds() != nil
    }

    @MainActor func closeAndWaitHidden() throws -> Bool {
        if isShelfOpen() {
            try r.input.press("esc")
            _ = try waitUntil(1.5) { !isShelfOpen() }
        }
        try r.input.move(to: probeAway, duration: 0.05)
        return try waitUntil(2.5) { World.dock()?.revealed == false }
    }

    // 7b: Rounded drift + com.apple.dock.plist mutation + 0ms fast-flick (3 trials)
    do {
        writeProbeMode("coredock_tilesize_rounded")
        _ = shell("/usr/bin/defaults", ["delete", "com.apple.dock", "tilesize"])
        try restartDockAndWait()
        let prefsBefore = readDockPrefsSnapshot()
        var fastCount = 0
        var fastDetails: [[String: Any]] = []
        for trial in 1...3 {
            try r.input.move(to: probeAway, duration: 0.04)
            try waitForDockHidden(2.5)
            let click = try DockDriver.target(r.s.appURL, input: r.input)
            guard let list2 = dockAXList(), let base2 = AX.frame(list2) else { continue }
            try r.input.click(at: click.point, glide: false)
            try r.input.move(to: CGPoint(x: click.point.x, y: max(80, click.point.y - 220)), duration: 0.03)
            _ = try waitUntil(1.0) { isShelfOpen() }
            let hold = sampleDockAxis(list2, seconds: 1.0, baseline: base2, edge: .bottom)
            if hold.stayedUp { fastCount += 1 }
            let hid = try closeAndWaitHidden()
            fastDetails.append(["trial": trial, "stayed_up": hold.stayedUp, "max_delta_y": hold.maxDeltaY, "after_close_hid": hid])
        }
        let prefsAfter = readDockPrefsSnapshot()
        r.record("p1c-tilesize-rounded-drift-and-race", [
            "tilesize_before": prefsBefore.tilesize,
            "tilesize_after": prefsAfter.tilesize,
            "prefs_bytes_changed": prefsBefore.bytes != prefsAfter.bytes,
            "fast_stayed_count": fastCount,
            "fast_trials": fastDetails,
        ])
        r.note("P1C.7b[tilesize_rounded drift+race]: tilesize '\(prefsBefore.tilesize)'->'\(prefsAfter.tilesize)' prefsChanged=\(prefsBefore.bytes != prefsAfter.bytes) fastFlick=\(fastCount)/3")
    }

    // 7c: coredock_tilesize_rounded + SIGKILL crash recovery
    do {
        writeProbeMode("coredock_tilesize_rounded")
        try r.input.move(to: probeAway, duration: 0.04)
        try waitForDockHidden(2.5)
        let mKill = r.mark()
        _ = try r.clickDock()
        _ = try r.expectShow("dock", since: mKill)
        try pause(0.08)
        if let shelf2 = shelfBounds() {
            try r.input.move(to: CGPoint(x: shelf2.midX, y: shelf2.midY), duration: 0.1)
        }
        try pause(0.5)
        let heldBeforeKill = World.dock()?.revealed ?? false
        let killedPID = r.targetPID
        kill(killedPID, SIGKILL)
        try pause(0.25)
        try r.input.move(to: probeAway, duration: 0.05)
        let hidAfterKill = try waitUntil(2.5) { World.dock()?.revealed == false }
        // Try opening and closing Apple menu to see if normal UI clears overrideShowType 0x10
        try r.input.move(to: CGPoint(x: 20, y: 12), duration: 0.05)
        try r.input.click(at: CGPoint(x: 20, y: 12), glide: false)
        try pause(0.25)
        try r.input.press("esc")
        try r.input.move(to: probeAway, duration: 0.05)
        let hidAfterMenu = try waitUntil(2.0) { World.dock()?.revealed == false }
        // Also try hovering into the Dock and back out to see if mouse-leave clears 0x10!
        var hidAfterDockHover = hidAfterMenu
        if !hidAfterMenu, let list = dockAXList(), let f = AX.frame(list) {
            try r.input.move(to: CGPoint(x: f.midX, y: f.midY), duration: 0.06)
            try pause(0.15)
            try r.input.move(to: probeAway, duration: 0.06)
            hidAfterDockHover = try waitUntil(2.0) { World.dock()?.revealed == false }
        }
        r.record("p1c-tilesize-sigkill", [
            "killed_pid": killedPID,
            "held_before_kill": heldBeforeKill,
            "dock_hid_after_sigkill": hidAfterKill,
            "dock_hid_after_apple_menu": hidAfterMenu,
            "dock_hid_after_dock_hover": hidAfterDockHover,
        ])
        r.note("P1C.7c[tilesize_rounded SIGKILL]: heldBefore=\(heldBeforeKill) hidAfterKill9=\(hidAfterKill) hidAfterAppleMenu=\(hidAfterMenu) hidAfterDockHover=\(hidAfterDockHover)")
        if !hidAfterDockHover {
            try restartDockAndWait()
        }
        writeProbeMode(nil)
        try r.relaunchKeeping(r.s.libraryURL)
    }

    // 8. AXList AXFocused = true (DockKeyFocus overrideShowType = 0x20)
    do {
        writeProbeMode(nil)
        try r.baseline(Env(autohide: true, orientation: .bottom, magnification: false))
        try r.input.move(to: probeAway, duration: 0.04)
        try waitForDockHidden(2.5)
        let m = r.mark()
        _ = try r.clickDock()
        _ = try r.expectShow("dock", since: m)
        try pause(0.08)
        guard let list = dockAXList(), let base = AX.frame(list), let shelf = shelfBounds() else {
            throw DriveError.setup("P1C.8 missing dock list or shelf")
        }
        let setErr = AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let focusedPIDAfterSet = World.focusedPID()
        try r.input.move(to: CGPoint(x: shelf.midX, y: shelf.midY), duration: 0.1)
        let hold = sampleDockAxis(list, seconds: 1.5, baseline: base, edge: .bottom)
        try r.input.press("esc")
        try pause(0.25)
        let shelfClosedOnEsc = !isShelfOpen()
        _ = AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanFalse)
        let hidAfter = try closeAndWaitHidden()
        r.record("p1c-ax-list-focused", [
            "ax_set_rc": Int(setErr.rawValue),
            "focused_pid_after_set": focusedPIDAfterSet ?? NSNull(),
            "dock_pid": World.dockPID ?? NSNull(),
            "hotbar_pid": r.targetPID,
            "hold": hold.json,
            "shelf_closed_on_escape": shelfClosedOnEsc,
            "hid_after_clear": hidAfter,
        ])
        r.note("P1C.8[AXList AXFocused]: setRC=\(setErr.rawValue) focusedPID=\(focusedPIDAfterSet ?? -1) (dock=\(World.dockPID ?? -1) hotbar=\(r.targetPID)) stayedUp=\(hold.stayedUp) escClosedShelf=\(shelfClosedOnEsc) hidAfter=\(hidAfter)")
    }

    if let logText = try? String(contentsOfFile: probeLogPath, encoding: .utf8) {
        let lines = logText.split(separator: "\n").map(String.init)
        r.record("p1c-probe-app-log", ["line_count": lines.count, "lines": lines])
    }

    r.check("spike P1C completed final Part A checks", true, "7b, 7c, and 8 recorded")
}

let dockSpikeCases: [Case] = [dockUpProbe, launchBounceProbe, dockUpDeepDiveProbe, launchBounceBenchCase, dockUpFinalChecks]

