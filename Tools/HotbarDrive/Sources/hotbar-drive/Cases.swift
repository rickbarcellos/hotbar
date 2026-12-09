import AppKit

/// One row of the S2 checklist (03_build/spikes/s2_focus_spaces/CHECKLIST.md), keyed by its id.
struct Case {
    let id: String
    let feature: String
    let title: String
    var env = Env()
    /// A reason this Mac can't run the case, checked before baseline.
    var blocked: (@MainActor (Run) -> String?)?
    let body: @MainActor (Run) throws -> Void

    init(_ id: String, _ feature: String, _ title: String, env: Env = Env(), blocked: (@MainActor (Run) -> String?)? = nil, body: @escaping @MainActor (Run) throws -> Void) {
        self.id = id
        self.feature = feature
        self.title = title
        self.env = env
        self.blocked = blocked
        self.body = body
    }
}

private let textEdit = "com.apple.TextEdit"

private func spotlightShortcutOn() -> Bool {
    let keys = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any]
    return (keys?["64"] as? [String: Any])?["enabled"] as? Bool ?? true
}

private func indexed(_ r: Run) -> Bool {
    shell("/usr/bin/mdfind", ["-name", r.s.appURL.lastPathComponent]).out.contains(r.s.app)
}

private let calculator = "com.apple.calculator"

private func noCalculator(_ r: Run) -> String? {
    r.calculatorIndex == nil ? "Calculator is not on this run's page; \(Fixture.calculator) is missing on this Mac" : nil
}

private func standInOrNoCalculator(_ r: Run) -> String? {
    r.isStandIn ? "the stand-in logs no press or launch lines" : noCalculator(r)
}

private func fewerThanTenIcons(_ r: Run) -> String? {
    r.isStandIn ? "the stand-in shows no name labels" : r.page.count < 10 ? "the fixture page has \(r.page.count) apps on this Mac; H1 hovers cells 8 and 9" : nil
}

private func ms(_ from: UInt64, _ to: UInt64?) -> Double? {
    to.map { (Double($0) - Double(from)) / 1e6 }
}

private func needsTwoDisplays(_ r: Run) -> String? {
    World.displays().count >= 2 ? nil : "needs a second display; one is connected"
}

/// Opens with `open`, presses Esc, types, and expects the letters in TextEdit.
private func escReturnsFocus(_ r: Run, open: (Run, Int) throws -> Void, letters: String) throws {
    let before = r.text()
    let m = r.mark()
    try open(r, m)
    try pause(0.3)
    let m2 = r.mark()
    try r.esc()
    try r.expectHide("esc", since: m2)
    try r.expectFront(textEdit, "TextEdit in front after Esc")
    try r.type(letters)
    try pause(0.3)
    r.check("outside: the letters land in TextEdit", r.text() == before + letters, "text ends with \(String(r.text().suffix(12)).debugDescription)")
}

/// B2: the desktop click closes the shelf and a Dock click right behind it reopens. The Dock item is found
/// before the desktop click, so no Accessibility read sits between the two clicks.
private func noSwallowAfterDesktopClick(_ r: Run) throws {
    let m = r.mark()
    try r.shortcut()
    try r.expectShow("hotkey", since: m)
    try pause(0.3)
    let p = try r.freeDesktopPoint()
    let dock = try r.dockTarget()
    let m2 = r.mark()
    try r.click(p, on: .desktop)
    let up = nowNs()
    try r.clickDock(at: dock)
    r.note(String(format: "harness: the Dock click's mouse-up came %.0f ms after the desktop click's", Double(nowNs() - up) / 1e6))
    let hide = try r.next("hide", since: m2)
    r.check("app log: the desktop click closed it (outside_click)", hide.map { $0.reason == "outside_click" }, hide?.summary ?? "no hide")
    let trigger = try r.next("trigger", since: m2) { $0.trigger == "dock" }
    let gap = hide.flatMap { h in trigger.map { Double($0.tNs &- h.tNs) / 1e6 } }
    r.check("the Dock reopen arrived within 500 ms of the outside click", gap.map { $0 < 500 }, "\(gap.map { String(format: "%.0f ms", $0) } ?? "-")")
    try r.expectShow("dock", since: m2)
    try r.close()
}

