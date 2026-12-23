import AppKit

// MARK: Settings, search, filter, number keys, the ask card and Feedback (M5)

private let textEditID = "com.apple.TextEdit"
private let calculatorID = "com.apple.calculator"
private let feedbackMessage = "Sent by hotbar-drive"

private func standIn(_ r: Run) -> String? { r.isStandIn ? "the stand-in has no settings, search, filter, ask card or Feedback" : nil }

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

/// The library file the app runs with, as JSON.
private func libraryJSON(_ r: Run) -> [String: Any] {
    (r.libraryBytes.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
}

private func librarySettings(_ r: Run) -> [String: Any] { libraryJSON(r)["settings"] as? [String: Any] ?? [:] }

private func appName(_ app: Fixture.App) -> String { URL(fileURLWithPath: app.path).deletingPathExtension().lastPathComponent }

/// Every app of pages that is on disk, once, in page order.
private func onDisk(_ pages: [Fixture.Page]) -> [Fixture.App] {
    var seen = Set<String>()
    return pages.flatMap(\.items).filter { FileManager.default.fileExists(atPath: $0.path) && seen.insert($0.path).inserted }
}

/// HotbarCore's `matches` over every page, by file name: the apps whose name holds every word of the query, case, accents
/// and width aside. The shelf names an app by its display name, which is its file name for the fixture's system apps.
private func expectedMatches(_ r: Run, _ query: String) -> [Fixture.App] {
    let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
    let words = fold(query).split(whereSeparator: \.isWhitespace)
    return onDisk(r.pages).filter { app in words.allSatisfy { fold(appName(app)).contains($0) } }
}

private func openShelf(_ r: Run) throws -> StateEvent? {
    let m = r.mark()
    try r.shortcut()
    let e = try r.expectShow("hotkey", since: m)
    try pause(0.3)
    return e
}

/// The shelf's header gear: it closes the shelf, then Settings opens and Hotbar comes to the front.
func openSettingsFromGear(_ r: Run, _ e: StateEvent?) throws -> HotbarWindow? {
    let shelf = r.dry ? nil : r.shelfAX(e)
    let m = r.mark()
    guard try r.click(shelf?.control("Settings", roles: [kAXButtonRole]), "the shelf's Settings button", in: shelf, on: .shelf) else { return nil }
    let opened = try r.next("settings_opened", since: m)
    r.check("app log: settings_opened, reason gear", opened.map { $0.reason == "gear" }, opened?.summary ?? "no settings_opened within 1.5 s; \(saw(r, m))")
    try r.expectHide(nil, since: m, within: 1)
    let w = try r.expectWindow("Settings") { r.settingsWindow }
    try r.expectFront(r.s.bundleID, "Hotbar comes to the front with Settings")
    return w
}

func closeSettings(_ r: Run, _ w: HotbarWindow?) throws {
    let m = r.mark()
    try r.closeWindow(w, "Settings")
    let closed = try r.next("settings_closed", since: m)
    r.check("app log: settings_closed", closed != nil, closed?.summary ?? "no settings_closed within 1.5 s; \(saw(r, m))")
    try r.expectWindowGone("Settings", w) { r.settingsWindow }
}

/// After a control opened Feedback: feedback_opened with reason, the window on screen, Hotbar in front, and the form's
/// controls with Send off until there is a message.
private func expectFeedbackOpened(_ r: Run, _ reason: String, since m: Int) throws -> HotbarWindow? {
    let opened = try r.next("feedback_opened", since: m)
    r.check("app log: feedback_opened, reason \(reason)", opened.map { $0.reason == reason }, opened?.summary ?? "no feedback_opened within 1.5 s; \(saw(r, m))")
    let w = try r.expectWindow("Feedback") { r.feedbackWindow }
    try r.expectFront(r.s.bundleID, "Hotbar comes to the front with Feedback")
    let send = w?.control("Send", roles: [kAXButtonRole])
    r.check("AX: Idea, Bug, Message, Email, Cancel, and Send turned off", r.dry ? nil : w.map { w in
        ["Idea", "Bug", "Message", "Email", "Cancel"].allSatisfy(w.has) && send?.enabled == false
    }, w.map { $0.controls.filter { !$0.label.isEmpty }.map(\.summary).joined(separator: "; ") } ?? "no Feedback window")
    return w
}

/// Cancel closes Feedback and sends nothing.
private func cancelFeedback(_ r: Run, _ w: HotbarWindow?) throws {
    let m = r.mark()
    try r.click(w?.control("Cancel", roles: [kAXButtonRole]), "Feedback's Cancel", in: w, on: .window)
    let closed = try r.next("feedback_closed", since: m)
    r.check("app log: feedback_closed", closed != nil, closed?.summary ?? "no feedback_closed within 1.5 s; \(saw(r, m))")
    r.check("app log: Cancel sends nothing", try r.none("feedback_sent", since: m, for: 0.3), saw(r, m))
    try r.expectWindowGone("Feedback", w) { r.feedbackWindow }
}

private let placements = ["Dock icon", "Screen center", "Free"]
private let closesOn = ["Click away", "Pointer leaves", "Click Hotbar"]
private let alignments = ["Left", "Center", "Right"]

/// A segmented control by its segments: a group named for the setting with a button per segment, found by the
/// segments and spanning their union.
private let segmentRoles: Set<String> = [kAXRadioButtonRole, kAXButtonRole]

private func segmented(_ w: HotbarWindow?, _ labels: [String]) -> CGRect? {
    let frames = labels.compactMap { l in w?.control(l, roles: segmentRoles)?.frame }
    return frames.count == labels.count ? frames.dropFirst().reduce(frames[0]) { $0.union($1) } : nil
}

private func segmentedSummary(_ w: HotbarWindow?) -> String {
    w.map { $0.controls.filter { segmentRoles.contains($0.role) && (closesOn + placements + alignments).contains($0.label) }.map(\.summary).joined(separator: "; ") } ?? "no Settings window"
}

/// The shelf's frame is centred on the visible frame of the screen it opened on.
private func centred(_ e: StateEvent?) -> (ok: Bool?, detail: String) {
    guard let e else { return (nil, "no show") }
    let mid = CGPoint(x: e.frame[0] + e.frame[2] / 2, y: e.frame[1] + e.frame[3] / 2)
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mid) }) else { return (false, "no screen holds \(point(mid))") }
    let v = screen.visibleFrame
    return (abs(mid.x - v.midX) <= 1 && abs(mid.y - v.midY) <= 1, "shelf centre \(point(mid)), visible frame centre \(point(CGPoint(x: v.midX, y: v.midY))) (Cocoa)")
}

// MARK: Settings

private let settingsFromGear = Case("K1", "settings", "The shelf's gear opens Settings; Opacity and Placement change, and the next open follows the placement", blocked: standIn) { r in
    try r.restoringFixture {
        try r.relaunch("K1") { try Fixture.write(to: $0) }
        let e = try openShelf(r)
        let w = try openSettingsFromGear(r, e)
        r.check("AX: General shows Opacity, Placement, Alignment (Dock icon) and Send feedback", r.dry ? nil : w.map { w in
            w.control { $0.role == kAXSliderRole } != nil && segmented(w, placements) != nil && segmented(w, alignments) != nil
                && w.control("Send feedback", roles: [kAXButtonRole]) != nil
        }, w.map { $0.controls.filter { !$0.label.isEmpty }.map(\.summary).joined(separator: "; ") } ?? "no Settings window")
        let m = r.mark()
        try r.click(w?.control { $0.role == kAXSliderRole }, "the Opacity slider, 80% along", in: w, on: .window, x: 0.8)
        let changed = try r.next("setting_changed", since: m) { $0.reason?.hasPrefix("opacity=") == true }
        let value = changed?.reason.flatMap { Double($0.dropFirst("opacity=".count)) }
        r.check("app log: setting_changed opacity, away from the default 0.6", value.map { abs($0 - 0.6) >= 0.05 }, changed?.summary ?? "no setting_changed opacity within 1.5 s; \(saw(r, m))")
        r.check("app log: one opacity line for the click", r.dry ? nil : r.events(since: m).filter { $0.event == "setting_changed" && $0.reason?.hasPrefix("opacity=") == true }.count == 1, saw(r, m))
        _ = try r.next("saved", since: m)
        let saved = librarySettings(r)["opacity"] as? Double
        r.check("outside: the library file holds that opacity", r.dry ? nil : saved.flatMap { s in value.map { abs(s - $0) < 0.006 } }, "file \(saved.map { "\($0)" } ?? "none"), log \(value.map { "\($0)" } ?? "none")")
        let m2 = r.mark()
        let placement = segmented(w, placements)
        r.record("control", ["control": "Placement, by its segments", "frame": placement.map(rect) ?? [], "segments": segmentedSummary(w)])
        if let placement {
            try r.click(CGPoint(x: placement.midX, y: placement.midY), on: .window)
        } else {
            try r.click(nil, "Placement's middle segment, Screen center", in: w, on: .window)
        }
        let placed = try r.next("setting_changed", since: m2) { $0.reason?.hasPrefix("placement=") == true }
        r.check("app log: setting_changed placement=screen_centre", placed.map { $0.reason == "placement=screen_centre" }, placed?.summary ?? "no setting_changed placement within 1.5 s; \(saw(r, m2))")
        _ = try r.next("saved", since: m2)
        let kind = (librarySettings(r)["placement"] as? [String: Any])?["kind"] as? String
        r.check("outside: the library file's placement is screenCentre", r.dry ? nil : kind == "screenCentre", "placement \(librarySettings(r)["placement"].map { "\($0)" } ?? "none")")
        try pause(0.3)
        let after = r.dry ? nil : r.settingsWindow
        r.check("AX: the Alignment row is gone with Screen center", r.dry ? nil : after.map { w in
            segmented(w, placements) != nil && !alignments.contains { w.control($0, roles: segmentRoles) != nil } && !w.has("Alignment")
        }, segmentedSummary(after))
        r.observe("settings changed")
        try closeSettings(r, after ?? w)
        let e2 = try openShelf(r)
        let c = centred(e2)
        r.check("app log: the next open is centred on the screen's visible frame", r.dry ? nil : c.ok, c.detail)
        r.note("Opacity has app-log and library-file evidence only; the tint's alpha is not read from pixels.")
        try r.close()
    }
}

private let settingsFromMenu = Case("K2", "settings", "\u{2318}, opens Settings while Hotbar is the menu-bar app", blocked: standIn) { r in
    try r.restoringFixture {
        let m = r.mark()
        _ = try r.clickDock()
        try r.expectShow("dock", since: m)
        try r.expectFront(r.s.bundleID, "a Dock click makes Hotbar the menu-bar app")
        try pause(0.3)
        let m2 = r.mark()
        try r.panelKey("cmd+,")
        let opened = try r.next("settings_opened", since: m2)
        r.check("app log: settings_opened, reason menu", opened.map { $0.reason == "menu" }, opened?.summary ?? "no settings_opened within 1.5 s; \(saw(r, m2))")
        let w = try r.expectWindow("Settings") { r.settingsWindow }
        try r.expectFront(r.s.bundleID, "Hotbar stays in front with Settings")
        if let hide = r.events(since: m2).first(where: { $0.event == "hide" }) { r.note("the shelf closed when Settings opened: \(hide.summary)") } else { r.note("the shelf stayed open under Settings") }
        try closeSettings(r, w)
    }
}

