import AppKit

/// One element of a Hotbar window's AX tree, read once.
struct Control {
    let role: String
    /// The title, description or identifier, as VoiceOver names it.
    let label: String
    /// The value as text: a field's text, a static text's string, a slider's number.
    let value: String
    let enabled: Bool
    let frame: CGRect
    /// A text field's placeholder (AXPlaceholderValue), empty for every other role.
    var placeholder = ""
    var selected = false

    var mid: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    var summary: String { "\(role) \(label.debugDescription)\(value.isEmpty ? "" : " = \(value.debugDescription)")\(placeholder.isEmpty ? "" : " placeholder \(placeholder.debugDescription)")\(enabled ? "" : " (disabled)")" }
    func names(_ text: String) -> Bool { label == text || value == text }
}

/// One of Hotbar's AX windows, with its controls.
struct HotbarWindow {
    let ax: AXUIElement
    let title: String
    let frame: CGRect
    let controls: [Control]

    /// The first control named text, preferring buttons and other controls over static text that only shows it.
    func control(_ text: String, roles: Set<String>? = nil) -> Control? {
        let hits = controls.filter { $0.names(text) && (roles?.contains($0.role) ?? true) }
        return hits.first { $0.role != kAXStaticTextRole } ?? hits.first
    }

    func control(where match: (Control) -> Bool) -> Control? { controls.first(where: match) }
    func has(_ text: String) -> Bool { controls.contains { $0.names(text) } }
    /// What each control says: its label and, when different, its value (an alert's static text can carry an AX
    /// identifier as its label and the words as its value).
    var texts: [String] { controls.flatMap { $0.value == $0.label ? [$0.label] : [$0.label, $0.value] }.filter { !$0.isEmpty } }
}

/// The toolbar tabs that mark the Settings window (Paper 9a to 9c).
let settingsTabs = ["General", "Pages", "Shortcuts"]

extension Run {
    static func controls(_ root: AXUIElement, depth: Int = 20) -> [Control] {
        AX.all(root, depth: depth) { AX.role($0) != kAXWindowRole }.compactMap { el in
            guard let frame = AX.frame(el) else { return nil }
            let value: AnyObject? = AX.get(el, kAXValueAttribute)
            let text = value.map { ($0 as? String) ?? (($0 as? NSNumber).map { "\($0)" } ?? "") } ?? ""
            let role = AX.role(el)
            let placeholder = role == kAXTextFieldRole ? (AX.get(el, kAXPlaceholderValueAttribute) as String?) ?? "" : ""
            return Control(role: role, label: AX.label(el), value: text, enabled: (AX.get(el, kAXEnabledAttribute) as Bool?) ?? true, frame: frame, placeholder: placeholder,
                           selected: (AX.get(el, kAXSelectedAttribute) as Bool?) ?? false)
        }
    }

    /// Hotbar's AX windows (the shelf, popovers, Settings, Feedback) and their sheets (an alert over Settings), its
    /// menu bar left out. A sheet can sit among the app's children, under its window, or only be the focused window.
    var hotbarWindows: [HotbarWindow] {
        let roles: Set<String> = [kAXWindowRole, kAXSheetRole]
        let focused: AXUIElement? = AX.get(AXUIElementCreateApplication(targetPID), kAXFocusedWindowAttribute)
        var found: [AXUIElement] = []
        for w in targetWindows + (focused.map { [$0] } ?? []) where roles.contains(AX.role(w)) {
            for e in [w] + AX.children(w).filter({ AX.role($0) == kAXSheetRole }) where !found.contains(where: { CFEqual($0, e) }) {
                found.append(e)
            }
        }
        return found.compactMap { w in
            AX.frame(w).map { HotbarWindow(ax: w, title: AX.get(w, kAXTitleAttribute) ?? "", frame: $0, controls: Self.controls(w)) }
        }
    }

    /// The Settings window: the one with the General, Pages and Shortcuts tabs.
    var settingsWindow: HotbarWindow? { hotbarWindows.first(where: isSettings) }

    private func isSettings(_ w: HotbarWindow) -> Bool { settingsTabs.allSatisfy(w.has) }

    /// The Feedback window, titled Feedback (Paper 13, 13b).
    var feedbackWindow: HotbarWindow? { hotbarWindows.first { $0.title == "Feedback" && !isSettings($0) } }

    /// The shelf's AX window at the logged frame.
    func shelfAX(_ e: StateEvent?) -> HotbarWindow? {
        guard let want = e?.cg else { return nil }
        return hotbarWindows.first { abs($0.frame.minX - want.minX) <= 2 && abs($0.frame.minY - want.minY) <= 2 && abs($0.frame.width - want.width) <= 2 }
    }