private func noSpaceSwitch(_ r: Run, since m: Int, spaces: [String: Int], wait: Double = 0.6) throws {
    r.check("app log: no space_changed", try r.none("space_changed", since: m, for: wait))
    if let open = r.openState(since: m) {
        r.note("on_active_space while open: \(open.onActiveSpace). NSWindow.isOnActiveSpace can read false for the .canJoinAllSpaces panel right after a Space switch while the window server shows it, so it is not a pass condition.")
    }
    r.check("outside: no Space switch on any display", Spaces.current() == spaces, "before \(spaces) after \(Spaces.current())")
}

/// C cases: a non-Dock reopen anchors like the shortcut (same frame) and never at the pointer.
private func anchoredLikeShortcut(_ r: Run, _ e: StateEvent?) throws {
    let pointer = Input.pointer()
    r.check("not anchored at the pointer", e.map { abs($0.cg.midX - pointer.x) > 4 }, "shelf midX \(e?.cg.midX ?? 0), pointer x \(pointer.x)")
    try r.close()
    let m = r.mark()
    try r.shortcut()
    let s = try r.expectShow("hotkey", since: m)
    r.sameFrame("anchored like the shortcut: same frame as a shortcut open at the same pointer", e, s)
    try r.close()
}

private func sideDock(_ id: String, _ edge: DockEdge) -> Case {
    Case(id, "dock-click", "Dock on the \(edge.rawValue): opens beside the Dock at the click height; the shortcut reuses that point", env: Env(orientation: edge)) { r in
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        r.checkBesideDock(e, c)
        try r.close()
        let m2 = r.mark()
        try r.shortcut()
        let s = try r.expectShow("hotkey", since: m2)
        r.sameFrame("the shortcut reuses the Dock-click point", e, s)
        try r.close()
    }
}

