import AppKit

// MARK: Copy Picture, in the title's menu

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

func copyPictureTitle(_ page: Fixture.Page) -> String { "Copy Picture of \u{201C}\(page.title)\u{201D}" }

/// Opens the title's menu, picks Copy Picture and waits for the strip. Returns the strip's log line, whose frame is the
/// taller shelf's.
private func copyPicture(_ r: Run, _ pages: [Fixture.Page], _ e: StateEvent) throws -> StateEvent {
    try openPageMenu(r, e)
    _ = checkPageMenu(r, pages, current: 0)
    guard let item = r.pageMenuItems().first(where: { $0.title == copyPictureTitle(pages[0]) }), item.enabled, let frame = item.frame else {
        throw Stopped(description: "no Copy Picture to click; \(r.pageMenuItems().map(\.title))")
    }
    let m = r.mark(), clipboard = NSPasteboard.general.changeCount
    try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .pageMenu)
    try expectMenuClosed(r, since: m)
    guard let notice = try r.next("notice", since: m, timeout: 5, { $0.reason == "picture_copied" }) else {
        throw Stopped(description: "no picture_copied strip within 5 s; \(saw(r, m))")
    }
    if let closed = r.events(since: m).first(where: { $0.event == "menu_closed" }) {
        r.note(String(format: "the strip showed %.0f ms after the menu closed", Double(notice.tNs - closed.tNs) / 1e6))
    }
    r.check("outside: the clipboard holds a PNG", NSPasteboard.general.changeCount > clipboard && NSPasteboard.general.types?.contains(.png) == true, "\(NSPasteboard.general.types ?? [])")
    r.check("app log: the strip makes the shelf 56 pt taller and leaves its header in place",
            notice.frame[3] == e.frame[3] + Shelf.strip && notice.frame[1] == e.frame[1], "\(e.frame) to \(notice.frame)")
    r.check("outside: the taller shelf is on screen", try waitUntil(1) { r.shelfWindow(notice) != nil }, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
    return notice
}