private let shortcutRecorder = Case("K3", "settings", "Settings › Shortcuts records a new toggle: a taken combination shows its line, then the old shortcut stops and the new one opens", blocked: standIn) { r in
    let pages = Fixture.pages()
    try r.restoringFixture {
        try r.relaunch("K3") { try Fixture.write(pages, to: $0) }
        let e = try openShelf(r)
        let w = try openSettingsFromGear(r, e)
        try r.click(w?.control("Shortcuts", roles: [kAXButtonRole, kAXRadioButtonRole, kAXCheckBoxRole]), "the Shortcuts tab", in: w, on: .window)
        try pause(0.4)
        var tab = r.dry ? nil : r.settingsWindow
        var pill = tab?.control("Show shelf", roles: [kAXButtonRole])
        r.check("AX: the Show shelf recorder reads \u{2303}\u{2325}\u{2318}H", r.dry ? nil : pill?.value == "\u{2303}\u{2325}\u{2318}H", pill?.summary ?? "no Show shelf button")
        let m = r.mark()
        try r.click(pill, "the Show shelf recorder", in: tab, on: .window)
        let off = try r.next("hotkeys", since: m)
        r.check("app log: Hotbar's hotkeys are off while it records", off.map { $0.index == 0 }, off?.summary ?? "no hotkeys line within 1.5 s; \(saw(r, m))")
        tab = r.dry ? nil : r.settingsWindow
        pill = tab?.control("Show shelf", roles: [kAXButtonRole])
        r.check("AX: the recorder reads Recording", r.dry ? nil : pill?.value == "Recording", pill?.summary ?? "no Show shelf button")
        let m2 = r.mark()
        try r.panelKey("opt+cmd+1")
        let taken = try r.next("shortcut_recorded", since: m2)
        r.check("app log: shortcut_recorded hotbar for \u{2325}\u{2318}1, for the toggle (no page)", taken.map { $0.reason == "hotbar" && $0.path == "\u{2325}\u{2318}1" && $0.page == nil },
                taken?.summary ?? "no shortcut_recorded within 1.5 s; \(saw(r, m2))")
        r.check("app log: \u{2325}\u{2318}1 opens nothing while recording", try r.none("trigger", since: m2, for: 0.4), saw(r, m2))
        let line = "Recording, \u{2325}\u{2318}1, Used by \(pages[0].title)"
        tab = r.dry ? nil : r.settingsWindow
        pill = tab?.control("Show shelf", roles: [kAXButtonRole])
        r.check("AX: the recorder reads \"\(line)\"", r.dry ? nil : pill?.value == line, pill?.summary ?? "no Show shelf button")
        r.observe("verdict line")
        let m3 = r.mark()
        try r.panelKey("ctrl+opt+cmd+j")
        let recorded = try r.next("shortcut_recorded", since: m3)
        r.check("app log: shortcut_recorded available for \u{2303}\u{2325}\u{2318}J", recorded.map { $0.reason == "available" && $0.path == "\u{2303}\u{2325}\u{2318}J" && $0.page == nil },
                recorded?.summary ?? "no shortcut_recorded within 1.5 s; \(saw(r, m3))")
        let on = try r.next("hotkeys", since: m3) { ($0.index ?? 0) > 0 }
        r.check("app log: the hotkeys come back, \(pages.count + 1) of them, none failing", on.map { $0.index == pages.count + 1 && $0.reason == nil }, on?.summary ?? "no hotkeys line within 1.5 s; \(saw(r, m3))")
        _ = try r.next("saved", since: m3)
        let toggle = libraryJSON(r)["toggleShortcut"] as? [String: Any]
        r.check("outside: the library file's toggle is \u{2303}\u{2325}\u{2318}J (key code 38, modifiers 13)", r.dry ? nil : (toggle?["keyCode"] as? Int) == 38 && (toggle?["modifiers"] as? Int) == 13,
                "toggleShortcut \(toggle.map { "\($0)" } ?? "none")")
        tab = r.dry ? nil : r.settingsWindow
        pill = tab?.control("Show shelf", roles: [kAXButtonRole])
        r.check("AX: the recorder reads \u{2303}\u{2325}\u{2318}J", r.dry ? nil : pill?.value == "\u{2303}\u{2325}\u{2318}J", pill?.summary ?? "no Show shelf button")
        try closeSettings(r, tab ?? w)
        try r.clickTextEdit(avoiding: nil)
        try r.expectFront(textEditID, "TextEdit in front again")
        let before = r.text()
        let m4 = r.mark()
        try r.shortcut()
        r.check("app log: \u{2303}\u{2325}\u{2318}H no longer opens the shelf", try r.none("trigger", since: m4, for: 1.0), saw(r, m4))
        r.expectFrontNow(textEditID, "TextEdit keeps the menu bar after \u{2303}\u{2325}\u{2318}H")
        r.check("outside: TextEdit's text is unchanged", r.text() == before, "text ends with \(String(r.text().suffix(12)).debugDescription)")
        let m5 = r.mark()
        try r.input.press("ctrl+opt+cmd+j")
        try r.expectShow("hotkey", since: m5)
        r.expectFrontNow(textEditID, "TextEdit keeps the menu bar when \u{2303}\u{2325}\u{2318}J opens the shelf")
        try r.close()
    }
}

// MARK: Settings › Pages: the recorder's clear and Replace, and deleting a page

/// Settings from the gear on a relaunch onto this case's own copy of the fixture, on its Pages tab.
func pagesTab(_ r: Run, _ id: String, _ pages: [Fixture.Page], env: [String: String] = [:]) throws -> HotbarWindow? {
    try r.relaunch(id, env: env) { try Fixture.write(pages, to: $0) }
    let e = try openShelf(r)
    let w = try openSettingsFromGear(r, e)
    try r.click(w?.control("Pages", roles: [kAXButtonRole, kAXRadioButtonRole, kAXCheckBoxRole]), "the Pages tab", in: w, on: .window)
    try pause(0.4)
    return r.dry ? nil : r.settingsWindow
}

/// A page's recorder pill, the AX button "<title> shortcut".
func pill(_ w: HotbarWindow?, _ page: Fixture.Page) -> Control? { w?.control("\(page.title) shortcut", roles: [kAXButtonRole]) }

/// A pill with no shortcut draws Record; its AX value is Record or None.
func showsRecord(_ c: Control?) -> Bool? { c.map { ["Record", "None"].contains($0.value) } }

/// The library file's pages as JSON, in order.
func filePages(_ r: Run) -> [[String: Any]] { libraryJSON(r)["pages"] as? [[String: Any]] ?? [] }

func fileShortcut(_ r: Run, _ index: Int) -> [String: Any]? {
    let pages = filePages(r)
    return index < pages.count ? pages[index]["shortcut"] as? [String: Any] : nil
}

private func describe(_ shortcut: [String: Any]?) -> String { shortcut.map { "key code \($0["keyCode"] ?? "?"), modifiers \($0["modifiers"] ?? "?")" } ?? "none" }

/// Clicks a pill and expects Hotbar's hotkeys off and the AX value Recording.
func startRecording(_ r: Run, _ w: HotbarWindow?, _ page: Fixture.Page) throws -> HotbarWindow? {
    let m = r.mark()
    try r.click(pill(w, page), "\(page.title)'s recorder", in: w, on: .window)
    let off = try r.next("hotkeys", since: m)
    r.check("app log: Hotbar's hotkeys are off while it records", off.map { $0.index == 0 }, off?.summary ?? "no hotkeys line within 1.5 s; \(saw(r, m))")
    let tab = r.dry ? nil : r.settingsWindow
    r.check("AX: \(page.title)'s recorder reads Recording", r.dry ? nil : pill(tab, page)?.value == "Recording", pill(tab, page)?.summary ?? "no \(page.title) shortcut button")
    r.observe("recording")
    return tab
}

/// The hotkeys line after a recorder change: count registered, none failing, then saved.
func expectHotkeys(_ r: Run, _ count: Int, since m: Int) throws {
    let on = try r.next("hotkeys", since: m) { ($0.index ?? 0) > 0 }
    r.check("app log: the hotkeys come back, \(count) of them, none failing", on.map { $0.index == count && $0.reason == nil }, on?.summary ?? "no hotkeys line within 1.5 s; \(saw(r, m))")
    let saved = try r.next("saved", since: m)
    r.check("app log: saved", saved != nil, saved?.summary ?? "no saved within 1.5 s; \(saw(r, m))")
}

/// Closes Settings, puts TextEdit in front, and expects page n's \u{2325}\u{2318}n to open nothing.
private func expectDeadPageShortcut(_ r: Run, _ n: Int) throws {
    try r.clickTextEdit(avoiding: nil)
    try r.expectFront(textEditID, "TextEdit in front again")
    let m = r.mark()
    try r.pageShortcut(n)
    r.check("app log: \u{2325}\u{2318}\(n) opens nothing", try r.none("trigger", since: m, for: 1.0), saw(r, m))
    r.expectFrontNow(textEditID, "TextEdit keeps the menu bar after \u{2325}\u{2318}\(n)")
}

/// \u{2325}\u{2318}n opens the shelf on page, then closes it again with the same shortcut.
private func expectPageShortcut(_ r: Run, _ n: Int, opens page: Fixture.Page) throws {
    let m = r.mark()
    try r.pageShortcut(n)
    let e = try r.expectShow("page_shortcut", since: m)
    r.check("app log: \u{2325}\u{2318}\(n) opens \(page.title)", r.dry ? nil : e.map { $0.page == page.id }, e?.summary ?? "no show")
    let m2 = r.mark()
    try r.pageShortcut(n)
    try r.expectHide("same_trigger", since: m2)
}

private let companionPage = Case("K7", "settings", "Pair TextEdit with Second and open it with Show shelf, including after a relaunch", blocked: standIn) { r in
    let pages = Fixture.pages()
    try r.restoringFixture {
        let tab = try pagesTab(r, "K7", pages)
        guard try r.click(tab?.control(pages[1].title), "Second's row", in: tab, on: .window) else { return }
        try pause(0.3)
        let selected = r.dry ? nil : r.settingsWindow
        guard try r.click(selected?.control("Pair App…"), "Pair App", in: selected, on: .window) else { return }

        @MainActor func sheet() -> HotbarWindow? {
            r.hotbarWindows.first { $0.has("Pair") && $0.has("Cancel") }
        }
        if !r.dry { _ = try waitUntil(3) { sheet() != nil } }
        let chooser = r.dry ? nil : sheet()
        let field = chooser?.control { $0.role == kAXTextFieldRole && ($0.placeholder == "Search apps" || $0.names("Search apps")) }
        guard try r.click(field, "Search apps", in: chooser, on: .window) else { return }
        try r.type("textedit")
        if !r.dry { _ = try waitUntil(5) { sheet()?.has("TextEdit") == true } }
        let matches = r.dry ? nil : sheet()
        guard try r.click(matches?.control("TextEdit"), "TextEdit", in: matches, on: .window) else { return }
        if !r.dry { _ = try waitUntil(2) { sheet()?.control("Pair")?.enabled == true } }
        let ready = r.dry ? nil : sheet()
        let mark = r.mark()
        guard try r.click(ready?.control("Pair"), "Pair", in: ready, on: .window) else { return }
        let saved = try r.next("saved", since: mark)
        let pairs = librarySettings(r)["companionPages"] as? [String: String]
        r.check("TextEdit and Second were saved as a pair", saved != nil && pairs == [textEditID: pages[1].id])
        if !r.dry { _ = try waitUntil(2) { sheet() == nil } }
        let paired = r.dry ? nil : r.settingsWindow
        r.check("Settings lists TextEdit after pairing", paired?.has("TextEdit"))
        try closeSettings(r, paired)
        try r.baseline(r.env)

        @MainActor func checkPair() throws {
            try r.expectFront(textEditID, "TextEdit is frontmost")
            let e = try openShelf(r)
            r.check("Show shelf opens Second", e?.page == pages[1].id)
            r.expectFrontNow(textEditID, "TextEdit keeps the menu bar")
            let m = r.mark()
            try r.shortcut()
            try r.expectHide("same_trigger", since: m)
            try r.expectFront(textEditID, "TextEdit stays in front on close")
        }
        try checkPair()
        try expectPageShortcut(r, 1, opens: pages[0])
        try r.relaunchKeeping(r.s.libraryURL)
        try checkPair()
    }
}

