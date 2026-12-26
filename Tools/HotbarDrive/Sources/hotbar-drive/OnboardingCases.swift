import AppKit

// MARK: First run (Onboarding, Paper PaA)

let windowTitle = "Welcome to Hotbar"
private let recommended = "\u{2325}\u{21E7} Space"
private let promptTitle = "Updates"
private let updatesKey = "HotbarAutomaticUpdateChecks"
private let lastBuildKey = "HotbarLastBuild"

private func standIn(_ r: Run) -> String? { r.isStandIn ? "the stand-in has no onboarding" : nil }

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private func libraryJSON(_ r: Run) -> [String: Any] {
    (r.libraryBytes.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
}

private func firstPage(_ r: Run) -> [String: Any] { (libraryJSON(r)["pages"] as? [[String: Any]])?.first ?? [:] }

extension Run {
    var onboardingWindow: HotbarWindow? { hotbarWindows.first { $0.title == windowTitle } }
    /// The update window (the question, the news of an update, or both), titled Updates.
    var updatePromptWindow: HotbarWindow? { hotbarWindows.first { $0.title == promptTitle } }
}

/// Hotbar to the front with its onboarding window (or another of its windows) raised, as a user clicking back into it.
/// Launch's baseline leaves TextEdit in front, partly over the window.
@discardableResult
private func front(_ r: Run, _ window: (Run) -> HotbarWindow? = { $0.onboardingWindow }) throws -> HotbarWindow? {
    guard !r.dry else { return nil }
    let app = AXUIElementCreateApplication(r.targetPID)
    AX.set(app, kAXFrontmostAttribute, kCFBooleanTrue)
    if let w = window(r) { AX.perform(w.ax, kAXRaiseAction) }
    _ = try waitUntil(2) { World.frontmost()?.pid == r.targetPID }
    try pause(0.3)
    return window(r)
}

/// A real click on a control of the onboarding window, by its VoiceOver name.
@discardableResult
private func press(_ r: Run, _ name: String, roles: Set<String>? = [kAXButtonRole]) throws -> Bool {
    let w = r.dry ? nil : r.onboardingWindow
    return try r.click(w?.control(name, roles: roles), name, in: w, on: .window)
}

private func control(_ r: Run, _ name: String, roles: Set<String>? = nil) -> Control? {
    r.dry ? nil : r.onboardingWindow?.control(name, roles: roles)
}

/// The step's onboarding_step line and its title in the window.
private func expectStep(_ r: Run, _ step: String, title: String, since m: Int) throws {
    let line = try r.next("onboarding_step", since: m) { $0.reason == step }
    r.check("app log: onboarding_step \(step)", line != nil, line?.summary ?? "no onboarding_step \(step) within 1.5 s; \(saw(r, m))")
    let w = r.dry ? nil : r.onboardingWindow
    r.check("AX: the window shows \(title.debugDescription)", r.dry ? nil : w?.has(title) == true, "texts \(w?.texts.prefix(30) ?? [])")
    r.observe("step \(step)")
}

/// Continue (or Get started, Done) is off until the step has its answer.
private func expectPrimary(_ r: Run, _ title: String, enabled: Bool) {
    let c = control(r, title, roles: [kAXButtonRole])
    r.check("AX: \(title) is \(enabled ? "on" : "off")", r.dry ? nil : c.map { $0.enabled == enabled }, c?.summary ?? "no \(title) button")
}

private func expectAnswer(_ r: Run, _ reason: String, since m: Int) throws {
    let line = try r.next("onboarding_answer", since: m) { $0.reason == reason }
    r.check("app log: onboarding_answer \(reason)", line != nil, line?.summary ?? "no onboarding_answer \(reason) within 1.5 s; \(saw(r, m))")
}

private func expectSaved(_ r: Run, since m: Int) throws {
    let saved = try r.next("saved", since: m, timeout: 2)
    r.check("app log: the library saved", saved != nil, saved?.summary ?? "no saved line; \(saw(r, m))")
}

/// A slider's AX value as a whole percent: "60 percent" as VoiceOver reads it, or a fraction.
private func percent(_ value: String) -> Int? {
    if value.hasSuffix(" percent") { return Int(value.dropLast(" percent".count)) }
    return Double(value).map { Int(($0 * 100).rounded()) }
}

private func toggle(_ r: Run) -> [String: Any]? { libraryJSON(r)["toggleShortcut"] as? [String: Any] }

/// Relaunches on a library that isn't there with an empty preferences domain: a Mac that has never run Hotbar.
/// Checks Welcome opens on its own, writes nothing and assumes no toggle.
private func firstRun(_ r: Run, _ id: String) throws -> URL {
    let m = r.mark()
    let file = try r.relaunch(id, freshDefaults: true) { _ in }
    let opened = try r.next("onboarding_opened", since: m, timeout: 3)
    r.check("app log: onboarding_opened at welcome", opened.map { $0.reason == "welcome" }, opened?.summary ?? "no onboarding_opened within 3 s; \(saw(r, m))")
    let hotkeys = r.dry ? nil : r.events(since: m).last { $0.event == "hotkeys" }
    r.check("app log: no hotkey registered: no toggle and no page shortcut assumed", r.dry ? nil : hotkeys?.index == 0,
            hotkeys?.summary ?? "no hotkeys line")
    r.check("outside: no library file yet", r.dry ? nil : !FileManager.default.fileExists(atPath: file.path), file.path)
    try front(r)
    let w = r.dry ? nil : try r.expectWindow("onboarding") { r.onboardingWindow }
    r.check("AX: Welcome's Get started and the wordmark", r.dry ? nil : w.map { $0.control("Get started", roles: [kAXButtonRole]) != nil && $0.has("hotbar") },
            "texts \(w?.texts.prefix(20) ?? [])")
    r.check("AX: step 1 of 8", r.dry ? nil : w?.has("Step 1 of 8") == true, "texts \(w?.texts.prefix(20) ?? [])")
    r.observe("welcome")
    return file
}

private func getStarted(_ r: Run) throws {
    let m = r.mark()
    try press(r, "Get started")
    try expectStep(r, "shortcut", title: "Shortcuts", since: m)
    let field = control(r, "Shortcut", roles: [kAXButtonRole])
    r.check("AX: the recorder is listening", r.dry ? nil : field?.value == "Recording", field?.summary ?? "no Shortcut field")
    expectPrimary(r, "Continue", enabled: false)
    r.check("AX: Back and Skip are there", r.dry ? nil : control(r, "Back") != nil && control(r, "Skip") != nil, "")
}

/// Use on the Recommended row: the toggle becomes ⌥⇧Space, and Try it waits for the press.
private func useRecommended(_ r: Run) throws {
    let m = r.mark()
    try press(r, "Use \(recommended)")
    try expectAnswer(r, "shortcut_use=\(recommended)", since: m)
    let hotkeys = try r.next("hotkeys", since: m) { ($0.index ?? 0) == 1 }
    r.check("app log: one hotkey now, \u{2325}\u{21E7}Space", hotkeys != nil, hotkeys?.summary ?? saw(r, m))
    try expectSaved(r, since: m)
    r.check("outside: the first page has no shortcut (page shortcuts are opt-in)", r.dry ? nil : firstPage(r)["shortcut"] == nil || firstPage(r)["shortcut"] is NSNull,
            "page \(firstPage(r))")
    let t = toggle(r)
    r.check("outside: the library's toggle is \u{2325}\u{21E7}Space (key code 49, modifiers 6)", r.dry ? nil : (t?["keyCode"] as? Int) == 49 && (t?["modifiers"] as? Int) == 6,
            "toggleShortcut \(t.map { "\($0)" } ?? "none")")
    try pause(0.3)
    r.check("AX: Press it to try.", r.dry ? nil : r.onboardingWindow?.has("Press it to try.") == true, "texts \(r.onboardingWindow?.texts.prefix(30) ?? [])")
    expectPrimary(r, "Continue", enabled: false)
    r.observe("try it")
}

/// Number keys open apps starts with neither side picked; Off is tagged Recommended, and picking it lets Continue on.
private func numberKeysOff(_ r: Run) throws {
    r.check("AX: Number keys open apps has Off tagged Recommended", r.dry ? nil : control(r, "Number keys open apps, Off, recommended") != nil && control(r, "Number keys open apps, On") != nil,
            "texts \(r.onboardingWindow?.texts.prefix(30) ?? [])")
    try press(r, "Number keys open apps, Off, recommended")
    try pause(0.3)
    expectPrimary(r, "Continue", enabled: true)
}

private func tryShortcut(_ r: Run) throws {
    let m = r.mark()
    try r.panelKey("opt+shift+space")
    let works = try r.next("onboarding_trial", since: m) { $0.reason == "works" }
    r.check("app log: onboarding_trial works", works != nil, works?.summary ?? saw(r, m))
    r.check("app log: the press opens no shelf", try r.none("show", since: m, for: 0.4), saw(r, m))
    r.check("AX: Works.", r.dry ? nil : r.onboardingWindow?.has("Works.") == true, "texts \(r.onboardingWindow?.texts.prefix(30) ?? [])")
    r.observe("works")
}

private func proceed(_ r: Run, to step: String, title: String) throws {
    let m = r.mark()
    try press(r, "Continue")
    try expectStep(r, step, title: title, since: m)
}

/// First page opens with the cursor in the name, so typing needs no click. A double click then selects that word, and
/// typing replaces it.
private func nameThePage(_ r: Run) throws {
    r.check("AX: the page's name is ready to type", r.dry ? nil : World.focused()["role"] as? String == kAXTextFieldRole, "\(World.focused())")
    try typeName(r, "Draft", "typed without a click")
    guard let field = control(r, "Page name", roles: [kAXTextFieldRole]) else { return }
    try r.click(CGPoint(x: field.frame.minX + 24, y: field.frame.midY), on: .window, count: 2)
    try pause(0.3)
    try typeName(r, "Work", "typed over the word a double click selected")
}

private func typeName(_ r: Run, _ name: String, _ how: String) throws {
    try r.type(name)
    try pause(0.2)
    let field = control(r, "Page name", roles: [kAXTextFieldRole])
    r.check("AX: the name field reads \(name), \(how)", r.dry ? nil : field?.value == name, field?.summary ?? "no name field")
}

/// The Dock apps First page offers, by AX identifier.
private func dockApps(_ r: Run) -> [AXUIElement] {
    guard !r.dry, let w = r.onboardingWindow else { return [] }
    return AX.all(w.ax, depth: 20) { ((AX.get($0, kAXIdentifierAttribute) as String?) ?? "").hasPrefix("onboarding.dock.") }
}

/// First page opens on a choice of three. Make my own leads to the page's name and apps.
private func makeMyOwn(_ r: Run) throws {
    expectPrimary(r, "Continue", enabled: false)
    try press(r, "Make my own")
    try pause(0.3)
    try press(r, "Continue")
    try pause(0.4)
    r.check("AX: Make my own shows First page", r.dry ? nil : r.onboardingWindow?.has("First page") == true, "texts \(r.onboardingWindow?.texts.prefix(30) ?? [])")
    r.check("AX: the page's name is ready to type", r.dry ? nil : World.focused()["role"] as? String == kAXTextFieldRole, "\(World.focused())")
}

/// Paper 3c: the well's third app dragged onto the first cell lands there, and the (now) second dragged up out of the
/// well comes off the page. Cells sit 66 pt apart in rows of six, the + tile right after the apps.
private func reorderAndDragOut(_ r: Run, _ bundles: [String]) throws {
    guard !r.dry else { return r.record("would-reorder-well", [:]) }
    guard let plus = control(r, "Add apps", roles: [kAXButtonRole]) else { return r.check("AX: the well's + tile", false, "no Add apps button") }
    let cell = { (i: Int) in CGPoint(x: plus.mid.x - CGFloat(3 - i) * 66, y: plus.mid.y) }
    let start = r.onboardingWindow?.frame.origin
    var m = r.mark()
    try r.require(.window, at: cell(2), "picking up the well's third app")
    try r.input.move(to: cell(2))
    try r.input.mouseDown(at: cell(2))
    try r.input.drag(to: CGPoint(x: cell(2).x - 20, y: cell(2).y), duration: 0.1)
    try r.input.drag(to: cell(0), duration: 0.3)
    try r.input.hold(0.4)
    r.observe("well drag")
    try r.input.mouseUp()
    let moved = try r.next("onboarding_well", since: m) { $0.reason == "moved" }
    r.check("app log: onboarding_well moved, the third app to cell 0", moved.map { $0.app == bundles[2] && $0.index == 0 }, moved?.summary ?? saw(r, m))
    try pause(0.4)
    m = r.mark()
    try r.input.move(to: cell(1))
    try r.input.mouseDown(at: cell(1))
    try r.input.drag(to: CGPoint(x: cell(1).x, y: cell(1).y - 20), duration: 0.1)
    try r.input.drag(to: CGPoint(x: cell(1).x, y: cell(1).y - 80), duration: 0.3)
    try r.input.hold(0.3)
    r.observe("well drag out")
    try r.input.mouseUp()
    let removed = try r.next("onboarding_well", since: m) { $0.reason == "removed" }
    r.check("app log: onboarding_well removed, the first app off the page", removed.map { $0.app == bundles[0] && $0.index == 1 }, removed?.summary ?? saw(r, m))
    try pause(0.4)
    expectWindow(r, "dragging apps leaves the window where it was", from: start, by: 0)
}

/// Setup's window moves by its title bar on every macOS. It goes 40 pt right and back.
private func moveByTitleBar(_ r: Run) throws {
    guard !r.dry else { return r.record("would-move-by-title-bar", [:]) }
    for (dx, name) in [(CGFloat(40), "the title bar moves the window"), (-40, "and moves it back")] {
        guard let frame = r.onboardingWindow?.frame else { return r.check("AX: \(name)", false, "no window") }
        let grab = CGPoint(x: frame.midX, y: frame.minY + 12)
        try r.require(.window, at: grab, "the title bar")
        try r.input.move(to: grab)
        try r.input.mouseDown(at: grab)
        try r.input.drag(to: CGPoint(x: grab.x + dx, y: grab.y), duration: 0.3)
        try r.input.hold(0.2)
        try r.input.mouseUp()
        try pause(0.4)
        expectWindow(r, name, from: frame.origin, by: dx)
    }
}

/// The setup window's corner against where it was, to 3 pt.
private func expectWindow(_ r: Run, _ name: String, from start: CGPoint?, by dx: CGFloat) {
    let now = r.onboardingWindow?.frame.origin
    let ok = start.flatMap { start in now.map { abs($0.x - start.x - dx) <= 3 && abs($0.y - start.y) <= 3 } }
    r.check("AX: \(name)", ok ?? false, "from \(start.map(point) ?? []) to \(now.map(point) ?? [])")
}

// O1: a fresh library and defaults, every step answered with a click, Done, and a relaunch that shows nothing.
private let walkthrough = Case("O1", "onboarding", "First run on a fresh library asks every step, writes each answer, and never shows again", blocked: standIn) { r in
    try r.restoringFixture(freshDefaults: true) {
        let file = try firstRun(r, "O1")
        let pressed = r.mark()
        try r.shortcut()
        r.check("app log: \u{2303}\u{2325}\u{2318}H opens nothing on a first run", try r.none("trigger", since: pressed, for: 0.5), saw(r, pressed))
        try front(r)
        try getStarted(r)
        try useRecommended(r)
        try tryShortcut(r)
        try numberKeysOff(r)
        var m = r.mark()
        try proceed(r, to: "firstPage", title: "Pages")
        try expectAnswer(r, "number_keys=off", since: m)
        try makeMyOwn(r)
        expectPrimary(r, "Continue", enabled: false)
        let field = control(r, "Page name", roles: [kAXTextFieldRole])
        r.check("AX: the empty name field's placeholder is Page name", r.dry ? nil : field.map { $0.value.isEmpty && $0.placeholder == "Page name" }, field?.summary ?? "no name field")
        r.observe("first page waiting")
        try nameThePage(r)
        var bundles: [String] = []
        for i in 0..<min(3, dockApps(r).count) {
            guard let frame = AX.frame(dockApps(r)[i]) else { continue }
            try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .window)
            try pause(0.3)
            // A pick can replace every element here (run 51421575948), so read it again.
            let app = dockApps(r)[i]
            bundles.append(String(((AX.get(app, kAXIdentifierAttribute) as String?) ?? "").dropFirst("onboarding.dock.".count)))
            r.check("AX: the picked Dock app reads selected", (AX.get(app, kAXSelectedAttribute) as Bool?) == true, AX.label(app))
        }
        if bundles.isEmpty { r.note("This Mac's Dock offered no apps, so First page took a name only.") }
        if bundles.count == 3 {
            try reorderAndDragOut(r, bundles)
            bundles = [bundles[2], bundles[1]]
        } else if !r.dry {
            r.note("This Mac's Dock offered \(bundles.count) apps, fewer than the 3 the well's reorder needs, so it went untried.")
        }
        try moveByTitleBar(r)
        expectPrimary(r, "Continue", enabled: true)
        r.observe("first page")
        m = r.mark()
        try proceed(r, to: "icon", title: "Icon")
        try expectAnswer(r, "first_page=\(bundles.count)", since: m)
        try expectSaved(r, since: m)
        let page = firstPage(r)
        let saved = (page["items"] as? [[String: Any]])?.compactMap { $0["bundleID"] as? String }
        r.check("outside: the first page is Work with \(bundles.count) app\(bundles.count == 1 ? "" : "s") in the well's order",
                r.dry ? nil : page["title"] as? String == "Work" && saved == bundles, "page \(page), expected \(bundles)")
        expectPrimary(r, "Continue", enabled: false)
        r.check("AX: Original is tagged Recommended", r.dry ? nil : control(r, "Original, recommended") != nil,
                "texts \(r.onboardingWindow?.texts.prefix(40) ?? [])")
        r.observe("icon waiting")
        m = r.mark()
        try press(r, "Tide")
        try r.expectDockIcon("tide", since: m, "picked on the Icon step")
        r.observe("icon tide")
        m = r.mark()
        try proceed(r, to: "look", title: "Look")
        try expectAnswer(r, "icon=tide", since: m)
        let shown = try r.next("show", since: m)
        r.check("app log: the shelf opens beside Look without taking key", shown.map { !$0.panelKey }, shown?.summary ?? saw(r, m))
        try pause(0.4)
        try r.expectDockIconKept("tide", since: m, "saved and with the shelf open beside Look")
        r.check("app log: the shelf never took key on Look", r.dry ? nil : !r.events(since: m).contains { $0.event == "became_key" }, saw(r, m))
        expectPrimary(r, "Continue", enabled: false)
        let track = control(r, "Opacity")
        r.check("AX: Look waits on a bare track, no slider and no value above it", r.dry ? nil : track.map { $0.role != kAXSliderRole && $0.value != "60" }
            .map { $0 && r.onboardingWindow?.has("60%") == false }, track?.summary ?? "no Opacity track")
        r.observe("look waiting")
        if let track {
            try r.click(CGPoint(x: track.frame.minX + track.frame.width * 0.667, y: track.frame.midY), on: .window)
        }
        try pause(0.3)
        let slider = control(r, "Opacity", roles: [kAXSliderRole])
        r.check("AX: the click puts the slider near 80%", r.dry ? nil : slider.flatMap { percent($0.value) }.map { (76...84).contains($0) }, slider?.summary ?? "no Opacity slider after the click")
        expectPrimary(r, "Continue", enabled: true)
        r.observe("look")
        m = r.mark()
        try proceed(r, to: "placement", title: "Placement")
        let look = try r.next("onboarding_answer", since: m) { $0.reason?.hasPrefix("opacity=") == true }
        let opacity = Double(look?.reason?.dropFirst("opacity=".count) ?? "") ?? 0
        r.check("app log: the opacity answer is near 80%", r.dry ? nil : (0.74...0.86).contains(opacity), look?.summary ?? saw(r, m))
        let closed = try r.next("hide", since: m) { $0.reason == "onboarding" }
        r.check("app log: the shelf closes after Look", closed != nil, closed?.summary ?? saw(r, m))
        expectPrimary(r, "Continue", enabled: false)
        r.check("AX: five placement tiles, Center tagged", r.dry ? nil : control(r, "Dock icon, Center, recommended") != nil && control(r, "Screen center") != nil && control(r, "Free") != nil,
                "texts \(r.onboardingWindow?.texts.prefix(40) ?? [])")
        try press(r, "Dock icon, Center, recommended")
        try pause(0.3)
        expectPrimary(r, "Continue", enabled: false)
        r.check("AX: Closes on has Click away tagged Recommended, then Pointer leaves and Click Hotbar, none chosen",
                r.dry ? nil : control(r, "Closes on, Click away, recommended") != nil && control(r, "Closes on, Pointer leaves") != nil && control(r, "Closes on, Click Hotbar") != nil,
                "texts \(r.onboardingWindow?.texts.prefix(40) ?? [])")
        r.observe("placement waiting")
        try press(r, "Closes on, Click away, recommended")
        try pause(0.3)
        expectPrimary(r, "Continue", enabled: true)
        m = r.mark()
        try proceed(r, to: "login", title: "Open at login")
        try expectAnswer(r, "placement=dock:centre", since: m)
        try expectAnswer(r, "stay_open=standard", since: m)
        let login = control(r, "Open at login", roles: [kAXCheckBoxRole, "AXSwitch"])
        r.check("AX: the Open at login switch shows the system's status, off", r.dry ? nil : login?.value == "0", login?.summary ?? "no switch")
        r.observe("login")
        m = r.mark()
        try proceed(r, to: "done", title: "All set")
        try expectAnswer(r, "login=off", since: m)
        let done = try r.next("show", since: m)
        r.check("app log: Done opens the shelf without taking key", done.map { !$0.panelKey }, done?.summary ?? saw(r, m))
        r.check("AX: Done names the Dock and \u{2325}\u{21E7}Space", r.dry ? nil : r.onboardingWindow?.texts.contains { $0.hasPrefix("Click Hotbar in the Dock, or press") } == true,
                "texts \(r.onboardingWindow?.texts.prefix(20) ?? [])")
        r.observe("done")
        let settings = libraryJSON(r)["settings"] as? [String: Any]
        r.check("outside: settings hold Tide, Dock icon centre, number keys off and Closes on Click away", r.dry ? nil : settings?["icon"] as? String == "tide"
                && (settings?["placement"] as? [String: Any])?["alignment"] as? String == "centre"
                && (settings?["numberKeys"] as? Bool) == false && settings?["stayOpen"] as? String == "standard" && (settings?["pinned"] as? Bool) == false,
                "settings \(settings.map { "\($0)" } ?? "none")")
        m = r.mark()
        let w = r.dry ? nil : r.onboardingWindow
        try press(r, "Done")
        let finished = try r.next("onboarding_closed", since: m) { $0.reason == "done" }
        r.check("app log: onboarding_closed done", finished != nil, finished?.summary ?? saw(r, m))
        let key = try r.next("became_key", since: m)
        r.check("app log: the shelf takes key once Done closes the window", key.map { $0.panelVisible }, key?.summary ?? saw(r, m))
        try r.expectWindowGone("onboarding", w) { r.onboardingWindow }
        try expectSaved(r, since: m)
        let esc = r.mark()
        try r.shelfKey("esc")
        try r.expectHide("esc", since: esc)
        let again = r.mark()
        try r.relaunchKeeping(file)
        r.check("app log: a relaunch after Done shows no onboarding", try r.none("onboarding_opened", since: again, for: 1.0), saw(r, again))
        try r.clickTextEdit(avoiding: nil)
        let m2 = r.mark()
        try r.input.press("opt+shift+space")
        try r.expectShow("hotkey", since: m2)
        r.expectFrontNow("com.apple.TextEdit", "TextEdit keeps the menu bar when \u{2325}\u{21E7}Space opens the shelf")
        try r.close()
    }
}

