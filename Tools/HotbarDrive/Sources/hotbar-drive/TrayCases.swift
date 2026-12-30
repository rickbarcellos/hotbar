import AppKit

// MARK: File Tray

private let textEditID = "com.apple.TextEdit"
private let sampleName = "Tray sample.txt"
private let secondName = "Second sample.txt"
private let sampleText = Data("A synthetic file for hotbar-drive.\n".utf8)
let rowSize = CGSize(width: 544, height: 52)
let cardSize = CGSize(width: 240, height: 52)
/// What a used file carries: a name macOS keeps to itself, and three a copy keeps.
private let keptAttributes = ["com.apple.quarantine": Data("0081;00000000;hotbar-drive;".utf8), "com.apple.metadata:kMDItemWhereFroms": Data([1, 2, 3]), "org.example.unknown": Data(repeating: 7, count: 72)]
private let usedAttributes = keptAttributes.merging(["com.apple.macl": Data(repeating: 7, count: 72)]) { a, _ in a }

private enum Opening: String, CaseIterable {
    case first = "with the shelf already open", midDrag = "with the shelf opened mid-drag", adding = "after +"
}

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

func needsHotbar(_ r: Run) -> String? { r.isStandIn ? "the stand-in has no File Tray" : nil }

private func attribute(_ name: String, of file: URL) -> Data? {
    let size = getxattr(file.path, name, nil, 0, 0, 0)
    guard size >= 0 else { return nil }
    var value = Data(count: size)
    let count = value.withUnsafeMutableBytes { getxattr(file.path, name, $0.baseAddress, $0.count, 0, 0) }
    return count == size ? value : nil
}

/// One small text file with the attributes of a used one, beside an empty folder, in a Finder window of their own.
private func withSample(_ r: Run, in parent: URL = Store.dir.appending(path: "finder"), _ body: (_ file: FinderCopy, _ folder: FinderCopy) throws -> Void) throws {
    let dir = parent.appending(path: "\(r.caseID)-\(Int(Date().timeIntervalSince1970))")
    var file = FinderCopy(dir: dir, app: dir.appending(path: sampleName))
    let out = dir.appending(path: "Out")
    defer { r.removeCopy(file) }
    if !r.dry {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try sampleText.write(to: file.app)
        for (name, value) in usedAttributes {
            guard value.withUnsafeBytes({ setxattr(file.app.path, name, $0.baseAddress, $0.count, 0, 0) }) == 0 else {
                throw DriveError.setup("could not set \(name) on the sample: \(String(cString: strerror(errno)))")
            }
        }
    }
    try r.showInFinder(&file)
    try body(file, FinderCopy(dir: dir, app: out, window: file.window))
}

func onSmallShelf(_ r: Run, stayOpen: String, _ body: () throws -> Void) throws {
    guard let calculator = Fixture.app(Fixture.calculator) else { throw DriveError.setup("no Calculator on this Mac") }
    let pages = [Fixture.Page(id: "tray", title: "Tray", items: [calculator])]
    try r.restoringFixture {
        try r.relaunch(r.caseID) { try Fixture.write(pages, to: $0, settings: ["stayOpen": stayOpen, "pinned": false]) }
        try body()
    }
}

func show(_ r: Run) throws -> StateEvent? {
    let m = r.mark()
    try r.shortcut()
    let e = try r.expectShow("hotkey", since: m)
    try pause(0.3)
    return e
}

func hideWithShortcut(_ r: Run) throws {
    guard r.dry || r.last?.panelVisible == true else { return }
    let m = r.mark()
    try r.shortcut()
    try r.expectHide("same_trigger", since: m)
    try pause(0.3)
}

func tray(_ r: Run, _ size: CGSize) -> Win? {
    World.windows(pid: r.targetPID).first { abs($0.bounds.width - size.width) <= 1 && abs($0.bounds.height - size.height) <= 1 }
}

func trayTexts(_ r: Run, _ size: CGSize) -> [String] {
    guard let bounds = tray(r, size)?.bounds else { return [] }
    return r.hotbarWindows.first { abs($0.frame.minX - bounds.minX) <= 2 && abs($0.frame.minY - bounds.minY) <= 2 && abs($0.frame.width - bounds.width) <= 2 }?.texts ?? []
}