/// Save… from the strip, into Downloads or a folder typed with ⌘⇧G. The strip goes once the file is written.
private func savePicture(_ r: Run, _ notice: StateEvent, _ e: StateEvent, into folder: URL? = nil) throws -> URL {
    guard let save = r.targetButton("Save\u{2026}", inside: notice.cg) else { throw Stopped(description: "no Save\u{2026} in the strip") }
    let m = r.mark()
    try r.click(CGPoint(x: save.midX, y: save.midY), on: .shelf)
    let up = try waitUntil(5) { r.targetWindowTitles.contains { !$0.isEmpty } && World.frontmost()?.pid == r.targetPID }
    r.check("outside: Hotbar comes to the front with the Mac's save window", up, "frontmost \(World.frontmost()?.bundle ?? "?"), Hotbar's windows \(r.targetWindowTitles)")
    try pause(0.8)
    r.observe("save window")
    if let folder {
        try r.panelKey("cmd+shift+g")
        try pause(0.8)
        try r.type(folder.path)
        try pause(0.5)
        try r.panelKey("return")
        try pause(1)
    }
    r.check("app log: the shelf stays open behind it", !r.events(since: m).contains { $0.event == "hide" }, saw(r, m))
    try r.panelKey("return")
    guard let saved = try r.next("picture_saved", since: m, timeout: 5), let path = saved.path else {
        r.observe("not saved")
        throw Stopped(description: "no picture_saved within 5 s; \(saw(r, m)); questions \(questions().map(\.json))")
    }
    r.check("outside: the file is there", FileManager.default.fileExists(atPath: path), path)
    r.check("app log: the strip goes once it's saved", try r.next("notice_closed", since: m) != nil, saw(r, m))
    r.check("outside: the shelf is its old height again", try waitUntil(1) { r.shelfWindow(e) != nil }, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
    return URL(fileURLWithPath: path)
}

private let picture = Case("H9", "pages", "The title's menu copies a picture of the page, which pastes into TextEdit; the strip that says so saves it to Downloads and elsewhere with no question from macOS; the item is off on a page with no app to show; a strip about the library comes back after the picture's", blocked: { r in
    r.isStandIn ? "the stand-in has no page menu" : hostedCI ? nil : "replaces the clipboard and saves into Downloads, so only on the hosted Mac"
}) { r in
    guard !r.dry else { return }
    let gone = Fixture.App(bundleID: "app.hotbar.fixture.gone", path: "/Applications/Gone.app")
    let pages = [
        Fixture.Page(id: "picture", title: "Drive/Picture", items: Array(Fixture.apps().prefix(7)) + [gone], colorway: "tide"),
        Fixture.Page(id: "empty", title: "Empty", items: []),
        Fixture.Page(id: "gone", title: "Gone", items: [gone]),
    ]
    let start = Date()
    try r.restoringFixture {
        try r.relaunch("H9") { try Fixture.write(pages, to: $0, settings: [:]) }
        var m = r.mark()
        try r.shortcut()
        guard let e = try r.expectShow("hotkey", since: m) else { throw Stopped(description: "the shelf didn't open") }
        try pause(0.5)

        var notice = try copyPicture(r, pages, e)
        r.observe("picture copied")
        let downloaded = try savePicture(r, notice, e)
        r.check("outside: it's named for the page, in Downloads", downloaded.path == NSHomeDirectory() + "/Downloads/Drive-Picture.png", downloaded.path)
        r.note("after saving, the shelf \(r.last?.panelKey == true ? "has" : "doesn't have") the keys")

        notice = try copyPicture(r, pages, e)
        let file = try savePicture(r, notice, e, into: URL(fileURLWithPath: r.s.out))
        let data = FileManager.default.contents(atPath: file.path) ?? Data(), image = NSBitmapImageRep(data: data)
        let wide = image?.pixelsWide ?? 0, high = image?.pixelsHigh ?? 0
        r.check("outside: the saved PNG is 2064 px wide, no wider than 2:1 or taller than 3:4, and under X's 5 MB",
                wide == 2064 && wide <= 2 * high && 4 * wide >= 3 * high && data.count < 5_000_000, "\(wide) × \(high), \(data.count) bytes")

        notice = try copyPicture(r, pages, e)
        m = r.mark()
        try r.clickTextEdit(avoiding: notice.cg)
        r.check("app log: the strip goes when the shelf closes", try r.next("notice_closed", since: m) != nil && r.events(since: m).contains { $0.event == "hide" }, saw(r, m))
        try r.expectFront("com.apple.TextEdit", "TextEdit in front")
        let typed = r.text()
        guard World.focusedPID() == r.textPID else { throw Stopped(description: "TextEdit doesn't have the keys: \(World.focused())") }
        try r.input.press("cmd+v")
        r.check("outside: \u{2318}V puts the picture in TextEdit's document", try waitUntil(4) { r.text().contains("\u{FFFC}") } && !typed.contains("\u{FFFC}"), "\(r.text().debugDescription.prefix(120))")
        try pause(0.5)
        r.observe("pasted into TextEdit")
        if let area = World.textArea(pid: r.textPID) { AX.set(area, kAXValueAttribute, typed as CFString) }

        for (n, page) in pages.enumerated().dropFirst() {
            m = r.mark()
            try r.pageShortcut(n + 1)
            if n == 1 {
                let again = try r.expectShow("page_shortcut", since: m)
                r.check("app log: no strip when the shelf opens again", again?.frame[3] == e.frame[3] && r.noticeStrip == 0, again?.summary ?? "no show")
            } else {
                _ = try r.next("page", since: m)
            }
            try pause(0.4)
            try openPageMenu(r, e)
            _ = checkPageMenu(r, pages, current: n)
            let item = r.pageMenuItems().first { $0.title == copyPictureTitle(page) }
            r.check("AX: Copy Picture is off on \(page.title)", item?.enabled == false, "\(item.map { "\($0.title), enabled \($0.enabled)" } ?? "no item")")
            r.observe("menu on \(page.title)")
            m = r.mark()
            try r.escMenu()
            try expectMenuClosed(r, since: m)
        }
        try r.close()

        try r.relaunch("H9-newer") { try Fixture.write([pages[0]], to: $0, schema: 99) }
        m = r.mark()
        try r.shortcut()
        guard let taller = try r.expectShow("hotkey", since: m) else { throw Stopped(description: "the shelf didn't open") }
        r.check("app log: the strip about the library shows first", r.noticeStrip == Shelf.strip, saw(r, r.launchMark))
        try pause(0.5)
        try r.click(r.shelfPoint(taller, x: 60, down: Shelf.strip + 28), on: .shelf)
        _ = try waitUntil(1.5) { !r.pageMenuItems().isEmpty }
        guard let frame = r.pageMenuItems().first(where: { $0.title == copyPictureTitle(pages[0]) })?.frame else { throw Stopped(description: "no Copy Picture on a newer library") }
        m = r.mark()
        try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .pageMenu)
        let copied = try r.next("notice", since: m, timeout: 5) { $0.reason == "picture_copied" }
        r.check("app log: the picture's strip takes its place, the shelf the same height", copied?.frame == taller.frame, copied?.summary ?? saw(r, m))
        guard let close = r.targetButton("Close", inside: taller.cg) else { throw Stopped(description: "no \u{00D7} in the strip") }
        m = r.mark()
        try r.click(CGPoint(x: close.midX, y: close.midY), on: .shelf)
        let back = try r.next("notice", since: m)
        r.check("app log: its \u{00D7} brings the library's back", back?.reason == "read_only" && back?.frame == taller.frame, back?.summary ?? saw(r, m))
        r.observe("library strip back")
        try r.close()
    }
    r.check("outside: no question from macOS is on screen", questions().isEmpty, "\(questions().map(\.json))")
    let log = privacyLog(r.s.bundleID, r.targetPID, since: start)
    r.check("outside: the privacy log shows no question for Hotbar", log.all > 0 && !log.lines.contains(where: asks), "\(log.lines.filter(asks).prefix(4))")
    r.note("privacy log: \(log.lines.count) of \(log.all) lines name Hotbar, services \(Set(log.lines.flatMap { $0.matches(of: /kTCCService\w+/).map { String($0.0) } }).sorted())")
}

let pictureCases: [Case] = [picture]