private let recorderClear = Case("K4", "settings", "Delete in a page's recorder clears its shortcut: the pill reads Record and \u{2325}\u{2318}2 opens nothing", blocked: standIn) { r in
    let pages = Fixture.pages()
    try r.restoringFixture {
        var w = try pagesTab(r, "K4", pages)
        r.check("AX: \(pages[1].title)'s recorder reads \u{2325}\u{2318}2 (schema 1's position)", r.dry ? nil : pill(w, pages[1])?.value == "\u{2325}\u{2318}2", pill(w, pages[1])?.summary ?? "no \(pages[1].title) shortcut button")
        w = try startRecording(r, w, pages[1])
        let m = r.mark()
        try r.panelKey("delete")
        try expectHotkeys(r, pages.count, since: m)
        r.check("app log: Delete is no combination (no shortcut_recorded)", r.dry ? nil : !r.events(since: m).contains { $0.event == "shortcut_recorded" }, saw(r, m))
        r.check("outside: the library file's \(pages[1].title) has no shortcut", r.dry ? nil : filePages(r).count == pages.count && fileShortcut(r, 1) == nil, describe(fileShortcut(r, 1)))
        let tab = r.dry ? nil : r.settingsWindow
        r.check("AX: \(pages[1].title)'s recorder reads Record", r.dry ? nil : showsRecord(pill(tab, pages[1])), pill(tab, pages[1])?.summary ?? "no \(pages[1].title) shortcut button")
        r.observe("cleared")
        try closeSettings(r, tab ?? w)
        try expectDeadPageShortcut(r, 2)
        try expectPageShortcut(r, 1, opens: pages[0])
    }
}

private let recorderReplace = Case("K5", "settings", "\u{2325}\u{2318}1 in Second's recorder shows Used by Fixture with Replace; Replace moves it to Second and Fixture reads Record", blocked: standIn) { r in
    let pages = Fixture.pages()
    try r.restoringFixture {
        var w = try pagesTab(r, "K5", pages)
        w = try startRecording(r, w, pages[1])
        let m = r.mark()
        try r.panelKey("opt+cmd+1")
        let clash = try r.next("shortcut_recorded", since: m)
        r.check("app log: shortcut_recorded hotbar for \u{2325}\u{2318}1, page \(pages[1].id)", clash.map { $0.reason == "hotbar" && $0.path == "\u{2325}\u{2318}1" && $0.page == pages[1].id },
                clash?.summary ?? "no shortcut_recorded within 1.5 s; \(saw(r, m))")
        try pause(0.3)
        w = r.dry ? nil : r.settingsWindow
        let line = "Recording, \u{2325}\u{2318}1, Used by \(pages[0].title)"
        r.check("AX: the recorder reads \"\(line)\"", r.dry ? nil : pill(w, pages[1])?.value == line, pill(w, pages[1])?.summary ?? "no \(pages[1].title) shortcut button")
        let replace = w?.control("Replace", roles: [kAXButtonRole])
        r.check("AX: a Replace button", r.dry ? nil : replace != nil, w.map { $0.controls.filter { $0.role == kAXButtonRole }.map(\.summary).joined(separator: "; ") } ?? "no Settings window")
        r.observe("used by \(pages[0].title)")
        let m2 = r.mark()
        guard try r.click(replace, "Replace", in: w, on: .window) else { return }
        try expectHotkeys(r, pages.count, since: m2)
        r.check("outside: the library file gives \u{2325}\u{2318}1 to \(pages[1].title) and none to \(pages[0].title)", r.dry ? nil : {
            let s = fileShortcut(r, 1)
            return fileShortcut(r, 0) == nil && s?["keyCode"] as? Int == 18 && s?["modifiers"] as? Int == 5
        }(), "\(pages[0].title) \(describe(fileShortcut(r, 0))), \(pages[1].title) \(describe(fileShortcut(r, 1)))")
        let tab = r.dry ? nil : r.settingsWindow
        r.check("AX: \(pages[1].title) reads \u{2325}\u{2318}1 and \(pages[0].title) reads Record", r.dry ? nil : pill(tab, pages[1])?.value == "\u{2325}\u{2318}1" && showsRecord(pill(tab, pages[0])) == true,
                [pill(tab, pages[0]), pill(tab, pages[1])].map { $0?.summary ?? "missing" }.joined(separator: "; "))
        r.check("AX: Replace is gone", r.dry ? nil : tab.map { $0.control("Replace", roles: [kAXButtonRole]) == nil }, "")
        r.observe("replaced")
        try closeSettings(r, tab ?? w)
        try r.clickTextEdit(avoiding: nil)
        try r.expectFront(textEditID, "TextEdit in front again")
        try expectPageShortcut(r, 1, opens: pages[1])
    }
}

/// The delete confirmation: the Hotbar window (or Settings' sheet) showing the question and Delete.
private func deleteAlert(_ r: Run, _ page: Fixture.Page) -> HotbarWindow? {
    let question = "Delete \u{201C}\(page.title)\u{201D}?"
    return r.hotbarWindows.first { w in w.controls.contains { $0.label.contains(question) || $0.value.contains(question) } && w.control("Delete", roles: [kAXButtonRole]) != nil }
}

/// Selects page's row and clicks \u{2212}; expects the confirmation with its message, Cancel and Delete.
private func askToDelete(_ r: Run, _ page: Fixture.Page) throws -> HotbarWindow? {
    var w = r.dry ? nil : r.settingsWindow
    try r.click(w?.control(page.title), "\(page.title)'s row", in: w, on: .window)
    try pause(0.3)
    w = r.dry ? nil : r.settingsWindow
    let minus = w?.control("Remove page", roles: [kAXButtonRole])
    r.check("AX: \u{2212} is on with \(page.title) selected", r.dry ? nil : minus?.enabled, minus?.summary ?? "no Remove page button")
    try r.click(minus, "\u{2212} (Remove page)", in: w, on: .window)
    var alert: HotbarWindow?
    let shown = r.dry ? nil : try waitUntil(1.5) { alert = deleteAlert(r, page); return alert != nil }
    r.check("AX: Delete \u{201C}\(page.title)\u{201D}? with Its apps stay on your Mac., Cancel and Delete", shown.map { $0 && alert.map { a in a.texts.contains { $0.contains("Its apps stay on your Mac.") } && a.control("Cancel", roles: [kAXButtonRole]) != nil } == true },
            alert.map { $0.controls.filter { !$0.label.isEmpty || !$0.value.isEmpty }.prefix(20).map(\.summary).joined(separator: "; ") } ?? "AX windows \(r.hotbarWindows.map { "\($0.title.debugDescription) at \(rect($0.frame)): \($0.controls.prefix(12).map(\.summary).joined(separator: "; "))" })")
    r.observe("delete \(page.title)")
    return alert
}

private let pageDelete = Case("K6", "settings", "\u{2212} on a page with apps asks Delete \u{201C}Third\u{201D}?: Cancel keeps it, Delete removes it", blocked: standIn) { r in
    let pages = Fixture.pages()
    try r.restoringFixture {
        let w = try pagesTab(r, "K6", pages)
        let third = pages[2]
        var alert = try askToDelete(r, third)
        let m = r.mark()
        try r.click(alert?.control("Cancel", roles: [kAXButtonRole]), "the alert's Cancel", in: alert, on: .window)
        r.check("outside: the alert goes", r.dry ? nil : try waitUntil(1.5) { deleteAlert(r, third) == nil }, "AX windows \(r.hotbarWindows.map(\.title))")
        r.check("app log: Cancel removes nothing", try r.none("setting_changed", since: m, for: 0.4) { $0.reason == "page_removed" }, saw(r, m))
        r.check("outside: the library file keeps \(pages.count) pages", r.dry ? nil : filePages(r).count == pages.count, "\(filePages(r).map { $0["title"] ?? "?" })")
        alert = try askToDelete(r, third)
        let m2 = r.mark()
        try r.click(alert?.control("Delete", roles: [kAXButtonRole]), "the alert's Delete", in: alert, on: .window)
        let removed = try r.next("setting_changed", since: m2) { $0.reason == "page_removed" }
        r.check("app log: setting_changed page_removed, page \(third.id)", removed.map { $0.page == third.id }, removed?.summary ?? "no page_removed within 1.5 s; \(saw(r, m2))")
        try expectHotkeys(r, pages.count, since: m2)
        r.check("outside: the library file holds \(pages[0].title) and \(pages[1].title) only", r.dry ? nil : filePages(r).compactMap { $0["id"] as? String } == [pages[0].id, pages[1].id],
                "\(filePages(r).map { $0["id"] ?? "?" })")
        try pause(0.3)
        let tab = r.dry ? nil : r.settingsWindow
        r.check("AX: the alert is gone and \(third.title) has no row", r.dry ? nil : deleteAlert(r, third) == nil && tab.map { pill($0, third) == nil } == true, pill(tab, third)?.summary ?? "")
        r.observe("deleted")
        try closeSettings(r, tab ?? w)
    }
}

// MARK: The Dock icon's color from Settings

/// Opens a page's color pop-up on the Pages tab and clicks a color in it.
private func pickColor(_ r: Run, _ page: Fixture.Page, _ name: String) throws {
    let w = r.dry ? nil : r.settingsWindow
    guard try r.click(w?.control("\(page.title) colorway", roles: [kAXButtonRole]), "\(page.title)'s color", in: w, on: .window), !r.dry else { return }
    @MainActor func tile() -> CGRect? {
        r.targetWindows.lazy.compactMap { AX.find($0, depth: 24) { AX.role($0) == kAXButtonRole && AX.label($0) == name } }.first.flatMap(AX.frame)
    }
    guard try waitUntil(2, { tile() != nil }) else { return r.check("AX: the pop-up offers \(name)", false, "windows \(r.targetWindows.map(AX.role))") }
    try pause(0.4)
    guard let frame = tile() else { return }
    try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .popover)
}

/// Drags a page's row on the Pages tab to just below another one.
private func dragRow(_ r: Run, _ page: Fixture.Page, below other: Fixture.Page) throws {
    guard !r.dry else { return r.record("would-drag-row", [:]) }
    guard let w = r.settingsWindow, let from = w.control(page.title)?.frame, let to = w.control(other.title)?.frame else {
        throw DriveError.setup("the Pages tab lacks \(page.title) or \(other.title)")
    }
    let start = CGPoint(x: from.midX, y: from.midY), end = CGPoint(x: from.midX, y: to.midY + 18)
    try r.require(.window, at: start, "picking up \(page.title)'s row")
    try r.input.move(to: start)
    try r.input.mouseDown(at: start)
    try r.input.hold(0.2)
    try r.input.drag(to: CGPoint(x: start.x, y: start.y + 12), duration: 0.2)
    try r.input.drag(to: end, duration: 0.4)
    try r.input.hold(0.4)
    try r.input.mouseUp()
}