func expectHeld(_ r: Run, _ size: CGSize, _ what: String, name: String = sampleName) throws {
    var texts: [String] = []
    let held = r.dry ? nil : try waitUntil(3) {
        texts = trayTexts(r, size)
        return texts.contains(name)
    }
    r.check("outside: \(what) the tray is on screen and names the file", held,
            "AX \(texts), target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
}

private func expectOpen(_ r: Run, _ e: StateEvent?, _ what: String, since m: Int, for seconds: Double = 0.6) throws {
    r.check("app log: \(what) leaves the shelf open", try r.none("hide", since: m, for: seconds), saw(r, m))
    r.check("outside: after \(what) the shelf is on screen at its frame", r.dry ? nil : r.shelfWindow(e) != nil,
            "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
}

/// Drags the sample from Finder over the shelf and lets go in the tray. The drag goes back off the shelf once on the way.
private func dropIn(_ r: Run, _ file: FinderCopy, _ opening: Opening) throws -> StateEvent? {
    var e: StateEvent?
    if opening != .midDrag { e = try show(r) }
    if opening == .adding {
        let m = r.mark()
        let shelf = r.dry ? nil : r.shelfAX(e)
        try r.click(shelf?.control("Add apps", roles: [kAXButtonRole]), "the shelf's Add apps button", in: shelf, on: .shelf)
        let started = try r.next("adding_started", since: m)
        r.check("app log: adding_started, reason plus", r.dry ? nil : started?.reason == "plus", started?.summary ?? saw(r, m))
    }
    let m = r.mark()
    try r.startFinderDrag(file)
    if opening == .midDrag { e = try show(r) }
    guard let e else { return nil }
    let start = r.mark()
    let from = Input.pointer(), over = r.shelfIconPoint(3, e)
    try r.input.drag(to: over, duration: 0.2)
    let row = try waitUntil(1.5) { tray(r, rowSize) != nil } ? tray(r, rowSize) : nil
    r.check("outside: \(opening.rawValue), the tray opens for the drag", row != nil, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
    guard let row else {
        try r.input.drag(to: from, duration: 0.2)
        try r.input.mouseUp()
        return e
    }
    try r.input.drag(to: from, duration: 0.2)
    try r.input.hold(0.4)
    try expectOpen(r, e, "a file drag back off the shelf, \(opening.rawValue),", since: opening == .midDrag ? start : m, for: 0)
    try r.input.drag(to: over, duration: 0.2)
    let slot = CGPoint(x: row.bounds.midX, y: row.bounds.midY)
    try r.require(.shelf, at: slot, "letting go")
    try r.input.drag(to: slot, duration: 0.2)
    try r.input.hold(0.4)
    try r.input.mouseUp()
    try expectOpen(r, e, "a file dropped in the tray, \(opening.rawValue),", since: opening == .midDrag ? start : m)
    try expectHeld(r, rowSize, "\(opening.rawValue),")
    r.observe("held \(opening)")
    return e
}

/// Clear in the row, on an open shelf. With Pointer leaves the shelf may close as the row goes.
func clearTray(_ r: Run) throws {
    if !r.dry, r.last?.panelVisible != true { _ = try show(r) }
    let bounds = tray(r, rowSize)?.bounds
    let window = r.dry ? nil : r.hotbarWindows.first { w in bounds.map { abs(w.frame.minX - $0.minX) <= 2 && abs(w.frame.minY - $0.minY) <= 2 && abs(w.frame.width - $0.width) <= 2 } ?? false }
    try r.click(window?.control("Clear", roles: [kAXButtonRole]), "the tray's Clear button", in: window, on: .shelf)
    r.check("outside: Clear closes the tray", r.dry ? nil : try waitUntil(1) { tray(r, rowSize) == nil })
    try pause(0.4)
    try hideWithShortcut(r)
}

private func away(_ r: Run) throws { try r.input.move(to: CGPoint(x: CGDisplayBounds(CGMainDisplayID()).minX + 200, y: CGDisplayBounds(CGMainDisplayID()).minY + 340)) }

private let clickAway = Case("T1", "file-tray", "Click away: a used file drops in the tray before, during and after opening, the shelf stays, a click leaves the card, and the card gives an exact copy", blocked: needsHotbar) { r in
    try onSmallShelf(r, stayOpen: "standard") {
        try withSample(r) { file, folder in
            for opening in Opening.allCases {
                _ = try dropIn(r, file, opening)
                if opening != .adding { try clearTray(r) }
            }
            try hideWithShortcut(r)
            guard try show(r) != nil else { return }
            try expectHeld(r, rowSize, "after reopening the shelf")
            let m = r.mark()
            let space = CGPoint(x: CGDisplayBounds(CGMainDisplayID()).minX + 380, y: CGDisplayBounds(CGMainDisplayID()).minY + 250)
            try r.click(space, on: .finder)
            try r.expectHide("outside_click", since: m)
            try expectHeld(r, cardSize, "after the click")
            r.observe("card")

            guard let card = tray(r, cardSize)?.bounds else { throw DriveError.setup("no card to drag from") }
            let grab = CGPoint(x: card.minX + 53, y: card.midY), target = try r.finderItem(folder)
            try r.require(.shelf, at: grab, "a press on the card")
            try r.input.move(to: grab)
            try r.input.mouseDown(at: grab)
            try pause(0.2)
            try r.input.drag(to: CGPoint(x: grab.x, y: grab.y - 20), duration: 0.1)
            try r.input.drag(to: target, duration: 0.3)
            try r.input.hold(0.5)
            try r.require(.finder, at: target, "letting go")
            try r.input.mouseUp()
            let copy = folder.app.appending(path: sampleName)
            _ = try waitUntil(5) { tray(r, cardSize) == nil }
            r.check("outside: the copy has the same contents", try waitUntil(5) { (try? Data(contentsOf: copy)) == sampleText }, "\(copy.path)")
            _ = try waitUntil(5) { keptAttributes.allSatisfy { attribute($0.0, of: copy) != nil } }
            r.check("outside: the original is unchanged", (try? Data(contentsOf: file.app)) == sampleText)
            for (name, value) in keptAttributes {
                r.check("outside: the copy keeps \(name)", name == "com.apple.quarantine" ? attribute(name, of: copy) != nil : attribute(name, of: copy) == value,
                        attribute(name, of: copy).map { String(decoding: $0, as: UTF8.self) } ?? "none")
            }
            r.check("outside: the card goes once Finder takes the file", tray(r, cardSize) == nil, "AX \(trayTexts(r, cardSize))")
        }
    }
}

private let pointerLeaves = Case("T2", "file-tray", "Pointer leaves: a used file drops in the tray before, during and after opening, the shelf stays until the pointer goes, and the card stays", blocked: needsHotbar) { r in
    try onSmallShelf(r, stayOpen: "whilePointerInside") {
        try withSample(r) { file, _ in
            for opening in Opening.allCases {
                _ = try dropIn(r, file, opening)
                let m = r.mark()
                try away(r)
                if opening == .adding {
                    r.check("app log: while adding, the pointer leaving the tray closes nothing", try r.none("hide", since: m, for: 0.6), saw(r, m))
                    try hideWithShortcut(r)
                } else {
                    try r.expectHide("pointer_left", since: m)
                    try expectHeld(r, cardSize, "after the pointer left,")
                }
                try clearTray(r)
            }
        }
    }
}

private let everyDesktop = Case("T3", "file-tray", "A held file's tray and card follow to another desktop and over a full-screen app", env: Env(clickRevealsDesktop: false), blocked: needsHotbar) { r in
    try onSmallShelf(r, stayOpen: "standard") {
        try withSample(r) { file, _ in
            _ = try dropIn(r, file, .first)
            if !r.dry, let w = file.window, let close: AXUIElement = AX.get(w, kAXCloseButtonAttribute) { AX.press(close) }
            try hideWithShortcut(r)

            @MainActor func rowThenCard(_ place: String, click: () throws -> Void) throws {
                let spaces = Spaces.current(), m = r.mark()
                _ = try show(r)
                try expectHeld(r, rowSize, "\(place),")
                r.observe("row \(place)")
                try click()
                try r.expectHide("outside_click", since: m)
                try expectHeld(r, cardSize, "\(place), after a click,")
                r.check("outside: no Space switch \(place)", r.dry ? nil : Spaces.current() == spaces, "before \(spaces) after \(Spaces.current())")
            }

            let sw = try r.switchDesktop()
            do {
                try rowThenCard("on another desktop") { try r.click(try r.freeDesktopPoint(), on: .desktop) }
            } catch {
                try? r.switchBack(sw)
                throw error
            }
            try r.switchBack(sw)
            try expectHeld(r, cardSize, "back on the first desktop,")

            guard !r.dry, let w = World.mainWindow(pid: r.textPID) else { return }
            @MainActor func fullScreen(_ on: Bool) throws {
                AX.set(w, "AXFullScreen", on ? kCFBooleanTrue : kCFBooleanFalse)
                guard try waitUntil(5, { ((AX.get(w, "AXFullScreen") as Bool?) ?? false) == on }) else { throw DriveError.setup("TextEdit's full screen did not turn \(on ? "on" : "off")") }
                try pause(1.5)
            }
            try r.clickTextEdit(avoiding: nil)
            try fullScreen(true)
            defer { try? fullScreen(false) }
            try expectHeld(r, cardSize, "over a full-screen app,")
            try rowThenCard("over a full-screen app") { try r.clickTextEdit(avoiding: r.openState(since: r.launchMark)?.cg) }
            r.expectFrontNow(textEditID, "full-screen TextEdit keeps the menu bar")
        }
    }
}

/// Measures, and never fails for the answer: macOS decides whether a drop from Messages' own folder lets Hotbar read it.
private let messagesFolder = Case("T4", "file-tray", "Measures whether a file dragged from ~/Library/Messages can be held (hosted Mac only)", blocked: { r in
    ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" ? needsHotbar(r) : "writes to ~/Library/Messages, so only on the hosted Mac"
}) { r in
    let folder = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Messages/hotbar-drive")
    try onSmallShelf(r, stayOpen: "standard") {
        do {
            try withSample(r, in: folder) { file, _ in
                guard let e = try show(r) else { return }
                try r.startFinderDrag(file)
                try r.input.drag(to: r.shelfIconPoint(3, e), duration: 0.2)
                let opened = try waitUntil(1.5) { tray(r, rowSize) != nil }
                guard opened, let row = tray(r, rowSize)?.bounds else {
                    try r.input.mouseUp()
                    return r.note("Messages folder: the tray never opened for the drag")
                }
                try r.input.drag(to: CGPoint(x: row.midX, y: row.midY), duration: 0.2)
                try r.input.hold(0.4)
                try r.input.mouseUp()
                try pause(1.5)
                r.note("Messages folder: the tray says \(trayTexts(r, rowSize))")
                r.observe("messages folder")
            }
        } catch {
            r.input.releaseAll()
            r.note("Messages folder: not measured, \(error)")
        }
    }
    r.check("app log: Hotbar is still running", World.alive(r.targetPID))
}

// MARK: Other apps and the Dock icon (1.0.5)

private let chrome = "/Applications/Google Chrome.app"

/// Runs a case with TextEdit moved below Finder's window. A hand-back to it, or a slow drag across it, brings it forward,
/// where it would cover the icons.
func withTextEditBelow(_ r: Run, _ body: () throws -> Void) throws {
    let text = r.dry ? nil : World.mainWindow(pid: r.textPID)
    let before = text.flatMap(AX.frame)?.origin
    func place(_ origin: CGPoint?) {
        guard let text, var origin else { return }
        AX.set(text, kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
    }
    let main = CGDisplayBounds(CGMainDisplayID())
    place(CGPoint(x: main.minX + 80, y: main.minY + 360))
    defer { place(before) }
    try body()
}

private func withClearSample(_ r: Run, _ body: (_ file: FinderCopy, _ folder: FinderCopy) throws -> Void) throws {
    try withTextEditBelow(r) { try withSample(r, body) }
}

func withStandIn(_ r: Run, _ body: (StandIn) throws -> Void) throws {
    let standIn = try StandIn(r, "drops", [], command: "drop-stand-in")
    defer { standIn.stop(r) }
    guard try r.dry || standIn.wait("ready", timeout: 15) != nil else { throw DriveError.setup("the drop stand-in's page never loaded") }
    try body(standIn)
}

/// Drags the held file by its name in the row. The button stays down over the target.
func dragOut(_ r: Run, to target: CGPoint, name: String = sampleName) throws {
    guard !r.dry else { return }
    guard let row = tray(r, rowSize)?.bounds, let label = r.hotbarWindows.first(where: { abs($0.frame.minX - row.minX) <= 2 && abs($0.frame.minY - row.minY) <= 2 })?.control(name) else {
        throw DriveError.setup("no \(name) in the tray to drag")
    }
    try r.require(.shelf, at: label.mid, "a press on the file")
    try r.input.move(to: label.mid)
    try r.input.mouseDown(at: label.mid)
    try pause(0.2)
    try r.input.drag(to: CGPoint(x: label.mid.x, y: label.mid.y - 20), duration: 0.1)
    try r.input.drag(to: target, duration: 0.3)
    try r.input.hold(0.5)
}

private func expectOriginal(_ r: Run, _ file: FinderCopy, _ what: String) {
    r.check("outside: \(what) the original is where it was, unchanged", r.dry ? nil : (try? Data(contentsOf: file.app)) == sampleText)
}

func expectGone(_ r: Run, _ what: String) throws {
    r.check("outside: \(what) the tray empties", r.dry ? nil : try waitUntil(3) { tray(r, rowSize) == nil }, "AX \(trayTexts(r, rowSize))")
}

/// Lets go of the held file over one zone of the stand-in, which must get the whole file.
private func dropOn(_ r: Run, _ standIn: StandIn, _ zone: DropStandIn.Zone) throws {
    let before = standIn.count("dropped"), at = DropStandIn.center(of: zone)
    try dragOut(r, to: at)
    try r.require(.standIn, at: at, "letting go")
    try r.input.mouseUp()
    let drop = try standIn.wait("dropped", after: before, timeout: 5)
    r.check("outside: the stand-in's \(zone.rawValue) zone gets the file", r.dry ? nil : drop?["zone"] as? String == zone.rawValue && drop?["name"] as? String == sampleName
        && drop?["count"] as? Int == 1 && drop?["text"] as? String == String(decoding: sampleText, as: UTF8.self), "\(drop ?? [:]); entered \(standIn.lines.last { $0["event"] as? String == "entered" } ?? [:])")
    try expectGone(r, "after a drop on the \(zone.rawValue) zone")
}

private let otherApps = Case("T5", "file-tray", "A held file lands in an app that reads only files, one that also reads promises and gets it once, and a web page's upload field and drop zone; Esc and the Trash leave the original alone", blocked: needsHotbar) { r in
    try onSmallShelf(r, stayOpen: "untilClicked") {
        try withClearSample(r) { file, _ in
            try withStandIn(r) { standIn in
                for zone in [DropStandIn.Zone.files, .field, .page, .either] {
                    _ = try dropIn(r, file, .first)
                    try dropOn(r, standIn, zone)
                    expectOriginal(r, file, "after a drop on the \(zone.rawValue) zone")
                    r.observe("dropped \(zone.rawValue)")
                    if !r.dry, tray(r, rowSize) != nil { try clearTray(r) } else { try hideWithShortcut(r) }
                }
                _ = try dropIn(r, file, .first)
                let before = standIn.count("dropped")
                try dragOut(r, to: DropStandIn.center(of: .files))
                try r.input.press("esc")
                try pause(0.3)
                try r.input.mouseUp()
                try pause(0.5)
                r.check("outside: Esc drops nothing", r.dry ? nil : standIn.count("dropped") == before)
                try expectHeld(r, rowSize, "after Esc")
                guard !r.dry, let trash = World.dock()?.items.first(where: { $0.title == "Trash" }) else { return }
                try dragOut(r, to: CGPoint(x: trash.frame.midX, y: trash.frame.midY))
                try r.input.mouseUp()
                try pause(1.5)
                expectOriginal(r, file, "after a drop on the Trash")
                r.note("Trash: the tray says \(trayTexts(r, rowSize))")
                r.observe("trash")
            }
        }
    }
}

private let chromePage = Case("T6", "file-tray", "A held file lands in a page's drop zone and upload field in Chrome, whose drop code Slack shares, and an image dragged from the page goes in the tray and out again, to the page and to Finder", blocked: { r in
    FileManager.default.fileExists(atPath: chrome) ? needsHotbar(r) : "Chrome is not installed"
}) { r in
    try onSmallShelf(r, stayOpen: "untilClicked") {
        try withClearSample(r) { file, folder in
            let dir = Store.dir.appending(path: "chrome-\(UUID().uuidString)"), html = dir.appending(path: "page.html"), f = DropStandIn.frame
            let browser = Process()
            defer {
                if browser.isRunning { browser.terminate() }
                try? FileManager.default.removeItem(at: dir)
            }
            guard !r.dry else { return }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try DropStandIn.page.write(to: html, atomically: true, encoding: .utf8)
            let image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation.flatMap(NSBitmapImageRep.init)
            try image?.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "pic.png"))
            browser.executableURL = URL(fileURLWithPath: chrome + "/Contents/MacOS/Google Chrome")
            browser.arguments = ["--app=\(html.absoluteString)", "--user-data-dir=\(dir.appending(path: "profile").path)", "--no-first-run", "--no-default-browser-check",
                                 "--use-mock-keychain", "--window-position=\(Int(f.minX)),\(Int(f.minY))", "--window-size=\(Int(f.width)),\(Int(f.height))"]
            browser.standardOutput = FileHandle.nullDevice
            browser.standardError = FileHandle.nullDevice
            try browser.run()
            r.standIn = browser.processIdentifier
            @MainActor func title() -> String { World.mainWindow(pid: r.standIn).flatMap { AX.get($0, kAXTitleAttribute) } ?? "" }
            guard try waitUntil(30, { title().contains("waiting") }), let window = World.windows(pid: r.standIn).first(where: { $0.layer == 0 && $0.bounds.height > 100 }) else {
                throw DriveError.setup("Chrome showed no page; title \(title())")
            }
            try pause(1)
            let top = window.bounds.minY + 32, height = window.bounds.maxY - top
            for (zone, part) in [("page", 0.75), ("field", 0.25)] {
                _ = try dropIn(r, file, .first)
                let at = CGPoint(x: window.bounds.midX, y: top + height * part)
                try dragOut(r, to: at)
                try r.require(.standIn, at: at, "letting go")
                try r.input.mouseUp()
                let got = try waitUntil(5) { title().contains("\"zone\":\"\(zone)\"") }
                r.check("outside: Chrome's \(zone) gets the file", got && title().contains(sampleName) && title().contains("A synthetic file"), "title \(title())")
                try expectGone(r, "after a drop in Chrome's \(zone)")
                expectOriginal(r, file, "after a drop in Chrome's \(zone)")
                r.observe("chrome \(zone)")
                if tray(r, rowSize) != nil { try clearTray(r) } else { try hideWithShortcut(r) }
            }
            let inbox = FileManager.default.temporaryDirectory.appending(path: "\(r.s.bundleID).tray")
            @MainActor func kept() -> Int { (try? FileManager.default.subpathsOfDirectory(atPath: inbox.path))?.filter { $0.hasSuffix("/pic.png") }.count ?? 0 }
            let already = kept()
            try dragPromiseIn(r, from: CGPoint(x: window.bounds.maxX - 24, y: window.bounds.maxY - 24), name: "pic.png")
            r.observe("chrome image")
            let page = CGPoint(x: window.bounds.midX, y: top + height * 0.75)
            try dragOut(r, to: page, name: "pic.png")
            try r.require(.standIn, at: page, "letting go")
            try r.input.mouseUp()
            r.check("outside: Chrome's page gets the image back", try waitUntil(5) { title().contains("\"name\":\"pic.png\"") && title().contains("\"count\":1") }, "title \(title())")
            try expectGone(r, "after the image went back to Chrome's page")
            try hideWithShortcut(r)

            try dragPromiseIn(r, from: CGPoint(x: window.bounds.maxX - 24, y: window.bounds.maxY - 24), name: "pic.png")
            let target = try r.finderItem(folder), copy = folder.app.appending(path: "pic.png"), original = try Data(contentsOf: dir.appending(path: "pic.png"))
            try dragOut(r, to: target, name: "pic.png")
            try r.require(.finder, at: target, "letting go")
            try r.input.mouseUp()
            r.check("outside: Finder copies the image Chrome made", try waitUntil(5) { (try? Data(contentsOf: copy)) == original }, "\(copy.path)")
            try hideWithShortcut(r)
            r.check("outside: both images Chrome made are still in Hotbar's temporary folder after their drops", kept() == already + 2, "\(already) before, \(kept()) now")
            try r.relaunchKeeping(r.s.libraryURL)
            _ = try dropIn(r, file, .first)
            r.check("outside: they're still there once the tray is used after a relaunch", kept() == already + 2, "\(already) before, \(kept()) now")
            try clearTray(r)
        }
    }
}

/// Lets go of a Finder drag on Hotbar's Dock icon.
private func dropOnDock(_ r: Run, _ file: FinderCopy) throws {
    try r.startFinderDrag(file)
    try letGoOnDock(r)
}

func letGoOnDock(_ r: Run) throws {
    guard !r.dry else { return }
    for _ in 0..<2 {
        guard let icon = World.dockItem(r.s.appURL)?.frame else { throw DriveError.setup("no Dock item for Hotbar") }
        try r.input.drag(to: CGPoint(x: icon.midX, y: icon.midY), duration: 0.3)
        try r.input.hold(0.2)
    }
    r.observe("over the Dock icon")
    try r.input.mouseUp()
}

/// Lets go of a Finder drag on Hotbar's Dock icon `rest` seconds after the pointer gets onto it, and returns the time
/// measured from the arrival. letGoOnDock settles twice and takes a screenshot over the icon, which takes seconds on a
/// hosted Mac.
private func quickDropOnDock(_ r: Run, _ file: FinderCopy, rest: Double) throws -> Double {
    try r.startFinderDrag(file)
    guard !r.dry else { return rest }
    return try glideOntoDockIcon(r, r.s.appURL, rest: rest)
}

/// Takes the held drag onto a Dock icon in one movement, with no stop on the way, and lets go.
private func glideOntoDockIcon(_ r: Run, _ app: URL, rest: Double) throws -> Double {
    guard let icon = World.dockItem(app)?.frame else { throw DriveError.setup("no Dock item for \(app.lastPathComponent)") }
    try r.input.drag(to: CGPoint(x: icon.midX, y: icon.minY - 12), duration: 0.3)
    let arrived = nowNs()
    try r.input.drag(to: CGPoint(x: icon.midX, y: icon.midY), duration: 0.03)
    try r.input.hold(max(0, rest - Double(nowNs() - arrived) / 1e9))
    try r.input.mouseUp()
    let held = Double(nowNs() - arrived) / 1e9
    r.record("dock-drop", ["rest": rest, "held": held, "icon": rect(icon)])
    return held
}

private let quickDockDrop = Case("T18", "file-tray", "A file let go on the Dock icon within a second of getting there goes in the tray, with the shelf closed or open, and the original stays", blocked: needsHotbar) { r in
    try onSmallShelf(r, stayOpen: "standard") {
        try withClearSample(r) { file, _ in
            let before = r.dry ? [] : survey(file.app, identity: true)
            for open in [false, true] {
                for rest in [0.3, 0.8] {
                    let what = "let go \(rest) s after arriving with the shelf \(open ? "open" : "closed"),"
                    var e: StateEvent?
                    if open { e = try show(r) }
                    let m = r.mark()
                    var held = try quickDropOnDock(r, file, rest: rest)
                    // The Dock can lose a drop on any app's icon. Hotbar is activated by every drop that reaches it, so
                    // only one it never heard of is made again.
                    if !r.dry, try !waitUntil(3, { r.events(since: m).contains { $0.event == "app_activated" } }) {
                        r.note("\(what) Hotbar heard nothing of the drop, so it was made once more")
                        held = try quickDropOnDock(r, file, rest: rest)
                    }
                    let measured = String(format: "%.2f", held)
                    r.note("\(what) the pointer was on the icon for \(measured) s")
                    r.check("harness: \(what) the button came up within a second", r.dry ? nil : held < 1, "\(measured) s")
                    if open {
                        try expectOpen(r, e, "a quick drop on the Dock icon", since: m)
                    } else {
                        try r.expectShow("dock", since: m)
                    }
                    try expectHeld(r, rowSize, what)
                    expectUntouched(r, what, file, before)
                    r.observe("quick drop \(open ? "open" : "closed") \(measured)")
                    if r.dry || tray(r, rowSize) != nil { try clearTray(r) } else { try hideWithShortcut(r) }
                }
            }
        }
    }
}

private let dockDrop = Case("T7", "file-tray", "A file dropped on the Dock icon goes in the tray with the shelf closed, open or not running; a second one joins it, files let go there from the tray stay, a folder and two files at once go in, and an app stays out", blocked: needsHotbar) { r in
    try onSmallShelf(r, stayOpen: "standard") {
        try withClearSample(r) { file, folder in
            let second = FinderCopy(dir: file.dir, app: file.dir.appending(path: secondName), window: file.window)
            if !r.dry {
                try Data("Another file.\n".utf8).write(to: second.app)
                try pause(1)
                for item in [file.app, folder.app] {
                    let apps = NSWorkspace.shared.urlsForApplications(toOpen: item).map(\.standardizedFileURL.path)
                    r.check("outside: Hotbar isn't among the apps Open With lists for \(item.lastPathComponent)", !apps.contains(r.s.appURL.standardizedFileURL.path), "\(apps)")
                }
            }
            var m = r.mark()
            try dropOnDock(r, file)
            var e = try r.expectShow("dock", since: m)
            try expectHeld(r, rowSize, "dropped on the Dock icon with the shelf closed,")
            r.observe("dock closed")

            m = r.mark()
            try dropOnDock(r, second)
            try expectOpen(r, e, "a second file dropped on the Dock icon", since: m)
            try expectHeld(r, rowSize, "with a file already held,", name: "2 files")
            if let row = tray(r, rowSize)?.bounds {
                try dragOut(r, to: CGPoint(x: row.midX, y: row.minY - 60), name: "2 files")
                try letGoOnDock(r)
                try pause(2)
                try expectHeld(r, rowSize, "let go on Hotbar's own Dock icon,", name: "2 files")
            }
            try clearTray(r)

            e = try show(r)
            m = r.mark()
            try dropOnDock(r, file)
            try expectOpen(r, e, "a file dropped on the Dock icon", since: m)
            try expectHeld(r, rowSize, "dropped on the Dock icon with the shelf open,")
            try clearTray(r)

            m = r.mark()
            try dropOnDock(r, folder)
            try r.expectShow("dock", since: m)
            try expectHeld(r, rowSize, "with a folder dropped on the Dock icon,", name: folder.app.lastPathComponent)
            try clearTray(r)

            if !r.dry {
                try FileManager.default.removeItem(at: folder.app)
                try pause(1)
                let item = try r.finderItem(file)
                try r.click(CGPoint(x: item.x, y: item.y + 110), on: .finder)
                try r.input.press("cmd+a")
                try pause(0.3)
            }
            m = r.mark()
            try dropOnDock(r, file)
            try r.expectShow("dock", since: m)
            try expectHeld(r, rowSize, "with two files dropped on the Dock icon,", name: "2 files")
            r.observe("dock two files")
            try clearTray(r)

            let app = FinderCopy(dir: file.dir, app: file.dir.appending(path: "Sample.app"), window: file.window)
            if !r.dry {
                try FileManager.default.removeItem(at: second.app)
                try FileManager.default.createDirectory(at: app.app.appending(path: "Contents"), withIntermediateDirectories: true)
                try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "org.example.sample", "CFBundlePackageType": "APPL"], format: .xml, options: 0)
                    .write(to: app.app.appending(path: "Contents/Info.plist"))
                try pause(1)
            }
            m = r.mark()
            try dropOnDock(r, app)
            try pause(1)
            r.check("outside: an app dropped on the Dock icon stays out of the tray", r.dry ? nil : tray(r, rowSize) == nil, saw(r, m))
            r.note("app: the shelf \(r.last?.panelVisible == true ? "opened" : "stayed closed")")
            try hideWithShortcut(r)

            try r.relaunchKeeping(r.s.libraryURL, files: [file.app])
            r.check("app log: opening a file with Hotbar not running shows the shelf", r.dry ? nil : r.events(since: r.launchMark).contains { $0.event == "show" }, saw(r, r.launchMark))
            if !r.dry, r.last?.panelVisible != true { _ = try show(r) }
            try expectHeld(r, rowSize, "opened with Hotbar not running,")
            try clearTray(r)
        }
    }
}

