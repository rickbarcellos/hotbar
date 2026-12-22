import AppKit

// MARK: File Tray (1.0.4)

private let textEditID = "com.apple.TextEdit"
private let sampleName = "Tray sample.txt"
private let sampleText = Data("A synthetic file for hotbar-drive.\n".utf8)
private let rowSize = CGSize(width: 544, height: 52)
private let cardSize = CGSize(width: 240, height: 52)
/// What a used file carries: a name macOS keeps to itself, one Hotbar can't know, and two a copy keeps.
private let droppedAttributes = ["com.apple.macl", "org.example.unknown"]
private let keptAttributes = ["com.apple.quarantine": Data("0081;00000000;hotbar-drive;".utf8), "com.apple.metadata:kMDItemWhereFroms": Data([1, 2, 3])]

private enum Opening: String, CaseIterable {
    case first = "with the shelf already open", midDrag = "with the shelf opened mid-drag", adding = "after +"
}

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private func needsHotbar(_ r: Run) -> String? { r.isStandIn ? "the stand-in has no File Tray" : nil }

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
        for name in droppedAttributes + keptAttributes.keys {
            let value = keptAttributes[name] ?? Data(repeating: 7, count: 72)
            guard value.withUnsafeBytes({ setxattr(file.app.path, name, $0.baseAddress, $0.count, 0, 0) }) == 0 else {
                throw DriveError.setup("could not set \(name) on the sample: \(String(cString: strerror(errno)))")
            }
        }
    }
    try r.showInFinder(&file)
    try body(file, FinderCopy(dir: dir, app: out, window: file.window))
}

private func onSmallShelf(_ r: Run, stayOpen: String, _ body: () throws -> Void) throws {
    guard let calculator = Fixture.app(Fixture.calculator) else { throw DriveError.setup("no Calculator on this Mac") }
    let pages = [Fixture.Page(id: "tray", title: "Tray", items: [calculator])]
    try r.restoringFixture {
        try r.relaunch(r.caseID) { try Fixture.write(pages, to: $0, settings: ["stayOpen": stayOpen, "pinned": false]) }
        try body()
    }
}

private func show(_ r: Run) throws -> StateEvent? {
    let m = r.mark()
    try r.shortcut()
    let e = try r.expectShow("hotkey", since: m)
    try pause(0.3)
    return e
}

private func hideWithShortcut(_ r: Run) throws {
    guard r.dry || r.last?.panelVisible == true else { return }
    let m = r.mark()
    try r.shortcut()
    try r.expectHide("same_trigger", since: m)
    try pause(0.3)
}

private func tray(_ r: Run, _ size: CGSize) -> Win? {
    World.windows(pid: r.targetPID).first { abs($0.bounds.width - size.width) <= 1 && abs($0.bounds.height - size.height) <= 1 }
}

private func trayTexts(_ r: Run, _ size: CGSize) -> [String] {
    guard let bounds = tray(r, size)?.bounds else { return [] }
    return r.hotbarWindows.first { abs($0.frame.minX - bounds.minX) <= 2 && abs($0.frame.minY - bounds.minY) <= 2 && abs($0.frame.width - bounds.width) <= 2 }?.texts ?? []
}

private func expectHeld(_ r: Run, _ size: CGSize, _ what: String) throws {
    var texts: [String] = []
    let held = r.dry ? nil : try waitUntil(3) {
        texts = trayTexts(r, size)
        return texts.contains(sampleName)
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
private func clearTray(_ r: Run) throws {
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
            r.check("outside: the copy has the same contents", (try? Data(contentsOf: copy)) == sampleText, "\(copy.path)")
            r.check("outside: the original is unchanged", (try? Data(contentsOf: file.app)) == sampleText)
            for (name, value) in keptAttributes {
                r.check("outside: the copy keeps \(name)", name == "com.apple.quarantine" ? attribute(name, of: copy) != nil : attribute(name, of: copy) == value,
                        attribute(name, of: copy).map { String(decoding: $0, as: UTF8.self) } ?? "none")
            }
            r.check("outside: the copy drops org.example.unknown", attribute("org.example.unknown", of: copy) == nil)
            r.check("outside: the card goes once the copy is confirmed", tray(r, cardSize) == nil, "AX \(trayTexts(r, cardSize))")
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

let trayCases: [Case] = [clickAway, pointerLeaves, everyDesktop, messagesFolder]