// O2: Skip on Shortcuts and First page leave no toggle and an empty Untitled page; the red button partway leaves the
// rest unasked; no shortcut opens anything, and a Dock click brings the window back at the step left, not the shelf.
private let skips = Case("O2", "onboarding", "Skipping leaves no shortcut and an empty page; closing partway, a Dock click brings setup back", blocked: standIn) { r in
    try r.restoringFixture(freshDefaults: true) {
        _ = try firstRun(r, "O2")
        try getStarted(r)
        var m = r.mark()
        try press(r, "Skip")
        try expectStep(r, "firstPage", title: "Pages", since: m)
        try expectAnswer(r, "shortcut=none", since: m)
        try expectSaved(r, since: m)
        r.check("outside: the library has no toggle", r.dry ? nil : toggle(r) == nil, "toggleShortcut \(toggle(r).map { "\($0)" } ?? "none")")
        try makeMyOwn(r)
        if let name = control(r, "Page name") { try r.click(name, "Page name", in: r.onboardingWindow, on: .window) }
        try r.type("Gone")
        try pause(0.2)
        r.check("AX: the name field reads Gone", r.dry ? nil : control(r, "Page name", roles: [kAXTextFieldRole])?.value == "Gone", "\(control(r, "Page name", roles: [kAXTextFieldRole])?.summary ?? "no name field")")
        r.check("AX: Make my own has no Skip", r.dry ? nil : control(r, "Skip") == nil, "")
        try press(r, "Back")
        try pause(0.3)
        m = r.mark()
        try press(r, "Skip")
        try expectStep(r, "icon", title: "Icon", since: m)
        try expectAnswer(r, "first_page=skipped", since: m)
        try pause(0.5)
        let page = firstPage(r)
        r.check("outside: the first page is an empty Untitled", r.dry ? nil : page["title"] as? String == "Untitled" && ((page["items"] as? [Any])?.isEmpty ?? true), "page \(page)")
        r.check("AX: Icon has no Skip", r.dry ? nil : control(r, "Skip") == nil, "")
        m = r.mark()
        let w = r.dry ? nil : r.onboardingWindow
        try r.closeWindow(w, "onboarding")
        let closed = try r.next("onboarding_closed", since: m) { $0.reason == "closed:icon" }
        r.check("app log: onboarding_closed at icon", closed != nil, closed?.summary ?? saw(r, m))
        try r.expectWindowGone("onboarding", w) { r.onboardingWindow }
        try r.clickTextEdit(avoiding: nil)
        m = r.mark()
        try r.input.press("opt+shift+space")
        try r.shortcut()
        r.check("app log: neither \u{2325}\u{21E7}Space nor \u{2303}\u{2325}\u{2318}H opens anything", try r.none("trigger", since: m, for: 0.6), saw(r, m))
        m = r.mark()
        _ = try r.clickDock()
        let back = try r.next("onboarding_opened", since: m, timeout: 3)
        r.check("app log: the Dock click reopens onboarding at icon", back.map { $0.reason == "icon" }, back?.summary ?? saw(r, m))
        r.check("app log: the Dock click opens no shelf", try r.none("show", since: m, for: 0.6), saw(r, m))
        let again = r.dry ? nil : try r.expectWindow("onboarding") { r.onboardingWindow }
        r.check("AX: the window is back at Icon", r.dry ? nil : again?.has("Icon") == true, "texts \(again?.texts.prefix(20) ?? [])")
        r.observe("back at icon")
        try r.closeWindow(again, "onboarding")
        try r.expectWindowGone("onboarding", again) { r.onboardingWindow }
    }
}