/// Drags a file another app makes at the drop from its window into the tray, which must hold it.
private func dragPromiseIn(_ r: Run, from: CGPoint, name: String) throws {
    let m = r.mark()
    guard try dropPromise(r, from: from, name) else { return }
    try expectHeld(r, rowSize, "after an app made \(name),", name: name)
    r.note("\(name): \(saw(r, m))")
}

/// Opens the shelf and lets go in its tray of what another app promises. False when the tray never opened.
func dropPromise(_ r: Run, from: CGPoint, _ what: String) throws -> Bool {
    guard let e = try show(r) else { return false }
    let m = r.mark()
    try r.require(.standIn, at: from, "a press on the promised file")
    try r.input.move(to: from)
    try r.input.mouseDown(at: from)
    try pause(0.2)
    try r.input.drag(to: CGPoint(x: from.x - 30, y: from.y), duration: 0.2)
    try pause(0.3)
    try r.input.drag(to: r.shelfIconPoint(3, e), duration: 0.3)
    guard try waitUntil(1.5, { tray(r, rowSize) != nil }), let row = tray(r, rowSize)?.bounds else {
        try r.input.mouseUp()
        r.check("outside: the tray opens for \(what)", false, saw(r, m))
        return false
    }
    try r.input.drag(to: CGPoint(x: row.midX, y: row.midY), duration: 0.2)
    try r.input.hold(0.4)
    try r.input.mouseUp()
    return true
}