private let dockIconSettings = Case("K8", "dock-icon", "Settings changes the Dock icon at once: the shown page's color, the next page's when it's deleted, and General's on a page with no color; another page's color and a reorder leave it alone", blocked: { r in
    standIn(r) ?? (Shots.allowed ? nil : "screen capture is not granted to this process, and K8 reads the icon from pixels")
}) { r in
    let pages = Fixture.colored(Fixture.pages(), ["ember", nil, "frost"])
    try r.restoringFixture {
        try r.relaunch("K8") { try Fixture.write(pages, to: $0, settings: ["icon": "tide"]) }
        try r.expectDockIcon("ember", since: r.launchMark, "at launch")
        var e = try openShelf(r)
        var w = try openSettingsFromGear(r, e)
        try r.click(w?.control("Pages", roles: [kAXButtonRole, kAXRadioButtonRole, kAXCheckBoxRole]), "the Pages tab", in: w, on: .window)
        try pause(0.4)
        w = r.dry ? nil : r.settingsWindow
        let own = w?.control("\(pages[1].title) colorway", roles: [kAXButtonRole])
        r.check("AX: a page with no color reads General's, Tide", r.dry ? nil : own?.value == "Tide", own?.summary ?? "no \(pages[1].title) colorway button")

        var m = r.mark()
        try pickColor(r, pages[2], "Fern")
        _ = try r.next("saved", since: m)
        try r.expectDockIconKept("ember", since: m, "another page's color picked")
        m = r.mark()
        try pickColor(r, pages[0], "Frost")
        try r.expectDockIcon("frost", since: m, "the shown page's color picked")
        r.observe("page color picked")

        m = r.mark()
        try dragRow(r, pages[0], below: pages[1])
        let moved = try r.next("setting_changed", since: m) { $0.reason == "page_moved" }
        r.check("app log: \(pages[0].title) moves below \(pages[1].title)", moved.map { $0.page == pages[0].id }, moved?.summary ?? "no page_moved within 1.5 s; \(saw(r, m))")
        try r.expectDockIconKept("frost", since: m, "the shown page moved")

        let alert = try askToDelete(r, pages[0])
        m = r.mark()
        try r.click(alert?.control("Delete", roles: [kAXButtonRole]), "the alert's Delete", in: alert, on: .window)
        try r.expectDockIcon("fern", since: m, "the shown page deleted")
        try closeSettings(r, r.dry ? nil : r.settingsWindow)

        try r.clickTextEdit(avoiding: nil)
        m = r.mark()
        try r.pageShortcut(2)
        e = try r.expectShow("page_shortcut", since: m)
        try r.expectDockIcon("tide", since: m, "on a page with no color")
        w = try openSettingsFromGear(r, e)
        try r.click(w?.control("General", roles: [kAXButtonRole, kAXRadioButtonRole, kAXCheckBoxRole]), "the General tab", in: w, on: .window)
        try pause(0.4)
        w = r.dry ? nil : r.settingsWindow
        m = r.mark()
        try r.click(w?.control("Ember", roles: [kAXButtonRole]), "General's Ember", in: w, on: .window)
        try r.expectDockIcon("ember", since: m, "General's color picked")
        r.observe("general color picked")
        try closeSettings(r, w)
    }
}

// MARK: Search, number keys and the filter

private let search = Case("L1", "search", "Typing on the open shelf searches every page; Esc clears the search, then closes", blocked: { r in
    if let why = standIn(r) { return why }
    let n = expectedMatches(r, "cal").count
    return (1...6).contains(n) ? nil : "L1 needs 1 to 6 fixture apps matching \"cal\" so every tile fits one row; this Mac gives \(n)"
}) { r in
    let query = "cal", expected = expectedMatches(r, query)
    let before = r.text()
    let e = try openShelf(r)
    let m = r.mark()
    try r.type(query)
    try pause(0.4)
    let lines = r.events(since: m).filter { $0.event == "search" }
    let prefixes = (1...query.count).map { String(query.prefix($0)) }
    r.check("app log: a search line per letter (\(prefixes.joined(separator: ", ")))", r.dry ? nil : lines.map { $0.reason ?? "" } == prefixes, lines.map(\.summary).joined(separator: " | "))
    r.check("app log: \(expected.count) results across every page (\(expected.map(appName).joined(separator: ", ")))", r.dry ? nil : lines.last?.index == expected.count, lines.last?.summary ?? "no search line")
    let ax = r.dry ? nil : r.shelfAX(e)
    let field = ax?.control { ($0.role == kAXTextFieldRole || $0.role == "AXSearchField") && $0.value == query }
    r.check("AX: the search field holds \"\(query)\"", r.dry ? nil : field != nil, ax.map { $0.controls.filter { $0.role == kAXTextFieldRole }.map(\.summary).joined(separator: "; ") } ?? "no shelf in the AX tree")
    r.check("AX: a tile for each result", r.dry ? nil : ax.map { w in expected.allSatisfy { app in w.controls.contains { $0.label == appName(app) } } },
            ax.map { $0.controls.filter { $0.role == kAXButtonRole }.map(\.label).joined(separator: ", ") } ?? "no shelf in the AX tree")
    r.check("outside: TextEdit's text is unchanged (the letters went to the shelf)", r.text() == before, "\(before.count) chars before, \(r.text().count) after")
    r.expectFrontNow(textEditID, "TextEdit keeps the menu bar while searching")
    r.observe("search")
    let m2 = r.mark()
    try r.esc()
    let closed = try r.next("search_closed", since: m2)
    r.check("app log: the first Esc ends the search (search_closed esc)", closed.map { $0.reason == "esc" }, closed?.summary ?? "no search_closed within 1.5 s; \(saw(r, m2))")
    r.check("app log: the first Esc leaves the shelf open", try r.none("hide", since: m2, for: 0.5), saw(r, m2))
    let cleared = r.dry ? nil : r.shelfAX(e)
    r.check("AX: no search text left", r.dry ? nil : cleared.map { !$0.controls.contains { $0.role == kAXTextFieldRole && !$0.value.isEmpty } }, cleared.map { $0.controls.filter { $0.role == kAXTextFieldRole }.map(\.summary).joined(separator: "; ") } ?? "no shelf in the AX tree")
    let m3 = r.mark()
    try r.esc()
    try r.expectHide("esc", since: m3)
}

/// Mean luma of an icon's middle 32 \u{00D7} 32 pt, sampled every 4 pt, from a capture saved under screens/. Nil without
/// the screen-capture grant.
private func iconLuma(_ r: Run, at p: CGPoint?, _ label: String) -> Double? {
    guard !r.dry, let p, Shots.allowed else { return nil }
    let file = URL(fileURLWithPath: r.s.out).appending(path: "screens/\(r.caseID)_tile_\(label).png")
    guard let pixels = Shots.capture(CGRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48), to: file) else { return nil }
    r.record("screenshot", ["label": "tile \(label)", "files": [file.path]])
    let steps = stride(from: -16.0, through: 16.0, by: 4.0)
    let values = steps.flatMap { dy in steps.map { dx in pixels.luma(at: CGPoint(x: p.x + dx, y: p.y + dy)) } }.filter { $0 >= 0 }
    return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
}

private let numberKeys = Case("L2", "number-keys", "With Number keys open apps on, a digit darkens its tile on key-down and opens it on key-up, and with a search opens the numbered result", blocked: { r in
    if let why = standIn(r) { return why }
    guard let i = r.calculatorIndex else { return "Calculator is not on this run's page" }
    if i >= 9 { return "Calculator is in cell \(i + 1); digits reach the first nine" }
    return expectedMatches(r, "calc").first.map(appName) == "Calculator" ? nil : "\"calc\" doesn't put Calculator first on this Mac"
}) { r in
    let digit = (r.calculatorIndex ?? 0) + 1
    try r.restoringFixture {
        try r.relaunch("L2") { try Fixture.write(Fixture.pages(), to: $0, settings: ["numberKeys": true]) }
        r.check("outside: the library file has number keys on", r.dry ? nil : librarySettings(r)["numberKeys"] as? Bool == true, "settings \(librarySettings(r))")
        try r.launching([calculatorID]) { try launchByDigit(r, digit) }
    }
}

/// L2 on a library with number keys on: the held digit, its launch, then the numbered search result.
private func launchByDigit(_ r: Run, _ digit: Int) throws {
    let e = try openShelf(r)
    try pause(0.3)
    let tile = e.map { r.shelfIconPoint(digit - 1, $0) }
    let rest = iconLuma(r, at: tile, "rest")
    let m = r.mark()
    try r.holdKey("\(digit)")
    try pause(0.3)
    let held = iconLuma(r, at: tile, "held")
    r.check("app log: nothing launches while \(digit) is held", try r.none("launch", since: m, for: 0.2), saw(r, m))
    r.check("pixels: Calculator's tile darkens while \(digit) is held", rest.flatMap { a in held.map { b in a > 0 && b <= a * 0.9 } },
            "mean luma \(rest.map { String(format: "%.1f", $0) } ?? "none") at rest, \(held.map { String(format: "%.1f", $0) } ?? "none") held; darker needs 10% or more (the pressed icon is 20% black over the icon)")
    if let press = r.events(since: m).first(where: { $0.event == "press" }) { r.note("key-down logged \(press.summary)") }
    r.observe("digit held")
    let m1 = r.mark()
    try r.releaseKey()
    let launch = try r.next("launch", since: m1)
    r.check("app log: \(digit)'s key-up launches Calculator, reason number", r.dry ? nil : launch.map { $0.app == calculatorID && $0.reason == "number" }, launch?.summary ?? "no launch within 1.5 s; \(saw(r, m1))")
    try r.expectHide("launch", since: m1)
    try r.expectFront(calculatorID, "Calculator comes to the front", timeout: 5)
    try pause(0.5)
    try r.clickTextEdit(avoiding: nil)
    try r.expectFront(textEditID, "TextEdit back in front, Calculator still running")
    _ = try openShelf(r)
    let m2 = r.mark()
    try r.type("calc")
    try pause(0.3)
    let searched = r.events(since: m2).last { $0.event == "search" }
    r.check("app log: the search for \"calc\" has \(expectedMatches(r, "calc").count) results", r.dry ? nil : searched.map { $0.reason == "calc" && $0.index == expectedMatches(r, "calc").count }, searched?.summary ?? "no search line")
    let m3 = r.mark()
    try r.type("1")
    let result = try r.next("launch", since: m3)
    r.check("app log: 1 opens the first result, Calculator, reason number", r.dry ? nil : result.map { $0.app == calculatorID && $0.reason == "number" }, result?.summary ?? "no launch within 1.5 s; \(saw(r, m3))")
    r.check("app log: the digit doesn't join the search text", r.dry ? nil : !r.events(since: m3).contains { $0.event == "search" && $0.reason == "calc1" }, saw(r, m3))
    try r.expectHide("launch", since: m3)
    try r.expectFront(calculatorID, "the running Calculator comes to the front", timeout: 3)

    try r.clickTextEdit(avoiding: nil)
    try r.expectFront(textEditID, "TextEdit back in front before the filtered search")
    let shelf = try openShelf(r)
    _ = try applyRunning(r, shelf)
    try r.type("calc")
    try pause(0.3)
    let ax = r.dry ? nil : r.shelfAX(shelf)
    let clear = ax?.control("Clear Filter", roles: [kAXButtonRole])
    r.check("AX: Calculator matches inside Running", ax?.has("Calculator"), ax?.texts.joined(separator: ", ") ?? "no shelf")
    let m4 = r.mark()
    try r.holdKey("1")
    try r.click(clear, "the filter token's clear button", in: ax, on: .shelf)
    let cleared = try r.next("filter_cleared", since: m4)
    r.check("app log: the filter clears while 1 is held", cleared.map { $0.reason == "x" }, saw(r, m4))
    r.check("app log: the refresh doesn't launch Calculator", try r.none("launch", since: m4, for: 0.2), saw(r, m4))
    let m5 = r.mark()
    try r.releaseKey()
    try r.expectHide("launch", since: m5)
    try r.expectFront(calculatorID, "Calculator comes to the front after the refresh", timeout: 3)
    let launches = r.events(since: m5).filter { $0.event == "launch" }
    r.check("app log: key-up launches the unchanged first result once", r.dry ? nil :
            launches.count == 1 && launches.first?.app == calculatorID && launches.first?.reason == "number", saw(r, m5))
}