// O3: quitting partway resumes at that step on the next launch, with the answers and the step's pick kept and shown.
private let resume = Case("O3", "onboarding", "Quitting partway and relaunching resumes at the same step with the answers kept", blocked: standIn) { r in
    try r.restoringFixture(freshDefaults: true) {
        let file = try firstRun(r, "O3")
        try getStarted(r)
        try useRecommended(r)
        try numberKeysOff(r)
        try proceed(r, to: "firstPage", title: "Pages")
        try makeMyOwn(r)
        if let name = control(r, "Page name") { try r.click(name, "Page name", in: r.onboardingWindow, on: .window) }
        try r.type("Mid")
        var m = r.mark()
        try proceed(r, to: "icon", title: "Icon")
        try expectSaved(r, since: m)
        try press(r, "Tide")
        try pause(0.3)
        m = r.mark()
        try r.relaunchKeeping(file)
        let opened = try r.next("onboarding_opened", since: m, timeout: 3)
        r.check("app log: the relaunch reopens onboarding at icon", opened.map { $0.reason == "icon" }, opened?.summary ?? saw(r, m))
        try front(r)
        _ = try r.expectWindow("onboarding") { r.onboardingWindow }
        r.check("AX: the window shows Icon", r.dry ? nil : r.onboardingWindow?.has("Icon") == true, "texts \(r.onboardingWindow?.texts.prefix(20) ?? [])")
        expectPrimary(r, "Continue", enabled: true)
        r.check("outside: Tide is only picked, not written", r.dry ? nil : (libraryJSON(r)["settings"] as? [String: Any])?["icon"] as? String != "tide",
                "settings \(libraryJSON(r)["settings"].map { "\($0)" } ?? "none")")
        let t = toggle(r)
        r.check("outside: the toggle and the page name survived", r.dry ? nil : (t?["keyCode"] as? Int) == 49 && firstPage(r)["title"] as? String == "Mid",
                "toggle \(t.map { "\($0)" } ?? "none"), page \(firstPage(r))")
        let hotkeys = r.dry ? nil : r.events(since: m).last { $0.event == "hotkeys" }
        r.check("app log: one hotkey after the relaunch, the toggle", r.dry ? nil : hotkeys?.index == 1, hotkeys?.summary ?? "no hotkeys line")
        m = r.mark()
        try press(r, "Back")
        try expectStep(r, "firstPage", title: "First page", since: m)
        let name = control(r, "Page name", roles: [kAXTextFieldRole])
        r.check("AX: First page shows the saved name", r.dry ? nil : name?.value == "Mid", name?.summary ?? "no name field")
        r.observe("resumed")
    }
}

