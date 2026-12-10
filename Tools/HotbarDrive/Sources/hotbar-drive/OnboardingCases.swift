import AppKit

// MARK: First run (Onboarding, Paper PaA)

private let windowTitle = "Welcome to Hotbar"
private let recommended = "\u{2325}\u{21E7} Space"

private func standIn(_ r: Run) -> String? { r.isStandIn ? "the stand-in has no onboarding" : nil }

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private func libraryJSON(_ r: Run) -> [String: Any] {
    (r.libraryBytes.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
}

private func firstPage(_ r: Run) -> [String: Any] { (libraryJSON(r)["pages"] as? [[String: Any]])?.first ?? [:] }

extension Run {
    var onboardingWindow: HotbarWindow? { hotbarWindows.first { $0.title == windowTitle } }
}

/// Hotbar to the front with its onboarding window raised, as a user clicking back into it. Launch's baseline leaves
/// TextEdit in front, partly over the window.
@discardableResult
private func front(_ r: Run) throws -> HotbarWindow? {
    guard !r.dry else { return nil }
    let app = AXUIElementCreateApplication(r.targetPID)
    AX.set(app, kAXFrontmostAttribute, kCFBooleanTrue)
    if let w = r.onboardingWindow { AX.perform(w.ax, kAXRaiseAction) }
    _ = try waitUntil(2) { World.frontmost()?.pid == r.targetPID }
    try pause(0.3)
    return r.onboardingWindow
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
    r.check("app log: one hotkey registered (the first page's \u{2325}\u{2318}1), no toggle assumed", r.dry ? nil : hotkeys?.index == 1,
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
    let hotkeys = try r.next("hotkeys", since: m) { ($0.index ?? 0) == 2 }
    r.check("app log: two hotkeys now, \u{2325}\u{21E7}Space and \u{2325}\u{2318}1", hotkeys != nil, hotkeys?.summary ?? saw(r, m))
    try expectSaved(r, since: m)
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

/// The Dock apps First page offers, by AX identifier.
private func dockApps(_ r: Run) -> [AXUIElement] {
    guard !r.dry, let w = r.onboardingWindow else { return [] }
    return AX.all(w.ax, depth: 20) { ((AX.get($0, kAXIdentifierAttribute) as String?) ?? "").hasPrefix("onboarding.dock.") }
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
        try proceed(r, to: "firstPage", title: "First page")
        try expectAnswer(r, "number_keys=off", since: m)
        expectPrimary(r, "Continue", enabled: false)
        if let name = control(r, "Page name") { try r.click(name, "Page name", in: r.onboardingWindow, on: .window) }
        try r.type("Work")
        let apps = dockApps(r)
        var picked = 0
        if let app = apps.first, let frame = AX.frame(app) {
            try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .window)
            picked = 1
            try pause(0.3)
            r.check("AX: the picked Dock app reads selected", r.dry ? nil : (AX.get(app, kAXSelectedAttribute) as Bool?) == true, AX.label(app))
        } else {
            r.note("This Mac's Dock offered no apps, so First page took a name only.")
        }
        expectPrimary(r, "Continue", enabled: true)
        r.observe("first page")
        m = r.mark()
        try proceed(r, to: "icon", title: "Icon")
        try expectAnswer(r, "first_page=\(picked)", since: m)
        try expectSaved(r, since: m)
        let page = firstPage(r)
        r.check("outside: the first page is Work with \(picked) app\(picked == 1 ? "" : "s")",
                r.dry ? nil : page["title"] as? String == "Work" && (page["items"] as? [Any])?.count == picked, "page \(page)")
        expectPrimary(r, "Continue", enabled: false)
        r.check("AX: Original is tagged Recommended", r.dry ? nil : control(r, "Original, recommended") != nil,
                "texts \(r.onboardingWindow?.texts.prefix(40) ?? [])")
        try press(r, "Tide")
        try pause(0.3)
        r.observe("icon tide")
        m = r.mark()
        try proceed(r, to: "look", title: "Look")
        try expectAnswer(r, "icon=tide", since: m)
        let shown = try r.next("show", since: m)
        r.check("app log: the shelf opens beside Look without taking key", shown.map { !$0.panelKey }, shown?.summary ?? saw(r, m))
        try pause(0.4)
        r.check("app log: the shelf never took key on Look", r.dry ? nil : !r.events(since: m).contains { $0.event == "became_key" }, saw(r, m))
        expectPrimary(r, "Continue", enabled: false)
        let slider = control(r, "Opacity", roles: [kAXSliderRole])
        r.check("AX: the slider starts at the shelf's 60%", r.dry ? nil : slider.map { percent($0.value) == 60 }, slider?.summary ?? "no Opacity slider")
        if let slider {
            try r.click(CGPoint(x: slider.frame.minX + slider.frame.width * 0.667, y: slider.frame.midY), on: .window)
        }
        try pause(0.3)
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
        r.check("AX: five placement tiles, Centre tagged", r.dry ? nil : control(r, "Dock icon, Centre, recommended") != nil && control(r, "Screen centre") != nil && control(r, "Free") != nil,
                "texts \(r.onboardingWindow?.texts.prefix(40) ?? [])")
        try press(r, "Dock icon, Centre, recommended")
        try pause(0.3)
        expectPrimary(r, "Continue", enabled: false)
        r.check("AX: Pin open has Off tagged Recommended", r.dry ? nil : control(r, "Pin open, Off, recommended") != nil && control(r, "Pin open, On") != nil,
                "texts \(r.onboardingWindow?.texts.prefix(40) ?? [])")
        try press(r, "Pin open, Off, recommended")
        try pause(0.3)
        expectPrimary(r, "Continue", enabled: true)
        m = r.mark()
        try proceed(r, to: "login", title: "Open at login")
        try expectAnswer(r, "placement=dock:centre", since: m)
        try expectAnswer(r, "pinned=off", since: m)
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
        let saved = libraryJSON(r)["settings"] as? [String: Any]
        r.check("outside: settings hold Tide, Dock icon centre, number keys and pin off", r.dry ? nil : saved?["icon"] as? String == "tide"
                && (saved?["placement"] as? [String: Any])?["alignment"] as? String == "centre"
                && (saved?["numberKeys"] as? Bool) == false && (saved?["pinned"] as? Bool) == false, "settings \(saved.map { "\($0)" } ?? "none")")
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
        try expectStep(r, "firstPage", title: "First page", since: m)
        try expectAnswer(r, "shortcut=none", since: m)
        try expectSaved(r, since: m)
        r.check("outside: the library has no toggle", r.dry ? nil : toggle(r) == nil, "toggleShortcut \(toggle(r).map { "\($0)" } ?? "none")")
        if let name = control(r, "Page name") { try r.click(name, "Page name", in: r.onboardingWindow, on: .window) }
        try r.type("Gone")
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
        try proceed(r, to: "firstPage", title: "First page")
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
        r.check("app log: two hotkeys after the relaunch", r.dry ? nil : hotkeys?.index == 2, hotkeys?.summary ?? "no hotkeys line")
        m = r.mark()
        try press(r, "Back")
        try expectStep(r, "firstPage", title: "First page", since: m)
        let name = control(r, "Page name", roles: [kAXTextFieldRole])
        r.check("AX: First page shows the saved name", r.dry ? nil : name?.value == "Mid", name?.summary ?? "no name field")
        r.observe("resumed")
    }
}

// O4: the recorder is Settings' own: a clash names its owner with Used by and Replace takes it; a press that never comes
// through says so after 3 s.
private let recorder = Case("O4", "onboarding", "The Shortcut step's recorder says Used by, offers Replace, and catches a press that never arrives", blocked: standIn) { r in
    try r.restoringFixture(freshDefaults: true) {
        _ = try firstRun(r, "O4")
        try getStarted(r)
        var m = r.mark()
        try r.panelKey("opt+cmd+1")
        let taken = try r.next("shortcut_recorded", since: m)
        r.check("app log: shortcut_recorded hotbar for \u{2325}\u{2318}1", taken.map { $0.reason == "hotbar" && $0.path == "\u{2325}\u{2318}1" }, taken?.summary ?? saw(r, m))
        try pause(0.3)
        r.check("AX: Used by Untitled", r.dry ? nil : r.onboardingWindow?.texts.contains("Used by Untitled") == true, "texts \(r.onboardingWindow?.texts.prefix(30) ?? [])")
        r.observe("used by")
        m = r.mark()
        try press(r, "Replace")
        try expectSaved(r, since: m)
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

let onboardingCases: [Case] = [walkthrough, skips, resume, recorder]