/// The shelf's search field, an AX text field (or search field) named Search.
private func searchField(_ w: HotbarWindow?) -> Control? {
    w?.control { ($0.role == kAXTextFieldRole || $0.role == "AXSearchField") && $0.label == "Search" }
}

private let emptySearch = Case("L4", "search", "The header's search button opens an empty field reading Search over the unchanged page; Esc ends the search, then closes", blocked: standIn) { r in
    let names = onDisk(Array(r.pages.prefix(1))).map(appName)
    let tiles = { (w: HotbarWindow?) in w.map { w in names.filter { n in !w.controls.contains { $0.label == n } } } }
    let e = try openShelf(r)
    let ax = r.dry ? nil : r.shelfAX(e)
    r.check("AX: a tile for each of page 1's \(names.count) apps before the click", r.dry ? nil : tiles(ax).map(\.isEmpty), tiles(ax).map { "missing \($0)" } ?? "no shelf in the AX tree")
    let m = r.mark()
    guard try r.click(ax?.control("Search", roles: [kAXButtonRole]), "the header's Search button", in: ax, on: .shelf) else { return }
    try pause(0.4)
    let open = r.dry ? nil : r.shelfAX(e)
    let field = searchField(open)
    r.check("AX: an empty search field reading Search", r.dry ? nil : field.map { $0.value.isEmpty && $0.placeholder == "Search" },
            field?.summary ?? open.map { $0.controls.filter { $0.role == kAXTextFieldRole }.map(\.summary).joined(separator: "; ") } ?? "no shelf in the AX tree")
    r.check("AX: the page's tiles stay, all \(names.count)", r.dry ? nil : tiles(open).map(\.isEmpty), tiles(open).map { "missing \($0)" } ?? "no shelf in the AX tree")
    r.check("app log: no search with text and the shelf stays open", r.dry ? nil : !r.events(since: m).contains { ($0.event == "search" && !($0.reason ?? "").isEmpty) || $0.event == "hide" }, saw(r, m))
    r.check("outside: the shelf keeps its frame", r.dry ? nil : r.shelfWindow(e) != nil, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
    r.observe("empty search")
    let m2 = r.mark()
    try r.esc()
    let closed = try r.next("search_closed", since: m2)
    r.check("app log: the first Esc ends the search (search_closed esc)", closed.map { $0.reason == "esc" }, closed?.summary ?? "no search_closed within 1.5 s; \(saw(r, m2))")
    r.check("app log: the first Esc leaves the shelf open", try r.none("hide", since: m2, for: 0.4), saw(r, m2))
    let after = r.dry ? nil : r.shelfAX(e)
    r.check("AX: the search field is gone", r.dry ? nil : after.map { searchField($0) == nil }, after.map { $0.controls.filter { $0.role == kAXTextFieldRole }.map(\.summary).joined(separator: "; ") } ?? "no shelf in the AX tree")
    let m3 = r.mark()
    try r.esc()
    try r.expectHide("esc", since: m3)
}

/// The fixture apps that run now, in a filter's scope (this_page or all_pages).
private func runningCount(_ r: Run, scope: String) -> Int {
    let pool = scope == "all_pages" ? onDisk(r.pages) : onDisk(Array(r.pages.prefix(1)))
    return pool.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID).isEmpty }.count
}

private let filterItems = ["All Apps", "Running", "Recently Used", "Not Used in 30 Days", "Category", "This Page", "All Pages"]

/// \u{2318}F opens the filter menu; a click on Running applies it. Returns the filter line.
private func applyRunning(_ r: Run, _ e: StateEvent?) throws -> StateEvent? {
    let m = r.mark()
    try r.shelfKey("cmd+f")
    let shown = r.dry ? nil : try waitUntil(1.5) { r.pageMenuWindow() != nil }
    r.check("outside: \u{2318}F puts Hotbar's filter menu on screen", shown, "target windows \(World.windows(pid: r.targetPID).map(\.json))")
    let items = r.dry ? [] : r.pageMenuItems()
    r.check("AX: the menu offers \(filterItems.joined(separator: ", "))", r.dry ? nil : filterItems.allSatisfy { t in items.contains { $0.title == t } }, "\(items.map(\.title))")
    r.observe("filter menu")
    if let f = items.first(where: { $0.title == "Running" })?.frame {
        try r.click(CGPoint(x: f.midX, y: f.midY), on: .menu)
    } else if !r.dry {
        throw DriveError.setup("the filter menu has no Running item with a frame; items \(items.map(\.title))")
    }
    let line = try r.next("filter", since: m)
    let scope = line?.reason?.split(separator: "/").last.map(String.init) ?? ""
    let want = runningCount(r, scope: scope)
    r.check("app log: filter running/<scope> with the fixture apps running there (\(want))", r.dry ? nil : line.map { $0.reason?.hasPrefix("running/") == true && $0.index == want },
            line?.summary ?? "no filter line within 1.5 s; \(saw(r, m))")
    r.check("outside: the menu closes", r.dry ? nil : try waitUntil(1) { r.pageMenuWindow() == nil }, "target windows \(World.windows(pid: r.targetPID).map(\.json))")
    return line
}

private let filter = Case("L3", "filter", "\u{2318}F's Running filter titles the shelf with its count, \u{00D7} clears it, and Esc clears the search, then the filter, then closes", blocked: standIn) { r in
    let alreadyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: calculatorID).isEmpty
    try r.launching([calculatorID]) {
        r.record("action", ["open": "-g -j -a \(Fixture.calculator)"])
        if !r.dry {
            _ = shell("/usr/bin/open", ["-g", "-j", "-a", Fixture.calculator])
            _ = try waitUntil(5) { !NSRunningApplication.runningApplications(withBundleIdentifier: calculatorID).isEmpty }
        }
        let e = try openShelf(r)
        let line = try applyRunning(r, e)
        try pause(0.3)
        let title = "Running \u{00B7} \(line?.index ?? 0)"
        var ax = r.dry ? nil : r.shelfAX(e)
        let titled = ax?.control { $0.names(title) }
        r.check("AX: Running includes Calculator", ax?.has("Calculator"), ax?.texts.joined(separator: ", ") ?? "no shelf")
        r.check("AX: the title reads \"\(title)\"", r.dry ? nil : titled != nil, ax.map { $0.texts.prefix(12).joined(separator: " | ") } ?? "no shelf in the AX tree")
        r.observe("Running applied")
        let named = ["Clear Filter", "Clear filter", "Remove Filter", "Remove filter", "Clear"].lazy.compactMap { ax?.control($0, roles: [kAXButtonRole]) }.first
        let beside = titled.flatMap { t in ax?.controls.filter { $0.role == kAXButtonRole && $0.frame.minX >= t.frame.maxX - 2 && abs($0.frame.midY - t.frame.midY) < 8 }.min { $0.frame.minX < $1.frame.minX } }
        let m = r.mark()
        try r.click(named ?? beside, "the \u{00D7} beside the title", in: ax, on: .shelf)
        let cleared = try r.next("filter_cleared", since: m)
        r.check("app log: filter_cleared x", cleared.map { $0.reason == "x" }, cleared?.summary ?? "no filter_cleared within 1.5 s; \(saw(r, m))")
        r.check("app log: \u{00D7} leaves the shelf open", try r.none("hide", since: m, for: 0.4), saw(r, m))
        let page = r.pages.first?.title ?? "Fixture"
        ax = r.dry ? nil : r.shelfAX(e)
        r.check("AX: the title is \(page) again", r.dry ? nil : ax.map { $0.has(page) && !$0.texts.contains { $0.hasPrefix("Running \u{00B7}") } }, ax.map { $0.texts.prefix(12).joined(separator: " | ") } ?? "no shelf in the AX tree")
        _ = try applyRunning(r, e)
        let m2 = r.mark()
        try r.type("c")
        let searched = try r.next("search", since: m2)
        r.check("app log: typing searches within the filter", searched.map { $0.reason == "c" }, searched?.summary ?? "no search line within 1.5 s; \(saw(r, m2))")
        let m3 = r.mark()
        try r.esc()
        let closed = try r.next("search_closed", since: m3)
        r.check("app log: Esc 1 clears the search (search_closed esc)", closed.map { $0.reason == "esc" }, closed?.summary ?? "no search_closed within 1.5 s; \(saw(r, m3))")
        r.check("app log: Esc 1 keeps the filter and the shelf", try r.none("filter_cleared", since: m3, for: 0.4).map { $0 && !r.events(since: m3).contains { $0.event == "hide" } }, saw(r, m3))
        let m4 = r.mark()
        try r.esc()
        let dropped = try r.next("filter_cleared", since: m4)
        r.check("app log: Esc 2 clears the filter (filter_cleared esc)", dropped.map { $0.reason == "esc" }, dropped?.summary ?? "no filter_cleared within 1.5 s; \(saw(r, m4))")
        r.check("app log: Esc 2 keeps the shelf", try r.none("hide", since: m4, for: 0.4), saw(r, m4))
        let m5 = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m5)
    }
    guard !alreadyRunning else { return r.note("Calculator was already running; leave it open and skip the quit check") }
    let quit = r.dry ? nil : try waitUntil(3) { NSRunningApplication.runningApplications(withBundleIdentifier: calculatorID).isEmpty }
    r.check("outside: Calculator quit with the shelf closed", quit)
    let reopened = try openShelf(r)
    let next = try applyRunning(r, reopened)
    let ax = r.dry ? nil : r.shelfAX(reopened)
    r.check("AX: the next Running filter excludes Calculator", ax.map {
        $0.has("Running \u{00B7} \(next?.index ?? 0)") && !$0.has("Calculator")
    }, ax?.texts.joined(separator: ", ") ?? "no shelf")
    let end = r.mark()
    try r.shortcut()
    try r.expectHide("same_trigger", since: end)
}

// MARK: The ask card and Feedback