// O4: the recorder is Settings' own. With page shortcuts opt-in, the first page holds none, so \u{2325}\u{2318}1 is free and
// becomes the toggle at once (Used by and Replace are K5's, on pages with recorded shortcuts); a press that never comes
// through says so after 3 s.
private let recorder = Case("O4", "onboarding", "The Shortcut step's recorder takes \u{2325}\u{2318}1 at once because no page holds it, and catches a press that never arrives", blocked: standIn) { r in
    try r.restoringFixture(freshDefaults: true) {
        _ = try firstRun(r, "O4")
        try getStarted(r)
        var m = r.mark()
        try r.panelKey("opt+cmd+1")
        let taken = try r.next("shortcut_recorded", since: m)
        r.check("app log: shortcut_recorded available for \u{2325}\u{2318}1", taken.map { $0.reason == "available" && $0.path == "\u{2325}\u{2318}1" }, taken?.summary ?? saw(r, m))
        try expectSaved(r, since: m)
        try pause(0.3)
        r.check("AX: no Used by line", r.dry ? nil : r.onboardingWindow?.texts.contains { $0.hasPrefix("Used by") } == false, "texts \(r.onboardingWindow?.texts.prefix(30) ?? [])")
        r.observe("recorded")
        let t = toggle(r)
        r.check("outside: the toggle is \u{2325}\u{2318}1 and the page has none", r.dry ? nil : (t?["keyCode"] as? Int) == 18 && (firstPage(r)["shortcut"] == nil || firstPage(r)["shortcut"] is NSNull),
                "toggle \(t.map { "\($0)" } ?? "none"), page \(firstPage(r))")
        try pause(0.3)
        r.check("AX: Press it to try.", r.dry ? nil : r.onboardingWindow?.has("Press it to try.") == true, "texts \(r.onboardingWindow?.texts.prefix(30) ?? [])")
        try front(r)
        m = r.mark()
        try r.input.tapModifiers(["opt", "cmd"])
        let failed = try r.next("onboarding_trial", since: m, timeout: 4.5) { $0.reason == "failed" }
        r.check("app log: onboarding_trial failed 3 s after the modifiers with no press", failed != nil, failed?.summary ?? saw(r, m))
        try pause(0.2)
        r.check("AX: Didn't come through. Try another.", r.dry ? nil : r.onboardingWindow?.texts.contains("Didn't come through. Try another.") == true,
                "texts \(r.onboardingWindow?.texts.prefix(30) ?? [])")
        r.observe("didn't come through")
        m = r.mark()
        try r.panelKey("opt+cmd+1")
        let works = try r.next("onboarding_trial", since: m) { $0.reason == "works" }
        r.check("app log: the real press then works", works != nil, works?.summary ?? saw(r, m))
    }
}