private let onTheWay = Case("T8", "file-tray", "A file dropped on the Dock icon follows to another desktop and out of the tray on the first drag, and its card stays when an app opens from the shelf", blocked: needsHotbar) { r in
    let calculatorID = "com.apple.calculator"
    try onSmallShelf(r, stayOpen: "standard") {
        try withClearSample(r) { file, _ in
            try withStandIn(r) { standIn in
                var m = r.mark()
                _ = try quickDropOnDock(r, file, rest: 0.3)
                try r.expectShow("dock", since: m)
                try expectHeld(r, rowSize, "dropped on the Dock icon,")
                let sw = try r.switchDesktop()
                do {
                    r.note("another desktop: shelf \(r.last?.panelVisible == true ? "open" : "closed"), tray \(tray(r, rowSize) != nil ? "row" : tray(r, cardSize) != nil ? "card" : "gone")")
                    try expectHeld(r, rowSize, "on another desktop,")
                    try dropOn(r, standIn, .files)
                    expectOriginal(r, file, "after a drop from another desktop")
                } catch {
                    r.input.releaseAll()
                    try? r.switchBack(sw)
                    throw error
                }
                try r.switchBack(sw)
                try hideWithShortcut(r)

                guard let e = try dropIn(r, file, .first) else { return }
                try r.launching([calculatorID]) {
                    m = r.mark()
                    try r.clickShelfIcon(0, e)
                    try r.expectHide("launch", since: m)
                    try expectHeld(r, cardSize, "after an app opened from the shelf,")
                    r.observe("card after launch")
                }
                _ = try show(r)
                try expectHeld(r, rowSize, "with the shelf open again,")
                m = r.mark()
                try r.esc()
                try r.expectHide("esc", since: m)
                r.check("outside: Esc puts the card away", r.dry ? nil : tray(r, cardSize) == nil && tray(r, rowSize) == nil)
            }
        }
    }
}

let trayCases: [Case] = [clickAway, pointerLeaves, everyDesktop, messagesFolder, otherApps, chromePage, dockDrop, onTheWay] + trayOriginalCases + trayPileCases + [quickDockDrop]