/// The ask card's buttons inside the strip at the top of the shelf: Send feedback, Star on GitHub and the \u{00D7}.
private func askCard(_ r: Run, _ e: StateEvent?) -> (window: HotbarWindow?, send: Control?, star: Control?, close: Control?) {
    guard !r.dry, let e, let w = r.shelfAX(e) else { return (nil, nil, nil, nil) }
    let strip = CGRect(x: e.cg.minX, y: e.cg.minY, width: e.cg.width, height: Shelf.strip)
    let buttons = w.controls.filter { $0.role == kAXButtonRole && strip.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
    let send = buttons.first { $0.label == "Send feedback" }, star = buttons.first { $0.label == "Star on GitHub" }
    let close = buttons.first { $0.label == "Close" || $0.label == "Dismiss" } ?? buttons.first { $0.label != "Send feedback" && $0.label != "Star on GitHub" }
    return (w, send, star, close)
}

/// Opens with the shortcut and checks the card is there: ask_card shown, the shelf 56 pt taller, its texts and buttons.
private func expectCard(_ r: Run, usual: Double) throws -> StateEvent? {
    let m = r.mark()
    try r.shortcut()
    let e = try r.expectShow("hotkey", since: m)
    let shown = try r.next("ask_card", since: m) { $0.reason == "shown" }
    r.check("app log: ask_card shown", shown != nil, shown?.summary ?? "no ask_card shown within 1.5 s; \(saw(r, m))")
    r.check("app log: the card makes the shelf 56 pt taller (\(Int(usual + Shelf.strip)) pt)", r.dry ? nil : e.map { $0.frame[3] == usual + Shelf.strip }, "height \(e.map { Int($0.frame[3]) } ?? 0), \(Int(usual)) without the card")
    try pause(0.3)
    let card = askCard(r, e)
    r.check("AX: \"Enjoying Hotbar?\" with Send feedback, Star on GitHub and \u{00D7}", r.dry ? nil : card.window.map { $0.has("Enjoying Hotbar?") } == true && card.send != nil && card.star != nil && card.close != nil,
            card.window.map { $0.controls.filter { $0.role == kAXButtonRole || $0.role == kAXStaticTextRole }.prefix(16).map(\.summary).joined(separator: "; ") } ?? "no shelf in the AX tree")
    r.observe("ask card")
    return e
}

/// Opens with the shortcut and checks there's no card: no ask_card shown and the usual height. Closes again.
private func expectNoCard(_ r: Run, usual: Double, _ when: String) throws {
    let m = r.mark()
    try r.shortcut()
    let e = try r.expectShow("hotkey", since: m)
    r.check("app log: \(when): no ask card", try r.none("ask_card", since: m, for: 0.6) { $0.reason == "shown" }, saw(r, m))
    r.check("app log: \(when): the usual height (\(Int(usual)) pt)", r.dry ? nil : e.map { $0.frame[3] == usual }, "height \(e.map { Int($0.frame[3]) } ?? 0)")
    try r.close()
}

/// A first open on a fresh preferences domain, then a relaunch one day later: the next open shows the card.
private func secondDay(_ r: Run, _ id: String, usual: Double) throws -> StateEvent? {
    try r.relaunch("\(id)-day0", freshDefaults: true) { try Fixture.write(to: $0) }
    try expectNoCard(r, usual: usual, "the first day")
    try r.relaunch("\(id)-day1", env: ["HOTBAR_TODAY_OFFSET": "1"]) { try Fixture.write(to: $0) }
    return try expectCard(r, usual: usual)
}

private let askCardCase = Case("M1", "ask-card", "The ask card shows on the second day of use; \u{00D7} closes it for good and the shelf keeps its grid in place", blocked: standIn) { r in
    let usual = Shelf.height(Fixture.pages())
    try r.restoringFixture {
        let e = try secondDay(r, "M1", usual: usual)
        let card = askCard(r, e)
        let m = r.mark()
        guard try r.click(card.close, "the ask card's \u{00D7}", in: card.window, on: .shelf) else { return }
        let closed = try r.next("ask_card", since: m) { $0.reason == "close" }
        r.check("app log: ask_card close", closed != nil, closed?.summary ?? "no ask_card close within 1.5 s; \(saw(r, m))")
        r.check("app log: \u{00D7} leaves the shelf open", try r.none("hide", since: m, for: 0.3), saw(r, m))
        let shrunk = r.dry ? nil : try waitUntil(1) {
            World.windows(pid: r.targetPID).contains { e != nil && abs($0.bounds.height - usual) <= 1 && abs($0.bounds.maxY - e!.cg.maxY) <= 1 && abs($0.bounds.minX - e!.cg.minX) <= 1 }
        }
        r.check("outside: the strip goes and the header, grid and dots stay put (bottom edge unchanged)", shrunk, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) }), card frame \(e.map { rect($0.cg) } ?? [])")
        r.observe("card closed")
        try r.close()
        try expectNoCard(r, usual: usual, "the same day after \u{00D7}")
        try r.relaunch("M1-day2", env: ["HOTBAR_TODAY_OFFSET": "2"]) { try Fixture.write(to: $0) }
        try expectNoCard(r, usual: usual, "the next day")
    }
}

private let feedbackFromCard = Case("M2", "feedback", "The ask card's Send feedback opens Feedback; Cancel closes it", blocked: standIn) { r in
    let usual = Shelf.height(Fixture.pages())
    try r.restoringFixture {
        let e = try secondDay(r, "M2", usual: usual)
        let card = askCard(r, e)
        let m = r.mark()
        guard try r.click(card.send, "the ask card's Send feedback", in: card.window, on: .shelf) else { return }
        let pressed = try r.next("ask_card", since: m) { $0.reason == "feedback" }
        r.check("app log: ask_card feedback", pressed != nil, pressed?.summary ?? "no ask_card feedback within 1.5 s; \(saw(r, m))")
        let w = try expectFeedbackOpened(r, "ask_card", since: m)
        try cancelFeedback(r, w)
    }
}

/// Whether an item of an open menu-bar menu shows the highlight, as evidence before letting go on it.
private func highlighted(_ r: Run, _ menu: String, _ title: String) -> Bool? {
    guard let bar = r.menuBarItem(menu)?.el, let list = AX.children(bar).first(where: { AX.role($0) == kAXMenuRole }),
          let item = AX.children(list).first(where: { (AX.get($0, kAXTitleAttribute) as String?) == title }) else { return nil }
    return AX.get(item, kAXSelectedAttribute) as Bool?
}

private let feedbackFromHelp = Case("M3", "feedback", "Help › Send Feedback… opens Feedback; Cancel closes it", blocked: standIn) { r in
    try r.restoringFixture {
        let e = try openShelf(r)
        let settings = try openSettingsFromGear(r, e)
        let help = r.dry ? nil : r.menuBarItem("Help")
        if let f = help?.frame {
            try r.click(CGPoint(x: f.midX, y: f.midY), on: .menuBar)
        } else if !r.dry {
            throw DriveError.setup("Hotbar's menu bar has no Help item while Hotbar is in front")
        }
        let open = r.dry ? nil : try waitUntil(1.5) { r.pageMenuWindow() != nil }
        r.check("outside: the Help menu is on screen after the click on Help", open, "target windows \(World.windows(pid: r.targetPID).map(\.json))")
        let items = r.dry ? [] : r.menuBarMenu("Help")
        r.check("AX: Help lists Send Feedback\u{2026} and Hotbar Website", r.dry ? nil : ["Send Feedback\u{2026}", "Hotbar Website"].allSatisfy { t in items.contains { $0.title == t } }, "\(items.map(\.title))")
        r.observe("Help menu")
        let m = r.mark()
        if r.dry || items.contains(where: { $0.title == "Send Feedback\u{2026}" }) {
            var lit: Bool?
            for _ in 0..<3 {
                try r.panelKey("down")
                try pause(0.2)
                lit = r.dry ? nil : highlighted(r, "Help", "Send Feedback\u{2026}")
                if lit != false { break }
            }
            r.record("menu-item", ["title": "Send Feedback\u{2026}", "highlighted": lit.map { $0 as Any } ?? NSNull()])
            r.check("AX: Down from Help's search field highlights Send Feedback\u{2026}", lit, "AXSelected \(lit.map { "\($0)" } ?? "unreadable")")
            try r.panelKey("return")
        } else {
            try r.panelKey("esc")
            throw DriveError.setup("the Help menu has no Send Feedback\u{2026} item; items \(items.map(\.title))")
        }
        let w = try expectFeedbackOpened(r, "help", since: m)
        try cancelFeedback(r, w)
        try closeSettings(r, r.dry ? nil : r.settingsWindow ?? settings)
    }
}

private let feedbackSend = Case("M4", "feedback", "Settings › Send… opens Feedback; a failed send offers Try Again, which sends once, then Done closes", blocked: standIn) { r in
    let listener = try FeedbackListener(statuses: [500, 200])
    defer { listener.stop() }
    guard let url = listener.url() else { throw DriveError.setup("the loopback listener got no port") }
    r.record("listener", ["url": url, "statuses": [500, 200]])
    try r.restoringFixture {
        try r.relaunch("M4", env: ["HOTBAR_FEEDBACK_URL": url]) { try Fixture.write(to: $0) }
        let e = try openShelf(r)
        let settings = try openSettingsFromGear(r, e)
        let m = r.mark()
        guard try r.click(settings?.control("Send feedback", roles: [kAXButtonRole]), "Settings › Feedback › Send\u{2026}", in: settings, on: .window) else { return }
        var w = try expectFeedbackOpened(r, "settings", since: m)
        try r.click(w?.control { $0.role == kAXTextAreaRole }, "Feedback's message editor", in: w, on: .window)
        try pause(0.3)
        try r.type(feedbackMessage)
        try pause(0.3)
        w = r.dry ? nil : r.feedbackWindow
        r.check("AX: Send turns on with a message", r.dry ? nil : w?.control("Send", roles: [kAXButtonRole])?.enabled, w?.control("Send", roles: [kAXButtonRole])?.summary ?? "no Send button")
        r.check("app log: nothing is sent before Send", r.dry ? nil : listener.requests.isEmpty && !r.events(since: m).contains { $0.event == "feedback_sent" }, "\(listener.requests.count) requests")
        let m2 = r.mark()
        try r.click(w?.control("Send", roles: [kAXButtonRole]), "Feedback's Send", in: w, on: .window)
        let failed = try r.next("feedback_sent", since: m2, timeout: 5)
        r.check("app log: feedback_sent failed after the listener's 500", failed.map { $0.reason == "failed" }, failed?.summary ?? "no feedback_sent within 5 s; \(saw(r, m2))")
        r.check("outside: the listener got one POST", r.dry ? nil : listener.requests.count == 1 && listener.requests.first?.line.hasPrefix("POST ") == true, listener.requests.map(\.line).joined(separator: " | "))
        try pause(0.3)
        w = r.dry ? nil : r.feedbackWindow
        r.check("AX: Couldn\u{2019}t send., the mail link and Try Again", r.dry ? nil : w.map { w in
            w.texts.contains { $0.contains("Couldn") && $0.contains("send.") } && w.texts.contains { $0.contains("hello@gethotbar.app") } && w.control("Try Again", roles: [kAXButtonRole]) != nil
        }, w.map { $0.texts.prefix(16).joined(separator: " | ") } ?? "no Feedback window")
        r.observe("send failed")
        try pause(1.5)
        r.check("outside: nothing retries by itself", r.dry ? nil : listener.requests.count == 1, "\(listener.requests.count) requests 1.8 s after the failure")
        let m3 = r.mark()
        try r.click(w?.control("Try Again", roles: [kAXButtonRole]), "Feedback's Try Again", in: w, on: .window)
        let sent = try r.next("feedback_sent", since: m3, timeout: 5)
        r.check("app log: feedback_sent sent after the listener's 200", sent.map { $0.reason == "sent" }, sent?.summary ?? "no feedback_sent within 5 s; \(saw(r, m3))")
        r.check("outside: Try Again sent exactly one more POST", r.dry ? nil : listener.requests.count == 2, "\(listener.requests.count) requests")
        let body = listener.requests.last.flatMap { try? JSONSerialization.jsonObject(with: $0.body) } as? [String: Any]
        let version = body?["version"] as? [String: Any]
        r.check("outside: the body is the form's JSON: idea, the message, the version, no email", r.dry ? nil : body.map { b in
            b["kind"] as? String == "idea" && b["message"] as? String == feedbackMessage && b["email"] == nil && ["app", "macos", "model"].allSatisfy { version?[$0] is String }
                && Set(b.keys) == ["kind", "message", "version"]
        }, listener.requests.last.map { String(decoding: $0.body, as: UTF8.self) } ?? "no request")
        try pause(0.3)
        w = r.dry ? nil : r.feedbackWindow
        r.check("AX: Thanks. Sent. with Done", r.dry ? nil : w.map { $0.has("Thanks. Sent.") && $0.control("Done", roles: [kAXButtonRole]) != nil }, w.map { $0.texts.prefix(12).joined(separator: " | ") } ?? "no Feedback window")
        r.observe("sent")
        let m4 = r.mark()
        try r.click(w?.control("Done", roles: [kAXButtonRole]), "Feedback's Done", in: w, on: .window)
        let closed = try r.next("feedback_closed", since: m4)
        r.check("app log: feedback_closed", closed != nil, closed?.summary ?? "no feedback_closed within 1.5 s; \(saw(r, m4))")
        try r.expectWindowGone("Feedback", w) { r.feedbackWindow }
        try closeSettings(r, r.dry ? nil : r.settingsWindow ?? settings)
    }
}