// MARK: The update question (builds with an updater)

private func noUpdater(_ r: Run) -> String? {
    if let reason = standIn(r) { return reason }
    let sparkle = r.s.appURL.appending(path: "Contents/Frameworks/Sparkle.framework")
    return FileManager.default.fileExists(atPath: sparkle.path) ? nil : "this build has no updater; run e2e.yml with updater on"
}

/// A string in the target's own preferences domain, where the Settings switch stores its answer (the rehearsal channel).
private func stored(_ r: Run, _ key: String) -> String? {
    CFPreferencesAppSynchronize(r.s.bundleID as CFString)
    return CFPreferencesCopyAppValue(key as CFString, r.s.bundleID as CFString) as? String
}

private func expectStored(_ r: Run, _ value: String, key: String = updatesKey) throws {
    let matches = r.dry ? nil : try waitUntil(1.5) { stored(r, key) == value }
    r.check("outside: the app's preferences hold \(key) = \(value)", matches, "\(key) = \(stored(r, key) ?? "none")")
}

/// Writes one string of the target's preferences, or removes it, for the next launch to read.
private func store(_ r: Run, _ value: String?, key: String) {
    guard !r.dry else { return }
    CFPreferencesSetAppValue(key as CFString, value as CFString?, r.s.bundleID as CFString)
    CFPreferencesAppSynchronize(r.s.bundleID as CFString)
}

private func info(_ r: Run, _ key: String) -> String {
    Bundle(url: r.s.appURL)?.object(forInfoDictionaryKey: key) as? String ?? "missing \(key)"
}

private func version(_ r: Run) -> String { info(r, "CFBundleShortVersionString") }

/// A first run with the fewest answers to All set: Skip on Shortcuts and First page, Tide, Look's bare track two thirds
/// along, Dock icon Center with Closes on Click away, and Open at login left off. Returns the library and Done's show.
private func setUpToDone(_ r: Run, _ id: String) throws -> (file: URL, shelf: StateEvent?) {
    let file = try firstRun(r, id)
    try getStarted(r)
    var m = r.mark()
    try press(r, "Skip")
    try expectStep(r, "firstPage", title: "Pages", since: m)
    try expectAnswer(r, "shortcut=none", since: m)
    m = r.mark()
    try press(r, "Skip")
    try expectStep(r, "icon", title: "Icon", since: m)
    try expectAnswer(r, "first_page=skipped", since: m)
    try press(r, "Tide")
    try pause(0.3)
    m = r.mark()
    try proceed(r, to: "look", title: "Look")
    try expectAnswer(r, "icon=tide", since: m)
    try pause(0.4)
    if let track = control(r, "Opacity") {
        try r.click(CGPoint(x: track.frame.minX + track.frame.width * 0.667, y: track.frame.midY), on: .window)
    }
    try pause(0.3)
    try proceed(r, to: "placement", title: "Placement")
    try press(r, "Dock icon, Center, recommended")
    try pause(0.3)
    try press(r, "Closes on, Click away, recommended")
    try pause(0.3)
    m = r.mark()
    try proceed(r, to: "login", title: "Open at login")
    try expectAnswer(r, "placement=dock:centre", since: m)
    try expectAnswer(r, "stay_open=standard", since: m)
    m = r.mark()
    try proceed(r, to: "done", title: "All set")
    try expectAnswer(r, "login=off", since: m)
    let shown = try r.next("show", since: m)
    r.check("app log: Done opens the shelf without taking key", shown.map { !$0.panelKey }, shown?.summary ?? saw(r, m))
    return (file, shown)
}

/// The question on screen: its title and both answers.
private func expectPrompt(_ r: Run) throws -> HotbarWindow? {
    let w = try r.expectWindow("update question") { r.updatePromptWindow }
    r.check("AX: the window asks \"Check for updates automatically?\" with Not Now and Turn On",
            r.dry ? nil : w.map { $0.has("Check for updates automatically?") && $0.control("Not Now", roles: [kAXButtonRole]) != nil && $0.control("Turn On", roles: [kAXButtonRole]) != nil },
            "texts \(w?.texts.prefix(20) ?? [])")
    r.observe("update question")
    return w
}

/// Done on All set: setup closes, saves, and the update question opens in its place.
private func doneAsks(_ r: Run) throws -> HotbarWindow? {
    let m = r.mark()
    let w = r.dry ? nil : r.onboardingWindow
    try press(r, "Done")
    let finished = try r.next("onboarding_closed", since: m) { $0.reason == "done" }
    r.check("app log: onboarding_closed done", finished != nil, finished?.summary ?? saw(r, m))
    let opened = try r.next("update_prompt_opened", since: m)
    r.check("app log: update_prompt_opened, reason setup", opened.map { $0.reason == "setup" }, opened?.summary ?? "no update_prompt_opened within 1.5 s; \(saw(r, m))")
    try r.expectWindowGone("onboarding", w) { r.onboardingWindow }
    try expectSaved(r, since: m)
    return try expectPrompt(r)
}

/// The first launch of a copy that never recorded a build: the window opens with this reason, in front without bringing
/// Hotbar forward, and the build is on record. Returns the window, raised.
@discardableResult
private func expectNews(_ r: Run, reason: String, since m: Int) throws -> HotbarWindow? {
    let opened = try r.next("update_prompt_opened", since: m, timeout: 3)
    r.check("app log: update_prompt_opened, reason \(reason)", opened.map { $0.reason == reason }, opened?.summary ?? "no update_prompt_opened within 3 s; \(saw(r, m))")
    r.check("app log: no onboarding", try r.none("onboarding_opened", since: m, for: 0.3), saw(r, m))
    r.check("app log: the window never brings Hotbar to the front", try r.none("app_activated", since: m, for: 0.5) { $0.frontmost == r.s.bundleID },
            r.events(since: m).filter { $0.event == "app_activated" }.map(\.summary).joined(separator: " | "))
    r.check("AX: one Updates window", r.dry ? nil : r.hotbarWindows.filter { $0.title == promptTitle }.count == 1, "AX windows \(r.hotbarWindows.map(\.title))")
    try expectStored(r, info(r, "CFBundleVersion"), key: lastBuildKey)
    return try front(r) { $0.updatePromptWindow }
}

/// A real click on one of the window's buttons: the closed line with its reason, and the window gone.
private func answer(_ r: Run, _ prompt: HotbarWindow?, _ name: String, reason: String) throws {
    let m = r.mark()
    try r.click(prompt?.control(name, roles: [kAXButtonRole]), name, in: prompt, on: .window)
    let closed = try r.next("update_prompt_closed", since: m)
    r.check("app log: update_prompt_closed, reason \(reason)", closed.map { $0.reason == reason }, closed?.summary ?? "no update_prompt_closed within 1.5 s; \(saw(r, m))")
    try r.expectWindowGone("update question", prompt) { r.updatePromptWindow }
}

/// Setup skipped First page, so the shelf shows an empty page and is adding apps, with Done in place of Search and
/// Filter. A click on Done brings them back and leaves the shelf open.
private func doneAdding(_ r: Run, shelf e: StateEvent?) throws {
    let shelf = r.dry ? nil : r.shelfAX(e)
    let m = r.mark()
    guard try r.click(shelf?.control("Done", roles: [kAXButtonRole]), "the shelf's Done button", in: shelf, on: .shelf) else { return }
    let ended = try r.next("adding_ended", since: m)
    r.check("app log: adding_ended, reason done", ended.map { $0.reason == "done" }, ended?.summary ?? "no adding_ended within 1.5 s; \(saw(r, m))")
    r.check("app log: Done leaves the shelf open", try r.none("hide", since: m, for: 0.3), saw(r, m))
    let after = r.dry ? nil : r.shelfAX(e)
    r.check("AX: Search and Filter are back beside Settings, and Done is gone",
            r.dry ? nil : after.map { s in ["Search", "Filter", "Settings"].allSatisfy { s.control($0, roles: [kAXButtonRole]) != nil } && s.control("Done", roles: [kAXButtonRole]) == nil },
            after?.texts.joined(separator: " | ") ?? "no shelf in the AX tree")
}