let cases: [Case] = [
    Case("A1", "shortcut", "Shortcut opens with no focus theft") { r in
        let spaces = Spaces.current()
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        r.check("app log: frontmost at show is TextEdit", e.map { $0.frontmost == textEdit }, e?.frontmost ?? "")
        try pause(0.6)
        let open = r.openState(since: m)
        r.check("app log: TextEdit still frontmost while open", open.map { $0.frontmost == textEdit }, open?.summary ?? "")
        if let open { r.note("app_active while open: \(open.appActive). AppKit reports the app active whenever the non-activating panel is key, which A2 needs, so it is not a pass condition.") }
        r.expectFrontNow(textEdit, "TextEdit keeps the menu bar")
        r.check("app log: the app never became frontmost", try r.none("app_activated", since: m, for: 0) { $0.frontmost == r.s.bundleID })
        r.check("outside: no Space switch", Spaces.current() == spaces)
        try r.close()
    },
    Case("A2", "shortcut", "Keys go to the shelf while it is open") { r in
        let before = r.text()
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        try pause(0.3)
        let open = r.openState(since: m)
        r.check("app log: shelf is key before typing", open.map(\.panelKey), open?.summary ?? (e == nil ? "no show" : ""))
        let typed = r.tsvCount("typed")
        try r.type("q")
        try pause(0.4)
        r.check("outside: TextEdit text unchanged", r.text() == before, "\(before.count) chars before, \(r.text().count) after")
        r.check("app log: shelf still open", try r.none("hide", since: m, for: 0))
        if let typed {
            r.check("stand-in TSV logged typed (S2 only)", r.tsvCount("typed").map { $0 > typed })
        }
        try r.close()
    },
    Case("A3", "shortcut", "Esc returns focus") { r in
        try escReturnsFocus(r, open: { r, m in try r.shortcut(); try r.expectShow("hotkey", since: m) }, letters: "abc")
    },
    Case("A4", "shortcut", "The same shortcut closes") { r in
        let m = r.mark()
        try r.shortcut()
        try r.expectShow("hotkey", since: m)
        try pause(0.4)
        r.expectFrontNow(textEdit, "TextEdit in front while open")
        let m2 = r.mark()
        try r.shortcut()
        try r.expectHide("same_trigger", since: m2)
        r.check("app log: the app never became frontmost", try r.none("app_activated", since: m, for: 0) { $0.frontmost == r.s.bundleID })
        try pause(0.4)
        r.expectFrontNow(textEdit, "TextEdit in front after close")
    },
    Case("A5", "dock-click", "Dock click opens above the icon") { r in
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        r.checkBesideDock(e, c)
        try r.expectFront(r.s.bundleID, "the app takes the menu bar (expected after a Dock click)")
        try r.close()
    },
    Case("A6", "dock-click", "Dock click again closes and hands focus back") { r in
        let m = r.mark()
        _ = try r.clickDock()
        try r.expectShow("dock", since: m)
        try pause(0.5)
        let m2 = r.mark()
        _ = try r.clickDock()
        try r.expectHide(nil, since: m2)
        r.check("app log: no reopen within 1 s", try r.none("show", since: m2, for: 1.0), r.events(since: m2).map(\.summary).joined(separator: " | "))
        try r.expectFront(textEdit, "TextEdit in front again")
    },
    Case("A7", "dock-click", "Esc after a Dock click returns focus") { r in
        try escReturnsFocus(r, open: { r, m in _ = try r.clickDock(); try r.expectShow("dock", since: m) }, letters: "def")
    },
    Case("A8", "outside-click", "An outside click closes and TextEdit keeps focus") { r in
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        let m2 = r.mark()
        try r.clickTextEdit(avoiding: e?.cg)
        try r.expectHide("outside_click", since: m2)
        try pause(0.4)
        r.expectFrontNow(textEdit, "TextEdit keeps focus")
        r.check("outside: keyboard focus in TextEdit", World.focusedPID() == r.textPID, "\(World.focused())")
    },
    Case("A9", "launch", "An icon darkens on mouse-down and launches on mouse-up, also when its app is already running", blocked: standInOrNoCalculator) { r in
        let icon = r.calculatorIndex ?? 0
        try r.launching([calculator]) {
            let m = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: m)
            try pause(0.3)
            let m2 = r.mark()
            try r.pressShelfIcon(icon, e)
            let press = try r.next("press", since: m2)
            r.check("app log: press on Calculator", r.dry ? nil : press?.app == calculator, press?.summary ?? "no press within 1.5 s; saw \(r.events(since: m2).map(\.summary))")
            r.check("app log: nothing launches while the button is held", try r.none("launch", since: m2, for: 0.5))
            r.observe("button held")
            r.check("outside: the shelf stays open while the button is held", r.dry ? nil : r.shelfWindow(e) != nil, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
            let m3 = r.mark()
            try r.releaseMouse()
            let launch = try r.next("launch", since: m3)
            r.check("app log: launch Calculator on mouse-up", r.dry ? nil : launch?.app == calculator, launch?.summary ?? "no launch within 1.5 s; saw \(r.events(since: m3).map(\.summary))")
            let hide = try r.expectHide("launch", since: m3)
            r.check("app log: the launch goes out before the shelf closes", r.dry ? nil : (launch?.tNs ?? .max) <= (hide?.tNs ?? 0),
                    "launch at \(launch?.tNs ?? 0), hide at \(hide?.tNs ?? 0)")
            try r.expectFront(calculator, "Calculator comes to the front", timeout: 5)
            try pause(0.5)
            try r.clickTextEdit(avoiding: nil)
            try r.expectFront(textEdit, "TextEdit back in front, Calculator still running")
            let m4 = r.mark()
            try r.shortcut()
            let e2 = try r.expectShow("hotkey", since: m4)
            let m5 = r.mark()
            try r.clickShelfIcon(icon, e2)
            try r.expectHide("launch", since: m5)
            try r.expectFront(calculator, "the running Calculator comes to the front", timeout: 3)
            try pause(0.5)
            try r.clickTextEdit(avoiding: nil)
            try r.expectFront(textEdit, "TextEdit in front before the Dock click")
            let m6 = r.mark()
            _ = try r.clickDock()
            let e3 = try r.expectShow("dock", since: m6)
            try pause(0.3)
            let m7 = r.mark()
            try r.clickShelfIcon(icon, e3)
            try r.expectHide("launch", since: m7)
            try r.expectFront(calculator, "from a Dock-opened shelf, the running Calculator comes to the front", timeout: 3)
            try pause(1.0)
            r.expectFrontNow(calculator, "Calculator stays in front")
        }
    },
    Case("B1", "dock-click", "Reopen swallow: a Dock click while open closes and stays closed") { r in
        let m = r.mark()
        try r.shortcut()
        try r.expectShow("hotkey", since: m)
        try pause(0.3)
        let m2 = r.mark()
        _ = try r.clickDock()
        try r.expectHide(nil, since: m2)
        r.check("stays closed: no show within 1 s", try r.none("show", since: m2, for: 1.0), r.events(since: m2).map(\.summary).joined(separator: " | "))
    },
    Case("B2", "dock-click", "No swallow after an outside click away from the Dock band", env: Env(autohide: false, clickRevealsDesktop: false)) { r in
        try noSwallowAfterDesktopClick(r)
    },
    Case("B3", "dock-click", "Magnified Dock icons stay under the shelf", env: Env(magnification: true)) { r in
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        try pause(0.3)
        var problems: [String] = []
        let n = 14
        for i in 0...n {
            let t = Double(i) / Double(n)
            let p = c.edge == .bottom
                ? CGPoint(x: c.list.minX + 20 + (c.list.width - 40) * t, y: c.point.y)
                : CGPoint(x: c.point.x, y: c.list.minY + 20 + (c.list.height - 40) * t)
            try r.input.move(to: p, duration: 0.06)
            try pause(0.08)
            guard !r.dry else { continue }
            guard let shelf = r.shelfWindow(e) else {
                problems.append("step \(i): shelf window missing")
                continue
            }
            let wins = World.windows()
            let shelfIndex = wins.firstIndex { $0.id == shelf.id } ?? Int.max
            for (i2, w) in wins.enumerated() where w.pid == World.dockPID && w.bounds.intersects(shelf.bounds) && i2 < shelfIndex {
                problems.append("step \(i): Dock window \(w.id) layer \(w.layer) above the shelf (layer \(shelf.layer))")
            }
        }
        r.check("outside: the shelf stays in front of every Dock window it overlaps through a sweep of the magnified Dock", problems.isEmpty,
                problems.isEmpty ? "\(n + 1) pointer positions, shelf frontmost each time" : problems.joined(separator: "; "))
        r.note("Window-server stacking, not pixels: screen capture is not permitted on this Mac.")
        try r.close()
    },
    Case("B4", "dock-click", "Auto-hidden Dock: Dock click sits above it; after it hides the shortcut reuses that point", env: Env(autohide: true)) { r in
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        r.checkBesideDock(e, c)
        try r.close()
        try r.parkPointer()
        r.check("outside: the Dock hides again", r.dry ? nil : try waitUntil(4) { World.dock()?.revealed == false })
        let m2 = r.mark()
        try r.shortcut()
        let s = try r.expectShow("hotkey", since: m2)
        r.sameFrame("the shortcut reuses the last Dock-click point", e, s)
        try r.close()
    },
    sideDock("B5", .left),
    sideDock("B6", .right),
    Case("C1", "reopen", "Finder: double-clicking the running app anchors like the shortcut") { r in
        let name = r.s.appURL.deletingPathExtension().lastPathComponent
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier else {
            throw DriveError.setup("Finder is not running")
        }
        let app = AXUIElementCreateApplication(finder)
        let before = Set((AX.get(app, kAXWindowsAttribute) as [AXUIElement]?)?.compactMap { AX.get($0, kAXTitleAttribute) as String? } ?? [])
        r.record("action", ["open": "-R \(r.s.app)"])
        var item: CGRect?
        var window: AXUIElement?
        if !r.dry {
            _ = shell("/usr/bin/open", ["-R", r.s.app])
            _ = try waitUntil(4) {
                window = AX.get(app, kAXFocusedWindowAttribute)
                let hit = window.flatMap { w in
                    AX.find(w, depth: 14) { el in
                        let label = (AX.get(el, kAXTitleAttribute) as String?) ?? (AX.get(el, kAXFilenameAttribute) as String?) ?? (AX.get(el, kAXValueAttribute) as String?) ?? ""
                        return (label == name || label == name + ".app") && AX.role(el) != "AXWindow"
                    }
                }
                item = hit.flatMap { AX.frame($0) }
                return item != nil
            }
        }
        defer {
            if let w = window, let title: String = AX.get(w, kAXTitleAttribute), !before.contains(title), let close: AXUIElement = AX.get(w, kAXCloseButtonAttribute) {
                AX.press(close)
            }
        }
        guard let frame = item ?? (r.dry ? .zero : nil) else { throw DriveError.setup("Finder revealed no item named \(name)") }
        let m = r.mark()
        try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .finder, count: 2)
        let e = try r.expectShow("reopen_other", since: m)
        try anchoredLikeShortcut(r, e)
    },
    Case("C2", "reopen", "Spotlight reopen", blocked: { r in
        var why: [String] = []
        if !spotlightShortcutOn() { why.append("Spotlight's \u{2318}Space is off on this Mac (symbolic hotkey 64 disabled)") }
        if !indexed(r) { why.append("\(r.s.appURL.lastPathComponent) is not in the Spotlight index (mdfind -name finds nothing)") }
        return why.isEmpty ? "not automated yet" : why.joined(separator: " and ")
    }) { _ in },
    Case("C3", "reopen", "Apps (Launchpad) reopen", blocked: { r in
        indexed(r) ? "not automated yet" : "Apps lists apps from the Spotlight index and \(r.s.appURL.lastPathComponent) is not in it (mdfind -name finds nothing)"
    }) { _ in },
    Case("C4", "reopen", "open -a anchors like the shortcut") { r in
        try r.parkPointer()
        let m = r.mark()
        r.record("action", ["open": "-a \(r.s.app)"])
        if !r.dry { _ = shell("/usr/bin/open", ["-a", r.s.app]) }
        let e = try r.expectShow("reopen_other", since: m)
        try anchoredLikeShortcut(r, e)
    },
    Case("D1", "spaces", "Shortcut over a full-screen app: no Space switch, app keeps the menu bar", env: Env(fullScreen: true)) { r in
        let spaces = Spaces.current()
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        try noSpaceSwitch(r, since: m, spaces: spaces)
        r.expectFrontNow(textEdit, "full-screen TextEdit keeps the menu bar")
        try r.close()
    },
    Case("D2", "spaces", "Esc returns focus to the full-screen app", env: Env(fullScreen: true)) { r in
        try escReturnsFocus(r, open: { r, m in try r.shortcut(); try r.expectShow("hotkey", since: m) }, letters: "ghi")
    },
    Case("D3", "spaces", "Dock click in full screen opens in that Space", env: Env(fullScreen: true)) { r in
        let spaces = Spaces.current()
        let m = r.mark()
        _ = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        try noSpaceSwitch(r, since: m, spaces: spaces, wait: 0.8)
        try r.close()
    },
    Case("D4", "spaces", "Closing after a full-screen Dock click stays in that Space", env: Env(fullScreen: true)) { r in
        let spaces = Spaces.current()
        let m = r.mark()
        _ = try r.clickDock()
        try r.expectShow("dock", since: m)
        try pause(0.4)
        let m2 = r.mark()
        _ = try r.clickDock()
        try r.expectHide(nil, since: m2)
        try noSpaceSwitch(r, since: m, spaces: spaces, wait: 0.8)
        try r.expectFront(textEdit, "full-screen TextEdit in front")
    },
    Case("E1", "spaces", "Shortcut on another desktop: shelf appears there, no switch") { r in
        let sw = try r.switchDesktop()
        do {
            let spaces = Spaces.current()
            let m = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: m)
                try noSpaceSwitch(r, since: m, spaces: spaces)
            try r.close()
        } catch {
            try? r.switchBack(sw)
            throw error
        }
        try r.switchBack(sw)
    },
    Case("E2", "spaces", "Dock click on another desktop: no jump back") { r in
        let sw = try r.switchDesktop()
        do {
            let spaces = Spaces.current()
            let m = r.mark()
            _ = try r.clickDock()
            let e = try r.expectShow("dock", since: m)
                try noSpaceSwitch(r, since: m, spaces: spaces, wait: 1.0)
            try r.close()
            try pause(0.6)
            r.note("After Esc on the other desktop: Spaces \(Spaces.current() == spaces ? "unchanged" : "changed to \(Spaces.current())"), frontmost \(World.frontmost()?.bundle ?? "?").")
        } catch {
            try? r.switchBack(sw)
            throw error
        }
        try r.switchBack(sw)
    },
    Case("F1", "stage-manager", "Stage Manager: the shortcut leaves the stage and focus alone", env: Env(stageManager: true)) { r in
        try r.requireStageManager()
        let spaces = Spaces.current()
        let bounds = r.textEditBounds()
        let m = r.mark()
        try r.shortcut()
        try r.expectShow("hotkey", since: m)
        try pause(0.6)
        r.expectFrontNow(textEdit, "the staged app keeps focus")
        r.check("outside: the stage doesn't change (TextEdit window frame unchanged)", r.textEditBounds() == bounds, "\(bounds.map(rect) ?? []) -> \(r.textEditBounds().map(rect) ?? [])")
        r.check("outside: no Space switch", Spaces.current() == spaces)
        try r.close()
    },
    Case("F2", "stage-manager", "Stage Manager: Dock click keeps the stage; closing hands focus back", env: Env(stageManager: true)) { r in
        try r.requireStageManager()
        let bounds = r.textEditBounds()
        let m = r.mark()
        _ = try r.clickDock()
        try r.expectShow("dock", since: m)
        try pause(0.6)
        r.check("outside: the current stage stays (TextEdit window frame unchanged)", r.textEditBounds() == bounds, "\(bounds.map(rect) ?? []) -> \(r.textEditBounds().map(rect) ?? [])")
        let m2 = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m2)
        try r.expectFront(textEdit, "closing hands focus back to the staged app")
    },
    Case("F3", "stage-manager", "Stage Manager: launch from the shelf", env: Env(stageManager: true), blocked: noCalculator) { r in
        try r.requireStageManager()
        try r.launching([calculator]) {
            let bounds = r.textEditBounds()
            let m = r.mark()
            try r.shortcut()
            let e = try r.expectShow("hotkey", since: m)
            let m2 = r.mark()
            try r.clickShelfIcon(r.calculatorIndex ?? 0, e)
            try r.expectHide("launch", since: m2)
            try r.expectFront(calculator, "Calculator comes to the front", timeout: 5)
            try pause(1.0)
            let calc = NSRunningApplication.runningApplications(withBundleIdentifier: calculator).first?.processIdentifier ?? 0
            r.note("Stage Manager after the launch: TextEdit window \(bounds.map(rect) ?? []) -> \(r.textEditBounds().map(rect) ?? []), Calculator windows \(World.windows(pid: calc).filter { $0.layer == 0 }.map { rect($0.bounds) }).")
        }
    },
    Case("G1", "displays", "Shortcut with the pointer on the external opens there", blocked: needsTwoDisplays) { r in
        let ext = try r.external()
        try r.input.move(to: r.center(ext), duration: 0.3)
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        r.check("app log: shelf on the external display", e.map { $0.screen == ext.id }, "screen \(e?.screen ?? 0), external \(ext.id)")
        r.check("outside: shelf window inside the external's bounds", r.shelfWindow(e).map { ext.bounds.contains($0.bounds) })
        try r.close()
    },
    Case("G2", "displays", "Dock on the external: opens above the clicked icon there", blocked: needsTwoDisplays) { r in
        let ext = try r.external()
        try r.moveDock(to: ext)
        let m = r.mark()
        let c = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        r.check("app log: shelf on the external display", e.map { $0.screen == ext.id }, "screen \(e?.screen ?? 0), external \(ext.id)")
        r.checkBesideDock(e, c)
        try r.close()
        try r.restoreDockHost()
    },
    Case("G3", "displays", "Anchors per display", blocked: needsTwoDisplays) { r in
        let ext = try r.external()
        guard let builtin = r.builtin else { throw DriveError.setup("no built-in display") }
        try r.moveDock(to: ext)
        let m = r.mark()
        _ = try r.clickDock()
        let d = try r.expectShow("dock", since: m)
        try r.close()
        try r.input.move(to: r.center(ext), duration: 0.3)
        let m2 = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m2)
        r.sameFrame("the shortcut on the external reuses its Dock-click point", d, e)
        try r.close()
        try r.restoreDockHost()
        try r.input.move(to: r.center(builtin), duration: 0.3)
        let own = r.events(since: 0).last { $0.event == "show" && $0.trigger == "dock" && $0.screen == builtin.id }
        let m3 = r.mark()
        try r.shortcut()
        let b = try r.expectShow("hotkey", since: m3)
        r.check("app log: the shortcut on the built-in opens there", b.map { $0.screen == builtin.id })
        if let own {
            r.sameFrame("the built-in reuses its own Dock-click point", own, b)
        } else {
            r.check("the built-in uses its Dock midpoint", b.map { abs($0.cg.midX - builtin.bounds.midX) <= 2 }, "shelf midX \(b?.cg.midX ?? 0), display midX \(builtin.bounds.midX)")
        }
        try r.close()
    },
    Case("G4", "displays", "Full screen on one display, shortcut on the other: no Space switch", env: Env(fullScreen: true), blocked: needsTwoDisplays) { r in
        let ext = try r.external()
        try r.input.move(to: r.center(ext), duration: 0.3)
        let spaces = Spaces.current()
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        r.check("app log: shelf on the other display", e.map { $0.screen == ext.id })
        try noSpaceSwitch(r, since: m, spaces: spaces)
        try r.close()
    },
    Case("G5", "displays", "Display change while running", blocked: { _ in
        "needs a display unplugged or rearranged mid-run; unplugging is physical and rearranging changes a setting outside the run's snapshot"
    }) { _ in },
    Case("H1", "icons", "Resting on an icon shows its name after about half a second, then at once on the next icon", blocked: fewerThanTenIcons) { r in
        let page = r.page
        func name(_ i: Int) -> String { URL(fileURLWithPath: page[i].path).deletingPathExtension().lastPathComponent }
        let m = r.mark()
        try r.shortcut()
        let e = try r.expectShow("hotkey", since: m)
        try r.hoverShelfHeader(e)
        try pause(0.8)
        let m2 = r.mark()
        let arrived = nowNs()
        try r.hoverShelfIcon(8, e)
        r.check("app log: no name label in the first 300 ms", try r.none("label", since: m2, for: 0.3))
        let first = try r.next("label", since: m2, timeout: 1.5)
        let wait = ms(arrived, first?.tNs)
        r.check("app log: \(name(8))'s label after about 500 ms", r.dry ? nil : first?.app == page[8].bundleID && (300...1000).contains(wait ?? 0),
                "after \(wait.map { String(format: "%.0f ms", $0) } ?? "never"): \(first?.summary ?? "no label")")
        r.observe("name label")
        let m3 = r.mark()
        let moved = nowNs()
        try r.hoverShelfIcon(9, e)
        let second = try r.next("label", since: m3, timeout: 1.0)
        let lag = ms(moved, second?.tNs)
        r.check("app log: \(name(9))'s label at once", r.dry ? nil : second?.app == page[9].bundleID && (lag ?? .infinity) < 250,
                "after \(lag.map { String(format: "%.0f ms", $0) } ?? "never"): \(second?.summary ?? "no label")")
        r.observe("next name label")
        let m4 = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m4)
    },
]