// MARK: Closes on

private let floatingLevel = Int(CGWindowLevelForKey(.floatingWindow))

/// The shelf's on-screen window and its layer, for the floating check.
private func expectFloating(_ r: Run, _ e: StateEvent?, _ what: String) {
    let w = r.dry ? nil : r.shelfWindow(e)
    r.check("outside: \(what): the shelf floats (window layer \(floatingLevel))", r.dry ? nil : w.map { $0.layer == floatingLevel }, w.map { "window \($0.id) layer \($0.layer) at \(rect($0.bounds))" } ?? "no shelf window at the logged frame; target windows \(World.windows(pid: r.targetPID).map(\.json))")
}

/// Picks a Closes on segment in General: setting_changed stay_open=<raw>, and the file holds stayOpen and the pinned
/// that older builds read.
private func pickClosesOn(_ r: Run, _ w: HotbarWindow?, _ label: String, raw: String, pinned: Bool) throws {
    r.check("AX: General has Closes on: Click away, Pointer leaves, Click Hotbar", r.dry ? nil : segmented(w, closesOn) != nil && w?.has("Pin open") == false,
            segmentedSummary(w))
    let before = librarySettings(r)["stayOpen"] as? String
    r.check("outside: the fixture's library holds no Closes on, so Click away", r.dry ? nil : before == nil || before == "standard", "settings \(librarySettings(r))")
    let m = r.mark()
    guard try r.click(w?.control(label, roles: segmentRoles), "Closes on \u{203A} \(label)", in: w, on: .window) else { return }
    let changed = try r.next("setting_changed", since: m) { $0.reason?.hasPrefix("stay_open=") == true }
    r.check("app log: setting_changed stay_open=\(raw)", changed.map { $0.reason == "stay_open=\(raw)" }, changed?.summary ?? "no setting_changed stay_open within 1.5 s; \(saw(r, m))")
    _ = try r.next("saved", since: m)
    let saved = librarySettings(r)
    r.check("outside: the library file has stayOpen \(raw) and pinned \(pinned)", r.dry ? nil : saved["stayOpen"] as? String == raw && saved["pinned"] as? Bool == pinned,
            "settings \(saved)")
    r.observe("closes on \(label)")
}

private let pinOpen = Case("N1", "closes-on", "Closes on Click Hotbar keeps the shelf floating through an outside click and a launch; Esc while it has focus and the shortcut close it", blocked: standInOrNoCalculatorHere) { r in
    let icon = r.calculatorIndex ?? 0
    try r.restoringFixture {
        try r.relaunch("N1") { try Fixture.write(to: $0) }
        let e0 = try openShelf(r)
        let w = try openSettingsFromGear(r, e0)
        try pickClosesOn(r, w, "Click Hotbar", raw: "untilClicked", pinned: true)
        try closeSettings(r, r.dry ? nil : r.settingsWindow ?? w)
        try r.clickTextEdit(avoiding: nil)
        try r.expectFront(textEditID, "TextEdit in front again")

        let e1 = try openShelf(r)
        expectFloating(r, e1, "opened with the shortcut")
        let m1 = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m1)

        let e = try openShelf(r)
        let m2 = r.mark()
        try r.clickTextEdit(avoiding: e?.cg)
        r.check("app log: an outside click leaves the Click Hotbar shelf open", try r.none("hide", since: m2, for: 0.6), saw(r, m2))
        r.check("outside: the shelf is still on screen at its frame", r.dry ? nil : r.shelfWindow(e) != nil, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
        try r.expectFront(textEditID, "the click gives TextEdit the menu bar")
        r.observe("pinned, clicked outside")

        try r.launching([calculatorID]) {
            let m3 = r.mark()
            try r.clickShelfIcon(icon, e)
            let launch = try r.next("launch", since: m3)
            r.check("app log: launch Calculator from the Click Hotbar shelf", r.dry ? nil : launch?.app == calculatorID, launch?.summary ?? "no launch within 1.5 s; \(saw(r, m3))")
            try r.expectFront(calculatorID, "Calculator comes to the front", timeout: 5)
            r.check("app log: the launch leaves the Click Hotbar shelf open", try r.none("hide", since: m3, for: 0.3), saw(r, m3))
            expectFloating(r, e, "after the launch")
            let calc = World.windows().filter { w in NSRunningApplication.runningApplications(withBundleIdentifier: calculatorID).contains { $0.processIdentifier == w.pid } }
            r.check("outside: the shelf sits above Calculator's windows", r.dry ? nil : r.shelfWindow(e).map { s in calc.allSatisfy { $0.layer < s.layer } },
                    "Calculator windows \(calc.map(\.json))")
            r.observe("pinned, launched")
            let m4 = r.mark()
            try r.shortcut()
            try r.expectHide("same_trigger", since: m4)
        }
    }
}

private func standInOrNoCalculatorHere(_ r: Run) -> String? {
    standIn(r) ?? (r.calculatorIndex == nil ? "Calculator is not on this run's page" : nil)
}

private let feedbackEmail = Case("M5", "feedback", "With Bug picked, a malformed email shows Check the email. with Send off until it's fixed; Cancel sends nothing", blocked: standIn) { r in
    let listener = try FeedbackListener(statuses: [500])
    defer { listener.stop() }
    guard let url = listener.url() else { throw DriveError.setup("the loopback listener got no port") }
    r.record("listener", ["url": url])
    try r.restoringFixture {
        try r.relaunch("M5", env: ["HOTBAR_FEEDBACK_URL": url]) { try Fixture.write(to: $0) }
        let e = try openShelf(r)
        let settings = try openSettingsFromGear(r, e)
        let m = r.mark()
        guard try r.click(settings?.control("Send feedback", roles: [kAXButtonRole]), "Settings › Feedback › Send\u{2026}", in: settings, on: .window) else { return }
        var w = try expectFeedbackOpened(r, "settings", since: m)
        try r.click(w?.control("Bug", roles: [kAXRadioButtonRole, kAXButtonRole, kAXCheckBoxRole]), "Bug", in: w, on: .window)
        try pause(0.3)
        w = r.dry ? nil : r.feedbackWindow
        let bug = w?.control("Bug", roles: [kAXRadioButtonRole, kAXButtonRole, kAXCheckBoxRole])
        r.check("AX: Bug is selected", r.dry ? nil : bug.map { $0.value == "1" }, bug?.summary ?? "no Bug control")
        r.note("The message's drawn prompt (What happened? for a bug) is hidden from AX and carried as the editor's AX help, which this case doesn't read; the capture shows it.")
        r.observe("bug")
        let editor = { (w: HotbarWindow?) in w?.control { $0.role == kAXTextAreaRole } }
        let email = { (w: HotbarWindow?) in w?.control("Email", roles: [kAXTextFieldRole]) }
        let send = { (w: HotbarWindow?) in w?.control("Send", roles: [kAXButtonRole]) }
        let warned = { (w: HotbarWindow?) in w?.texts.contains { $0.contains("Check the email.") } }
        try r.click(editor(w), "Feedback's message editor", in: w, on: .window)
        try pause(0.2)
        try r.type(feedbackMessage)
        try r.click(email(w), "Feedback's email field", in: w, on: .window)
        try pause(0.2)
        try r.type("someone@example")
        try r.click(editor(w), "the message editor, so the email field loses focus", in: w, on: .window, x: 0.9)
        try pause(0.4)
        w = r.dry ? nil : r.feedbackWindow
        r.check("AX: the email field holds someone@example", r.dry ? nil : email(w)?.value == "someone@example", email(w)?.summary ?? "no Email field")
        r.check("AX: Check the email. with Send turned off", r.dry ? nil : warned(w) == true && send(w)?.enabled == false, "\(send(w)?.summary ?? "no Send button"); \(w.map { $0.texts.prefix(16).joined(separator: " | ") } ?? "")")
        r.observe("email check")
        try r.click(email(w), "the email field, at its end", in: w, on: .window, x: 0.95)
        try pause(0.2)
        try r.type(".com")
        try r.click(editor(w), "the message editor again", in: w, on: .window, x: 0.9)
        try pause(0.4)
        w = r.dry ? nil : r.feedbackWindow
        r.check("AX: someone@example.com clears the line and turns Send on", r.dry ? nil : email(w)?.value == "someone@example.com" && warned(w) == false && send(w)?.enabled == true,
                "\(email(w)?.summary ?? "no Email field"); \(send(w)?.summary ?? "no Send button")")
        try cancelFeedback(r, w)
        r.check("outside: nothing reached the listener", r.dry ? nil : listener.requests.isEmpty, "\(listener.requests.count) requests")
        try closeSettings(r, r.dry ? nil : r.settingsWindow ?? settings)
    }
}

/// Below the menu bar near the left edge: off any shelf, which opens above the Dock or centred lower down.
private let awayPoint = CGPoint(x: 200, y: 60)