/// The shelf's gear opens Settings, whose General tab shows the switch the question wrote; then Settings closes.
private func expectSwitch(_ r: Run, shelf e: StateEvent?, on: Bool) throws {
    let shelf = r.dry ? nil : r.shelfAX(e)
    let m = r.mark()
    guard try r.click(shelf?.control("Settings", roles: [kAXButtonRole]), "the shelf's Settings button", in: shelf, on: .shelf) else { return }
    let opened = try r.next("settings_opened", since: m)
    r.check("app log: settings_opened, reason gear", opened.map { $0.reason == "gear" }, opened?.summary ?? "no settings_opened within 1.5 s; \(saw(r, m))")
    try r.expectHide(nil, since: m, within: 1)
    let w = try r.expectWindow("Settings") { r.settingsWindow }
    try r.expectFront(r.s.bundleID, "Hotbar comes to the front with Settings")
    let toggle = w?.control("Check for updates automatically", roles: [kAXCheckBoxRole, "AXSwitch"])
    r.check("AX: Check for updates automatically reads \(on ? "on" : "off")", r.dry ? nil : toggle?.value == (on ? "1" : "0"), toggle?.summary ?? "no switch")
    r.check("AX: Settings shows version \(version(r))", r.dry ? nil : w?.has(version(r)) == true, "texts \(w?.texts.prefix(60) ?? [])")
    r.observe("updates switch \(on ? "on" : "off")")
    try closeSettings(r, w)
}

/// Quits and reopens on the same library and preferences: neither the question nor setup shows again.
private func relaunchAsksNothing(_ r: Run, _ file: URL) throws {
    let m = r.mark()
    try r.relaunchKeeping(file)
    r.check("app log: a relaunch asks nothing", try r.none("update_prompt_opened", since: m, for: 1.5), saw(r, m))
    r.check("app log: a relaunch shows no onboarding", try r.none("onboarding_opened", since: m, for: 0), saw(r, m))
    r.check("AX: no Updates window", r.dry ? nil : r.updatePromptWindow == nil, "AX windows \(r.hotbarWindows.map(\.title))")
}