    /// The CGWindowList window of the target at a window's AX frame.
    func cgWindow(_ w: HotbarWindow?) -> Win? {
        guard let f = w?.frame else { return nil }
        return World.windows(pid: targetPID).first { abs($0.bounds.minX - f.minX) <= 2 && abs($0.bounds.minY - f.minY) <= 2 && abs($0.bounds.width - f.width) <= 2 }
    }

    /// Waits for one of Hotbar's windows and checks it from both sides: the AX window and the CG window at its frame.
    @discardableResult
    func expectWindow(_ name: String, timeout: Double = 2, _ find: () -> HotbarWindow?) throws -> HotbarWindow? {
        var w: HotbarWindow?
        let shown = dry ? nil : try waitUntil(timeout) {
            w = find()
            return w.flatMap(cgWindow) != nil
        }
        let cg = cgWindow(w)
        check("outside: Hotbar's \(name) window on screen", shown, cg.map { "window \($0.id) layer \($0.layer) at \(rect($0.bounds)), AX title \(w?.title.debugDescription ?? "")" }
              ?? "AX windows \(hotbarWindows.map { "\($0.title.debugDescription) at \(rect($0.frame))" }), target windows \(World.windows(pid: targetPID).map(\.json))")
        observe("\(name) window")
        return w
    }

    /// The window is gone from Hotbar's AX tree and from the screen.
    func expectWindowGone(_ name: String, _ before: HotbarWindow?, _ find: () -> HotbarWindow?) throws {
        let gone = dry ? nil : try waitUntil(1.5) { find() == nil && (before.flatMap(cgWindow) == nil) }
        check("outside: the \(name) window is gone", gone, "AX windows \(hotbarWindows.map { "\($0.title.debugDescription) at \(rect($0.frame))" })")
    }

    /// A real click on a control, x of the way across it (the middle by default). Returns false, after recording what the
    /// window holds, when there is no such control.
    @discardableResult
    func click(_ c: Control?, _ what: String, in w: HotbarWindow?, on target: ClickTarget, x: Double = 0.5) throws -> Bool {
        guard let c else {
            if dry { record("would-click", ["control": what]); return true }
            record("no-control", ["control": what, "window": w?.title ?? "none", "controls": w?.controls.filter { !$0.label.isEmpty || !$0.value.isEmpty }.prefix(80).map(\.summary) ?? []])
            check("AX: \(what) is there to click", false, "no such control; see the no-control step")
            return false
        }
        record("control", ["control": what, "found": c.summary, "frame": rect(c.frame)])
        try click(CGPoint(x: c.frame.minX + c.frame.width * x, y: c.frame.midY), on: target)
        return true
    }

    /// Clicks a window's close button, as a user closes Settings.
    func closeWindow(_ w: HotbarWindow?, _ name: String) throws {
        guard let w else {
            if dry { record("would-close-window", ["window": name]) }
            return
        }
        guard let button: AXUIElement = AX.get(w.ax, kAXCloseButtonAttribute), let f = AX.frame(button) else {
            throw DriveError.setup("the \(name) window has no close button")
        }
        try click(CGPoint(x: f.midX, y: f.midY), on: .window)
    }

    /// An item of the menu bar by title, Hotbar's unless pid names another app, while that app is the menu-bar app.
    func menuBarItem(_ title: String, pid: Int32? = nil) -> (el: AXUIElement, frame: CGRect)? {
        guard let bar: AXUIElement = AX.get(AXUIElementCreateApplication(pid ?? targetPID), kAXMenuBarAttribute) else { return nil }
        return AX.children(bar).lazy.compactMap { el in
            (AX.get(el, kAXTitleAttribute) as String?) == title ? AX.frame(el).map { (el, $0) } : nil
        }.first
    }

    /// The items of an open menu-bar menu, in order.
    func menuBarMenu(_ title: String) -> [PageMenuItem] {
        guard let item = menuBarItem(title)?.el, let menu = AX.children(item).first(where: { AX.role($0) == kAXMenuRole }) else { return [] }
        return AX.children(menu).filter { AX.role($0) == kAXMenuItemRole }.map { el in
            PageMenuItem(title: AX.get(el, kAXTitleAttribute) ?? "", mark: "", key: AX.get(el, kAXMenuItemCmdCharAttribute) ?? "",
                         modifiers: (AX.get(el, kAXMenuItemCmdModifiersAttribute) as NSNumber?)?.intValue ?? -1, frame: AX.frame(el))
        }
    }
}