private let pointerLeaves = Case("N2", "closes-on", "Closes on Pointer leaves waits until the pointer has been on the shelf, stays through a launch, and closes as the real Dock starts to hide when the pointer leaves", env: Env(autohide: true), blocked: standInOrNoCalculatorHere) { r in
    let icon = r.calculatorIndex ?? 0
    try r.restoringFixture {
        try r.relaunch("N2") { try Fixture.write(to: $0) }
        let e0 = try openShelf(r)
        let w = try openSettingsFromGear(r, e0)
        try pickClosesOn(r, w, "Pointer leaves", raw: "whilePointerInside", pinned: false)
        try closeSettings(r, r.dry ? nil : r.settingsWindow ?? w)
        try r.clickTextEdit(avoiding: nil)
        try r.expectFront(textEditID, "TextEdit in front again")
        let dock = try r.measureDockHides("N2's Dock")
        let wait = dock?.axStart ?? 0.05
        r.check("outside: the auto-hiding Dock was timed on this runner", r.dry ? nil : dock?.axStart != nil, dock.map { "\($0.json)" } ?? "no measurement")

        try r.input.move(to: awayPoint)
        let e = try openShelf(r)
        let m1 = r.mark()
        r.check("app log: opened with the shortcut, the shelf stays while the pointer hasn't reached it", try r.none("hide", since: m1, for: wait + 0.8), saw(r, m1))
        _ = try r.hoverShelfIcon(icon, e)
        try pause(0.3)
        r.observe("pointer on the shelf")
        try r.launching([calculatorID]) {
            let m2 = r.mark()
            try r.clickShelfIcon(icon, e)
            let launch = try r.next("launch", since: m2)
            r.check("app log: launch Calculator from the shelf", r.dry ? nil : launch?.app == calculatorID, launch?.summary ?? "no launch within 1.5 s; \(saw(r, m2))")
            try r.expectFront(calculatorID, "Calculator comes to the front", timeout: 5)
            r.check("app log: the launch leaves the shelf open while the pointer is on it", try r.none("hide", since: m2, for: 0.5), saw(r, m2))
            r.check("outside: the shelf is still on screen at its frame", r.dry ? nil : r.shelfWindow(e) != nil, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
            r.observe("pointer mode, launched")
            let m3 = r.mark()
            if let e {
                try r.input.move(to: CGPoint(x: e.cg.midX, y: e.cg.minY + 8), duration: 0.1)
                try pause(0.2)
            }
            let left = nowNs()
            if let e { try r.input.move(to: CGPoint(x: e.cg.midX, y: e.cg.minY - 8), duration: 0) }
            try r.input.move(to: awayPoint, duration: 0.1)
            let hide = try r.next("hide", since: m3, timeout: 1.5)
            r.check("app log: hide, reason pointer_left", hide.map { $0.reason == "pointer_left" }, hide?.summary ?? "no hide within 1.5 s; \(saw(r, m3))")
            let after = hide.map { (Double($0.tNs) - Double(left)) / 1e9 }
            r.check("app log: it closes within 0.1 s of when the Dock starts to hide (\(String(format: "%.3f", wait)) s after the pointer leaves it)",
                    r.dry ? nil : after.map { abs($0 - wait) <= 0.1 },
                    "shelf closed \(after.map { String(format: "%.3f s", $0) } ?? "never") after the pointer left it; the Dock starts to hide \(String(format: "%.3f", wait)) s after")
            try r.expectWindowGone("shelf", r.shelfAX(e)) { r.shelfAX(e) }
        }
    }
}

/// Right-clicks the shelf at p and reads the menu that opens: menu_opened with reason kind.
private func contextMenu(_ r: Run, at p: CGPoint, _ kind: String, _ what: String) throws -> [PageMenuItem] {
    let m = r.mark()
    try r.require(.shelf, at: p, "right-clicking \(what)")
    try r.input.otherClick(at: p, button: .right)
    let opened = try r.next("menu_opened", since: m) { $0.reason == kind }
    r.check("app log: menu_opened \(kind) for \(what)", opened != nil, opened?.summary ?? "no menu_opened \(kind) within 1.5 s; \(saw(r, m))")
    let items = r.dry ? [] : (try waitUntil(1.5) { !r.pageMenuItems().isEmpty } ? r.pageMenuItems() : [])
    return items.filter { !$0.title.isEmpty }
}

private func closeMenu(_ r: Run, _ kind: String) throws {
    let m = r.mark()
    try r.escMenu()
    let closed = try r.next("menu_closed", since: m) { $0.reason == kind }
    r.check("app log: Esc closes the \(kind) menu", closed != nil, closed?.summary ?? saw(r, m))
}

private func menuSummary(_ items: [PageMenuItem]) -> String {
    items.map { "\($0.title)\($0.enabled ? "" : " (off)")" }.joined(separator: " | ")
}

private let rightClick = Case("J8", "filling", "Right-click menus: empty space offers Add App\u{2026} (off on a full page), an app Open, Show in Finder and Remove, a missing app its popover's choices; Add App\u{2026} adds the chosen app at the end", blocked: { r in
    standIn(r) ?? (Fixture.app("/System/Applications/Chess.app") == nil ? "Chess is missing on this Mac" : nil)
}) { r in
    let chess = "/System/Applications/Chess.app"
    let present = Fixture.apps().filter { $0.path != chess }.prefix(3)
    let gone = Fixture.App(bundleID: "app.hotbar.fixture.gone", path: "/Applications/Gone.app")
    let page = Fixture.Page(id: "menus", title: "Menus", items: Array(present) + [gone])
    var pool: [Fixture.App] = []
    for app in Fixture.pages().flatMap(\.items) where app.path != chess && !pool.contains(app) { pool.append(app) }
    let full = Fixture.Page(id: "full", title: "Full", items: Array(pool.prefix(24)))
    try r.restoringFixture {
        try r.relaunch("J8") { try Fixture.write([page, full], to: $0) }
        try r.clickTextEdit(avoiding: nil)
        let e = try openShelf(r)
        guard let e else { return }
        let name = { (app: Fixture.App) in URL(fileURLWithPath: app.path).deletingPathExtension().lastPathComponent }

        var items = try contextMenu(r, at: r.shelfIconPoint(0, e), "app", name(page.items[0]))
        r.check("AX: the app menu is Open, Show in Finder, Remove from \u{201C}Menus\u{201D}", r.dry ? nil : items.map(\.title) == ["Open", "Show in Finder", "Remove from \u{201C}Menus\u{201D}"] && items.allSatisfy(\.enabled),
                menuSummary(items))
        r.observe("app menu")
        try closeMenu(r, "app")

        items = try contextMenu(r, at: r.shelfIconPoint(3, e), "missing", "Gone")
        r.check("AX: the missing-app menu is Gone is missing (off), Locate\u{2026}, Remove from \u{201C}Menus\u{201D}",
                r.dry ? nil : items.map(\.title) == ["Gone is missing", "Locate\u{2026}", "Remove from \u{201C}Menus\u{201D}"] && items.map(\.enabled) == [false, true, true], menuSummary(items))
        r.observe("missing-app menu")
        try closeMenu(r, "missing")

        items = try contextMenu(r, at: r.shelfIconPoint(8, e), "empty", "empty space")
        r.check("AX: empty space offers Add App\u{2026}, on", r.dry ? nil : items.map(\.title) == ["Add App\u{2026}"] && items.first?.enabled == true, menuSummary(items))
        r.observe("empty-space menu")
        let m = r.mark()
        guard let add = items.first?.frame ?? (r.dry ? .zero : nil) else { return r.check("AX: Add App\u{2026} has a frame", false, menuSummary(items)) }
        try r.click(CGPoint(x: add.midX, y: add.midY), on: .menu)
        let panel = r.dry ? nil : try waitUntil(3) { r.targetWindowTitles.contains("Add App") && World.frontmost()?.pid == r.targetPID }
        r.check("outside: Hotbar comes to the front with the open panel \"Add App\"", panel, "frontmost \(World.frontmost()?.bundle ?? "?"), Hotbar's windows \(r.targetWindowTitles)")
        r.check("app log: the shelf stays open while the panel is up", try r.none("hide", since: m, for: 0.4), saw(r, m))
        r.observe("add app panel")
        try r.panelKey("cmd+shift+g")
        try pause(0.8)
        try r.type(chess)
        try pause(0.5)
        try r.panelKey("return")
        try pause(1.0)
        try r.panelKey("return")
        let added = try r.next("add", since: m, timeout: 3)
        r.check("app log: add Chess to Menus", r.dry ? nil : added.map { $0.app == "com.apple.Chess" && $0.page == page.id }, added?.summary ?? "no add within 3 s; \(saw(r, m))")
        _ = try r.next("saved", since: m)
        let first = (libraryJSON(r)["pages"] as? [[String: Any]])?.first
        let saved = (first?["items"] as? [[String: Any]])?.compactMap { $0["path"] as? String }
        r.check("outside: Chess sits at the end of Menus", r.dry ? nil : saved?.last == chess && saved?.count == page.items.count + 1, "items \(saved ?? [])")
        r.observe("after Add App")

        let m2 = r.mark()
        try r.pageShortcut(2)
        let turned = try r.next("page", since: m2)
        r.check("app log: \u{2325}\u{2318}2 turns to Full", r.dry ? nil : turned?.page == full.id, turned?.summary ?? saw(r, m2))
        try pause(0.4)
        if full.items.count < 24 { r.note("This Mac has only \(full.items.count) fixture apps, so Full isn't full.") }
        let margin = CGPoint(x: e.cg.minX + 16, y: e.cg.maxY - 16)
        items = try contextMenu(r, at: margin, "empty", "the full page's margin")
        r.check("AX: on a full page Add App\u{2026} is off", r.dry ? nil : items.map(\.title) == ["Add App\u{2026}"] && items.first?.enabled == false, menuSummary(items))
        r.observe("full page menu")
        try closeMenu(r, "empty")
        try r.close()
    }
}

private func seconds(_ x: Double?) -> String { x.map { String(format: "%.3f", $0) } ?? "none" }

private let dockTiming = Case("N3", "closes-on", "Measures the real Dock's auto-hide after the pointer leaves it: when it starts to slide and when it's gone, at the default timing, a custom autohide-time-modifier and a custom autohide-delay", env: Env(autohide: true)) { r in
    let original = DockTiming.read()
    r.record("dock-timing-original", ["timing": original.label])
    defer { try? r.setDockTiming(original) }
    for t in [DockTiming.unset, DockTiming(delay: nil, modifier: 2.0), DockTiming(delay: nil, modifier: 0.25), DockTiming(delay: 1.0, modifier: nil)] {
        try r.setDockTiming(t)
        let h = try r.measureDockHides(t.label)
        r.check("outside: the Dock slid away with \(t.label)", r.dry ? nil : h?.start != nil, h.map { "\($0.json)" } ?? "no measurement")
        if let h {
            r.note("Dock with \(t.label): starts to hide \(seconds(h.axStart)) s (AX) / \(seconds(h.cgStart)) s (CGWindowList) after the pointer left; gone at \(seconds(h.axEnd)) / \(seconds(h.cgEnd)) s; one sample every \(String(format: "%.1f", h.period * 1000)) ms")
        }
    }
}

/// The CGWindowList window of Hotbar with id, on the current Space (onScreenOnly lists only this Space's windows and
/// the all-Spaces ones).
private func onThisSpace(_ r: Run, _ id: Int?) -> Bool? {
    guard !r.dry, let id else { return nil }
    return World.windows(pid: r.targetPID).contains { $0.id == id }
}

private let spaceNeutral = Case("E3", "spaces", "Nothing in Hotbar switches Spaces: with Settings left open on one desktop, a Dock click and the gear on another stay put, and Settings comes over", blocked: standIn) { r in
    let e0 = try openShelf(r)
    let w = try openSettingsFromGear(r, e0)
    let settings = r.dry ? nil : r.cgWindow(w)?.id
    r.check("outside: Settings is on screen on the first desktop", onThisSpace(r, settings), "Settings window \(settings.map(String.init) ?? "none")")
    try r.clickTextEdit(avoiding: w?.frame)
    try r.expectFront("com.apple.TextEdit", "TextEdit in front, Settings left open behind it")
    let sw = try r.switchDesktop()
    do {
        try r.click(try r.freeDesktopPoint(), on: .desktop)
        try pause(0.8)
        r.check("outside: the switch to the other desktop holds with Settings open on the first", r.dry ? nil : Spaces.current()[sw.uuid] == sw.to,
                "current \(Spaces.current()), switched from \(sw.from) to \(sw.to)")
        var spaces = Spaces.current()
        let m = r.mark()
        _ = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        try noSpaceSwitch(r, since: m, spaces: spaces, wait: 1.0)
        r.check("outside: after the Dock click Settings is on this desktop", onThisSpace(r, settings), "target windows \(World.windows(pid: r.targetPID).map(\.json))")
        r.observe("dock click on the other desktop")
        try r.close()
        try pause(0.4)
        spaces = Spaces.current()
        let e2 = try openShelf(r)
        let m2 = r.mark()
        let shelf = r.dry ? nil : r.shelfAX(e2)
        guard try r.click(shelf?.control("Settings", roles: [kAXButtonRole]), "the shelf's Settings button", in: shelf, on: .shelf) else { return }
        _ = try r.next("settings_opened", since: m2)
        try noSpaceSwitch(r, since: m2, spaces: spaces, wait: 1.0)
        r.check("outside: the gear shows Settings on this desktop", onThisSpace(r, settings), "target windows \(World.windows(pid: r.targetPID).map(\.json))")
        r.observe("gear on the other desktop")
        _ = e
        try closeSettings(r, r.dry ? nil : r.settingsWindow)
    } catch {
        if let open = r.dry ? nil : r.settingsWindow { try? r.closeWindow(open, "Settings") }
        if r.dry || Spaces.current()[sw.uuid] != sw.from { try? r.switchBack(sw) }
        throw error
    }
    if r.dry || Spaces.current()[sw.uuid] != sw.from { try r.switchBack(sw) }
}

let m5Cases: [Case] = [settingsFromGear, settingsFromMenu, shortcutRecorder, recorderClear, recorderReplace, pageDelete, companionPage, dockIconSettings, search, numberKeys, filter, emptySearch, askCardCase, feedbackFromCard, feedbackFromHelp, feedbackSend, feedbackEmail, pinOpen, pointerLeaves, rightClick, dockTiming, spaceNeutral]