// U5: Done hands over to the question with the shelf left open beside it; Turn On writes the Settings switch's own
// preference, the shelf takes key, Settings shows the switch on, and a relaunch asks nothing.
private let askTurnOn = Case("U5", "updates", "After setup Hotbar asks once; Turn On turns on the Settings switch and it never asks again", blocked: noUpdater) { r in
    try r.restoringFixture(freshDefaults: false) {
        let (file, shelf) = try setUpToDone(r, "U5")
        let m = r.mark()
        let prompt = try doneAsks(r)
        r.check("outside: the shelf stays open beside the question", r.dry ? nil : r.shelfWindow(shelf) != nil,
                "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
        r.check("app log: the shelf never takes key while the question is up", r.dry ? nil : !r.events(since: m).contains { $0.event == "became_key" && $0.panelVisible }, saw(r, m))
        let a = r.mark()
        try answer(r, prompt, "Turn On", reason: "on")
        let key = try r.next("became_key", since: a)
        r.check("app log: the shelf takes key once the question is answered", key.map { $0.panelVisible }, key?.summary ?? saw(r, a))
        let order = r.events(since: a)
        r.check("app log: became_key follows update_prompt_closed", r.dry ? nil : (order.firstIndex { $0.event == "update_prompt_closed" }).flatMap { closed in
            order.firstIndex { $0.event == "became_key" }.map { $0 > closed }
        }, saw(r, a))
        try expectStored(r, "allowed")
        try doneAdding(r, shelf: shelf)
        try expectSwitch(r, shelf: shelf, on: true)
        try relaunchAsksNothing(r, file)
    }
}

// U6: quitting with the question unanswered asks once at the next launch, with no news of an update, in front
// without bringing Hotbar forward; Not Now leaves the switch off and a relaunch asks nothing.
private let askLater = Case("U6", "updates", "Unanswered, it asks once at the next launch; Not Now leaves the switch off and it never asks again", blocked: noUpdater) { r in
    try r.restoringFixture(freshDefaults: false) {
        let (file, _) = try setUpToDone(r, "U6")
        _ = try doneAsks(r)
        let m = r.mark()
        try r.relaunchKeeping(file)
        let opened = try r.next("update_prompt_opened", since: m, timeout: 3)
        r.check("app log: the relaunch asks, reason launch (set up and never answered)", opened.map { $0.reason == "launch" },
                opened?.summary ?? "no update_prompt_opened within 3 s; \(saw(r, m))")
        r.check("app log: the relaunch shows no onboarding", try r.none("onboarding_opened", since: m, for: 0.3), saw(r, m))
        r.check("app log: the question at launch never brings Hotbar to the front", try r.none("app_activated", since: m, for: 0.5) { $0.frontmost == r.s.bundleID },
                r.events(since: m).filter { $0.event == "app_activated" }.map(\.summary).joined(separator: " | "))
        try front(r) { $0.updatePromptWindow }
        let prompt = try expectPrompt(r)
        try answer(r, prompt, "Not Now", reason: "off")
        try expectStored(r, "off")
        let d = r.mark()
        _ = try r.clickDock()
        let shelf = try r.expectShow("dock", since: d)
        try doneAdding(r, shelf: shelf)
        try expectSwitch(r, shelf: shelf, on: false)
        try relaunchAsksNothing(r, file)
    }
}

// U7: a set-up library with no answer and no recorded build is a 1.0 copy after updating. One window tells the news and
// asks; Not Now answers it, and a relaunch shows nothing.
private let updatedAndAsks = Case("U7", "updates", "Updated from 1.0, one window tells the version and asks once", blocked: noUpdater) { r in
    try r.restoringFixture(freshDefaults: false) {
        let m = r.mark()
        let file = try r.relaunch("U7", freshDefaults: true) { try Fixture.write(to: $0) }
        try expectNews(r, reason: "updated_question", since: m)
        let prompt = try expectPrompt(r)
        let news = "Hotbar was updated to version \(version(r))."
        r.check("AX: the window says \(news.debugDescription)", r.dry ? nil : prompt?.has(news) == true, "texts \(prompt?.texts.prefix(20) ?? [])")
        try answer(r, prompt, "Not Now", reason: "off")
        try expectStored(r, "off")
        try relaunchAsksNothing(r, file)
    }
}

// U8: the same library with an answer but no recorded build is a 1.0.1 copy after updating. The window only tells the
// news, Done closes it and leaves the answer alone, Settings shows the version, and a relaunch shows nothing.
private let updated = Case("U8", "updates", "Updated from 1.0.1, a window tells the version once and asks nothing", blocked: noUpdater) { r in
    try r.restoringFixture(freshDefaults: false) {
        let file = try r.relaunch("U8", freshDefaults: true) { try Fixture.write(to: $0) }
        store(r, "off", key: updatesKey)
        store(r, nil, key: lastBuildKey)
        let m = r.mark()
        try r.relaunchKeeping(file)
        try expectNews(r, reason: "updated", since: m)
        let window = try r.expectWindow("news of the update") { r.updatePromptWindow }
        let news = "You now have version \(version(r))."
        r.check("AX: the window says \"Hotbar was updated\" and \(news.debugDescription), and asks nothing",
                r.dry ? nil : window.map { $0.has("Hotbar was updated") && $0.has(news) && $0.control("Turn On", roles: [kAXButtonRole]) == nil },
                "texts \(window?.texts.prefix(20) ?? [])")
        r.observe("news of the update")
        try answer(r, window, "Done", reason: "done")
        try expectStored(r, "off")
        let d = r.mark()
        _ = try r.clickDock()
        let shelf = try r.expectShow("dock", since: d)
        try expectSwitch(r, shelf: shelf, on: false)
        try relaunchAsksNothing(r, file)
    }
}

// MARK: Organize for me (First page)

let privacyLine = "Hotbar looks at your apps and how often you open them. That stays on your Mac. No tracking."
private let dockLine = "Not much history yet, so this starts from your Dock."

/// The elements whose AX identifier starts with prefix, in AX order, in the window with this title. With no title, in the
/// first of Hotbar's windows and sheets that has any.
func elements(_ r: Run, _ prefix: String, title: String? = windowTitle) -> [(id: String, el: AXUIElement, frame: CGRect)] {
    guard !r.dry else { return [] }
    return r.hotbarWindows.lazy.filter { title == nil || $0.title == title }.map { w in
        AX.all(w.ax, depth: 24) { ((AX.get($0, kAXIdentifierAttribute) as String?) ?? "").hasPrefix(prefix) }.compactMap { el in
            guard let id: String = AX.get(el, kAXIdentifierAttribute), let frame = AX.frame(el) else { return nil }
            return (id, el, frame)
        }
    }.first { !$0.isEmpty } ?? []
}

func clickElement(_ r: Run, _ id: String, title: String? = windowTitle) throws {
    guard !r.dry else { return r.record("would-click-element", ["id": id]) }
    guard let hit = elements(r, id, title: title).first(where: { $0.id == id }) else { return r.check("AX: \(id) is there", false, "not in the window") }
    try r.click(CGPoint(x: hit.frame.midX, y: hit.frame.midY), on: .window)
}

/// The shown page's apps, by bundle ID, in grid order.
private func shownApps(_ r: Run, title: String = windowTitle) -> [String] {
    elements(r, "onboarding.pages.app.", title: title).sorted { ($0.frame.minY.rounded(), $0.frame.minX) < ($1.frame.minY.rounded(), $1.frame.minX) }
        .map { String($0.id.dropFirst("onboarding.pages.app.".count)) }
}

/// Continue from the offer: the read starts only then, and the pages follow. Returns made's reason and page count.
private func makePages(_ r: Run, _ version: String) throws -> (basis: String, pages: Int) {
    let m = r.mark()
    try press(r, "Continue")
    let read = try r.next("organize", since: m, timeout: 3) { $0.reason == "read" }
    r.check("app log: reading starts with Continue", read != nil, read?.summary ?? saw(r, m))
    let made = try r.next("organize", since: m, timeout: 15) { $0.reason?.hasPrefix("made:\(version):") == true }
    r.check("app log: the pages are made", made != nil, made?.summary ?? saw(r, m))
    if let read, let made { r.note("\(version): read and sorted in \((made.tNs - read.tNs) / 1_000_000) ms") }
    try pause(0.5)
    let rows = elements(r, "onboarding.pages.row.")
    r.check("AX: Your pages lists what was made", r.dry ? nil : r.onboardingWindow?.has("Your pages") == true && rows.count == made?.index, "\(rows.count) rows, texts \(r.onboardingWindow?.texts.prefix(20) ?? [])")
    return (made?.reason?.split(separator: ":").last.map(String.init) ?? "", made?.index ?? 0)
}

/// Every page's apps, by bundle ID, shown in turn. None holds more than 24.
private func checkPages(_ r: Run, _ what: String) throws -> [[String]] {
    var pages: [[String]] = []
    var listed: [Int] = []
    for row in elements(r, "onboarding.pages.row.").sorted(by: { $0.id.localizedStandardCompare($1.id) == .orderedAscending }) {
        try clickElement(r, row.id)
        let count = Int(((AX.get(row.el, kAXValueAttribute) as String?) ?? "").prefix { $0.isNumber }) ?? -1
        var shown: [String] = []
        _ = try waitUntil(1.5) { shown = shownApps(r); return shown.count == count }
        pages.append(shown)
        listed.append(count)
    }
    r.check("AX: \(what): every page shows as many apps as the list says", r.dry ? nil : pages.map(\.count) == listed, "shown \(pages.map(\.count)), listed \(listed)")
    let all = pages.flatMap { $0 }
    r.check("AX: \(what): 24 apps or fewer on every page", r.dry ? nil : !pages.isEmpty && pages.allSatisfy { $0.count <= 24 },
            "counts \(pages.map(\.count))")
    r.note("\(what): \(all.count) apps, by page \(pages.map(\.count))")
    return pages
}

/// Nothing asked for a permission: no prompt on screen, and no TCC question logged for Hotbar since start.
private func expectNoPermissionQuestion(_ r: Run, since start: Date) {
    guard !r.dry else { return r.check("outside: no permission question", nil) }
    let askers: Set<String> = ["UserNotificationCenter", "universalAccessAuthWarn", "SecurityAgent", "CoreServicesUIAgent"]
    let prompts = World.windows(pid: nil).filter { askers.contains($0.owner) }
    r.check("outside: no permission window on screen", prompts.isEmpty, "\(prompts.map(\.owner))")
    let seconds = Int(Date().timeIntervalSince(start)) + 5
    let log = Process()
    let pipe = Pipe()
    log.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    log.arguments = ["show", "--last", "\(seconds)s", "--style", "compact", "--predicate",
                     "subsystem == \"com.apple.TCC\" AND eventMessage CONTAINS \"PROMPTING\" AND eventMessage CONTAINS \"\(r.s.bundleID)\""]
    log.standardOutput = pipe
    log.standardError = FileHandle.nullDevice
    guard (try? log.run()) != nil else { return r.note("log show didn't run, so only the screen was checked for a permission question.") }
    let lines = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").filter { $0.contains(r.s.bundleID) }
    log.waitUntilExit()
    r.check("outside: macOS logged no permission question for Hotbar", lines.isEmpty, "\(lines.prefix(3))")
}

private func toFirstPage(_ r: Run, _ id: String) throws -> URL {
    let file = try firstRun(r, id)
    try getStarted(r)
    try useRecommended(r)
    try numberKeysOff(r)
    try proceed(r, to: "firstPage", title: "Pages")
    return file
}

// O5: nothing is read until Continue; Most used and All apps make pages with no permission question; the pages change and
// undo; Continue writes exactly what's shown; Back keeps the edits; Skip then leaves one empty page.
private let organize = Case("O5", "onboarding", "Organize makes pages only after a choice, lets people fix them, and writes what's shown", blocked: standIn) { r in
    try r.restoringFixture(freshDefaults: true) {
        let start = Date(), launched = r.mark()
        _ = try toFirstPage(r, "O5")
        r.check("AX: the privacy line, word for word", r.dry ? nil : r.onboardingWindow?.has(privacyLine) == true, "texts \(r.onboardingWindow?.texts ?? [])")
        r.check("AX: Most used is recommended, beside All apps and Make my own, with Skip",
                r.dry ? nil : ["Most used, recommended", "All apps", "Make my own", "Skip"].allSatisfy { control(r, $0, roles: [kAXButtonRole]) != nil },
                "texts \(r.onboardingWindow?.texts ?? [])")
        expectPrimary(r, "Continue", enabled: false)
        r.observe("offer")
        try press(r, "Most used, recommended")
        try pause(0.5)
        expectPrimary(r, "Continue", enabled: true)
        r.check("app log: nothing was read, even with Most used picked", r.dry ? nil : !r.events(since: launched).contains { $0.event == "organize" }, saw(r, launched))
        r.observe("offer picked")

        let most = try makePages(r, "mostUsed")
        r.check("AX: with little history it says it starts from the Dock, and otherwise counts the apps",
                r.dry ? nil : r.onboardingWindow?.has(dockLine) == (most.basis == "dock"), "basis \(most.basis), texts \(r.onboardingWindow?.texts.prefix(12) ?? [])")
        r.note("Most used was made from \(most.basis)")
        _ = try checkPages(r, "most used")
        try clickElement(r, "onboarding.pages.row.0")
        r.observe("most used")

        try press(r, "Back")
        try pause(0.4)
        r.check("AX: Back returns to the choice", r.dry ? nil : control(r, "All apps", roles: [kAXButtonRole]) != nil, "")
        try press(r, "All apps")
        try pause(0.3)
        let all = try makePages(r, "allApps")
        expectNoPermissionQuestion(r, since: start)
        var pages = try checkPages(r, "all apps")
        r.check("AX: All apps makes more than one page", r.dry ? nil : all.pages > 1, "\(all.pages) pages")
        try clickElement(r, "onboarding.pages.row.0")
        try pause(0.2)
        r.observe("all apps")
        guard r.dry || pages.count > 1 && pages[0].count > 2 else { return }

        // Drag to another page, then take it back.
        let before = r.dry ? [] : pages[0]
        if let from = elements(r, "onboarding.pages.app.\(before.first ?? "")").first, let to = elements(r, "onboarding.pages.row.1").first {
            let start = r.onboardingWindow?.frame.origin
            let a = CGPoint(x: from.frame.midX, y: from.frame.midY), b = CGPoint(x: to.frame.midX, y: to.frame.midY)
            try r.input.move(to: a)
            try r.input.mouseDown(at: a)
            try r.input.drag(to: CGPoint(x: a.x - 12, y: a.y + 6), duration: 0.1)
            try r.input.drag(to: b, duration: 0.4)
            try r.input.hold(0.3)
            r.observe("drag to a page")
            try r.input.mouseUp()
            try pause(0.4)
            expectWindow(r, "dragging an app leaves the window where it was", from: start, by: 0)
            r.check("AX: the drag moved the app off this page", shownApps(r) == Array(before.dropFirst()), "\(shownApps(r).count) of \(before.count) left")
            r.observe("moved, with Undo")
            try press(r, "Undo")
            try pause(0.4)
            r.check("AX: Undo puts it back where it was", shownApps(r) == before, "")
        }

        // The app's menu.
        try clickElement(r, "onboarding.pages.app.\(before.dropFirst().first ?? "")")
        try pause(0.4)
        let menu = r.pageMenuItems()
        r.check("AX: an app's menu moves or removes it", r.dry ? nil : menu.contains { $0.title == "Remove" } && menu.count > 2, "\(menu.map(\.title))")
        r.observe("app menu")
        if let remove = menu.first(where: { $0.title == "Remove" })?.frame { try r.input.click(at: CGPoint(x: remove.midX, y: remove.midY)) }
        try pause(0.4)
        r.check("AX: Remove takes it off", r.dry ? nil : shownApps(r) == before.filter { $0 != before[1] }, "\(shownApps(r).count) left")

        // It's now on no page, so + offers it.
        if r.dry || !elements(r, "onboarding.pages.add").isEmpty {
            try clickElement(r, "onboarding.pages.add")
            try pause(0.5)
            r.observe("add apps")
            let offered = r.dry ? [] : AX.all(AXUIElementCreateApplication(r.targetPID), depth: 24) { ((AX.get($0, kAXIdentifierAttribute) as String?) ?? "").hasPrefix("onboarding.pages.offer.") }
            r.check("AX: + offers only apps on no page", r.dry ? nil : offered.count == 1, "\(offered.count) offered")
            if let frame = offered.first.flatMap(AX.frame) { try r.input.click(at: CGPoint(x: frame.midX, y: frame.midY)) }
            try pause(0.3)
            try r.input.press("esc")
            try pause(0.3)
            r.check("AX: the app is back, at the end", r.dry ? nil : shownApps(r).last == before[1], "")
        }

        // Rename, a new page, and removing it.
        try clickElement(r, "onboarding.pages.name")
        try r.panelKey("cmd+a")
        try r.type("Draft")
        try pause(0.2)
        // A double click selects the word, so typing replaces it only if the click reaches the field.
        if let field = elements(r, "onboarding.pages.name").first { try r.click(CGPoint(x: field.frame.minX + 12, y: field.frame.midY), on: .window, count: 2) }
        try pause(0.3)
        try r.type("Daily")
        try r.panelKey("return")
        try pause(0.3)
        r.check("AX: the page is renamed in the list", r.dry ? nil : r.onboardingWindow?.controls.contains { $0.label.hasPrefix("Daily") } == true, "texts \(r.onboardingWindow?.texts.prefix(20) ?? [])")
        try clickElement(r, "onboarding.pages.new")
        try pause(0.3)
        try r.type("Travel")
        try r.panelKey("return")
        try pause(0.3)
        r.check("AX: a new page is ready to name", r.dry ? nil : r.onboardingWindow?.controls.contains { $0.label.hasPrefix("Travel") } == true, "texts \(r.onboardingWindow?.texts.prefix(20) ?? [])")
        r.observe("new page")
        try clickElement(r, "onboarding.pages.remove")
        try pause(0.3)
        r.check("AX: Remove page takes it away", r.dry ? nil : elements(r, "onboarding.pages.row.").count == all.pages, "")

        pages = try checkPages(r, "edited")
        var m = r.mark()
        try proceed(r, to: "icon", title: "Icon")
        try expectAnswer(r, "pages=\(all.pages)", since: m)
        try expectSaved(r, since: m)
        let written = (libraryJSON(r)["pages"] as? [[String: Any]]) ?? []
        let ids = written.map { ($0["items"] as? [[String: Any]])?.compactMap { $0["bundleID"] as? String } ?? [] }
        r.check("outside: the library holds exactly the pages shown", r.dry ? nil : ids == pages && written.first?["title"] as? String == "Daily",
                "pages \(ids.map(\.count)), shown \(pages.map(\.count))")
        let paths = written.flatMap { ($0["items"] as? [[String: Any]])?.compactMap { $0["path"] as? String } ?? [] }
        r.check("outside: no app is on two pages", r.dry ? nil : Set(paths).count == paths.count, "\(paths.count) apps, \(Set(paths).count) different")
        m = r.mark()
        try press(r, "Back")
        try expectStep(r, "firstPage", title: "Your pages", since: m)
        r.check("AX: Back keeps every edit", r.dry ? nil : r.onboardingWindow?.controls.contains { $0.label.hasPrefix("Daily") } == true, "")
        try press(r, "Back")
        try pause(0.3)
        m = r.mark()
        try press(r, "Skip")
        try expectStep(r, "icon", title: "Icon", since: m)
        try expectAnswer(r, "first_page=skipped", since: m)
        try expectSaved(r, since: m)
        let left = (libraryJSON(r)["pages"] as? [[String: Any]]) ?? []
        r.check("outside: Skip leaves one empty Untitled page", r.dry ? nil : left.count == 1 && left[0]["title"] as? String == "Untitled" && ((left[0]["items"] as? [Any])?.isEmpty ?? true),
                "\(left.count) pages")
        expectNoPermissionQuestion(r, since: start)
    }
}

// O6: the same screens in Brazilian Portuguese, for their words and their pictures.
private let organizePT = Case("O6", "onboarding", "Organize in Brazilian Portuguese", blocked: standIn) { r in
    let title = "Boas-vindas ao Hotbar"
    @MainActor func window() -> HotbarWindow? { r.dry ? nil : r.hotbarWindows.first { $0.title == title } }
    @MainActor func pick(_ name: String) throws {
        let w = window()
        try r.click(w?.control(name, roles: [kAXButtonRole]), name, in: w, on: .window)
        try pause(0.4)
    }
    @MainActor func shows(_ texts: [String], _ what: String) {
        let w = window()
        r.check("AX: \(what)", r.dry ? nil : texts.allSatisfy { w?.has($0) == true }, "texts \(w?.texts.prefix(30) ?? [])")
        r.observe(what)
    }
    try r.restoringFixture(freshDefaults: true) {
        _ = try r.relaunch("O6", freshDefaults: true, languages: ["pt-BR", "en-US"]) { _ in }
        try front(r, { $0.hotbarWindows.first { $0.title == title } })
        try pick("Começar")
        try pick("Pular")
        shows(["Páginas", "Mais usados, sugerido", "Todos os apps", "Montar do zero",
               "O Hotbar vê seus apps e com que frequência você os abre. Isso fica no seu Mac. Sem rastreamento."], "pt offer")
        for (name, what) in [("Mais usados, sugerido", "pt most used"), ("Todos os apps", "pt all apps")] {
            try pick(name)
            let m = r.mark()
            try pick("Continuar")
            _ = try r.next("organize", since: m, timeout: 15) { $0.reason?.hasPrefix("made:") == true }
            try pause(0.6)
            shows(["Suas páginas"], what)
            if what == "pt most used" { try pick("Voltar") }
        }
        if let app = elements(r, "onboarding.pages.app.", title: title).first {
            try r.click(CGPoint(x: app.frame.midX, y: app.frame.midY), on: .window)
            try pause(0.4)
            r.check("AX: the app's menu is in Portuguese", r.pageMenuItems().contains { $0.title == "Remover" }, "\(r.pageMenuItems().map(\.title))")
            r.observe("pt app menu")
            try r.input.press("esc")
        }
    }
}

let onboardingCases: [Case] = [walkthrough, skips, resume, recorder, organize, organizePT, askTurnOn, askLater, updatedAndAsks, updated]
