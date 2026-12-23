import AppKit

// MARK: Several files: the pile, its list, the card and the Dock menu

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private func text(_ name: String) -> Sample { Sample(name: name) { try Data("\(name), synthetic.\n".utf8).write(to: $0) } }

/// Three files, a folder and the empty folder Out in one Finder window.
private struct Batch {
    let place: Place
    let items: [FinderCopy]
    let before: [[String]]

    init(_ r: Run) throws {
        place = try Place(r, scratch(r, "batch"), text("Report.txt"), height: 390)
        var items = [place.item]
        for sample in [text("Notes.txt"), text("Plan.txt"), .folder] {
            let url = place.item.dir.appending(path: sample.name)
            try sample.make(url)
            items.append(FinderCopy(dir: place.item.dir, app: url, window: place.item.window))
        }
        self.items = items
        before = items.map { survey($0.app, identity: true) }
        try pause(1.5)
    }

    func copy(_ index: Int) -> URL { place.out.app.appending(path: items[index].app.lastPathComponent) }

    /// Finder made whole copies of these, and only these, and every original is as it was.
    func expectCopies(_ r: Run, _ what: String, _ indexes: [Int]) throws {
        for index in indexes { try expectCopy(r, "\(what), \(items[index].app.lastPathComponent)", of: items[index], before: before[index], at: copy(index)) }
        let want = indexes.map { items[$0].app.lastPathComponent }.sorted()
        r.check("outside: \(what), Out holds exactly \(want)", place.received == want, "\(place.received)")
        place.emptyOut()
        try pause(0.5)
    }

    func expectOriginals(_ r: Run, _ what: String) {
        for (item, before) in zip(items, before) { expectUntouched(r, "\(what), \(item.app.lastPathComponent)", item, before) }
    }
}

/// Selects items as a hand does: a click on empty space, one on the first item and Command-clicks on the rest. Then lifts
/// them all by the first. A click that only brings Finder forward leaves the old selection, so a drag that carries the
/// wrong number is put back and tried again.
private func lift(_ r: Run, _ items: [FinderCopy]) throws {
    for attempt in 1...3 {
        if items.count > 1, let window = items[0].window.flatMap(AX.frame) {
            try r.click(CGPoint(x: window.maxX - 30, y: window.midY), on: .finder)
            try pause(0.3)
            for (index, item) in items.enumerated() {
                let at = try r.finderItem(item)
                try r.input.holding(index == 0 ? [] : ["cmd"]) { try r.click(at, on: .finder) }
                try pause(0.2)
            }
        }
        try r.startFinderDrag(items[0])
        let carried = NSPasteboard(name: .drag).pasteboardItems?.count
        if carried == items.count { return }
        r.record("finder-selection", ["attempt": attempt, "want": items.count, "carried": carried ?? NSNull()])
        r.observe("Finder drags \(carried ?? 0)")
        r.cancelDrag()
    }
    throw DriveError.setup("Finder never dragged all \(items.count) items")
}

/// Lets go of items on an app's cell of the open shelf. The tray says what a drop would do while they're over it.
private func dropOnShelf(_ r: Run, _ items: [FinderCopy], saying: String? = nil) throws {
    let shown = r.last?.panelVisible == true ? r.openState(since: r.launchMark) : try show(r)
    guard let open = shown else { throw DriveError.setup("the shelf never opened") }
    try lift(r, items)
    let at = r.shelfIconPoint(3, open)
    try r.bringDrag(to: at)
    try r.input.hold(0.4)
    if let saying { try expectHeld(r, rowSize, "with \(items.count) over the shelf,", name: saying) }
    try r.require(.shelf, at: at, "letting go")
    try r.input.mouseUp()
}

private func trayWindow(_ r: Run) -> HotbarWindow? {
    r.hotbarWindows.first { $0.title == "File Tray" || $0.has("Show files") || $0.has("Hide files") }
}

/// Presses what the tray, open list included, calls by this name and drags it onto a target.
private func drag(_ r: Run, _ name: String, to target: CGPoint, on kind: ClickTarget) throws {
    guard let window = trayWindow(r), let control = window.control(name) else { throw DriveError.setup("no \(name) in the tray, which says \(trayWindow(r)?.texts ?? [])") }
    let at = CGPoint(x: min(control.mid.x, control.frame.minX + 40), y: control.mid.y)
    try r.require(.shelf, at: at, "a press on \(name)")
    try r.input.move(to: at)
    try r.input.mouseDown(at: at)
    try pause(0.2)
    try r.input.drag(to: CGPoint(x: at.x, y: at.y - 20), duration: 0.1)
    try r.input.drag(to: target, duration: 0.3)
    try r.input.hold(0.5)
    try r.require(kind, at: target, "letting go")
}

private func press(_ r: Run, _ name: String) throws {
    let window = trayWindow(r)
    try r.click(window?.control(name, roles: [kAXButtonRole]), "the tray's \(name)", in: window, on: .shelf)
    try pause(0.4)
}

private func expectSays(_ r: Run, _ text: String, _ what: String) throws {
    let says = try waitUntil(3) { trayWindow(r)?.has(text) == true }
    r.check("AX: \(what) the tray says \(text)", says, "\(trayWindow(r)?.texts ?? [])")
}

private func carried(_ r: Run, _ m: Int) -> [String] { r.events(since: m).filter { $0.event == "tray_drag_began" }.compactMap(\.path).sorted() }

private let pile = Case("T14", "file-tray", "Four items go in at once and out as a pile, into Finder and into an app; the same ones again aren't added twice, Esc keeps them all, and one that was moved away stays behind and says so", blocked: needsHotbar) { r in
    try whole(r) {
        let batch = try Batch(r), items = batch.items
        defer { batch.place.close(r) }
        try dropOnShelf(r, items, saying: "Drop in Tray")
        try expectHeld(r, rowSize, "after four at once,", name: "4 files")
        r.observe("four files")
        try dropOnShelf(r, [items[0], items[1]], saying: "Already here")
        try expectHeld(r, rowSize, "after two of them again,", name: "4 files")

        let out = try r.finderItem(batch.place.out)
        try drag(r, "4 files", to: out, on: .finder)
        r.observe("dragging the pile")
        try r.input.press("esc")
        try pause(0.3)
        try r.input.mouseUp()
        try pause(0.8)
        r.check("outside: Esc copies nothing", batch.place.received.isEmpty, "\(batch.place.received)")
        try expectHeld(r, rowSize, "after Esc", name: "4 files")

        let m = r.mark()
        try drag(r, "4 files", to: out, on: .finder)
        try r.input.mouseUp()
        try batch.expectCopies(r, "the pile", [0, 1, 2, 3])
        r.check("app log: the drag carried the four originals' addresses", carried(r, m) == items.map(\.app.path).sorted(), "\(carried(r, m))")
        try expectGone(r, "after the pile dropped in Finder")

        try withStandIn(r) { standIn in
            try dropOnShelf(r, items)
            try expectHeld(r, rowSize, "after four at once,", name: "4 files")
            let count = standIn.count("dropped")
            try drag(r, "4 files", to: DropStandIn.center(of: .files), on: .standIn)
            try r.input.mouseUp()
            let drop = try standIn.wait("dropped", after: count, timeout: 5)
            r.check("outside: the other app gets all four", drop?["count"] as? Int == 4, "\(drop ?? [:])")
            try expectGone(r, "after the pile dropped in an app")
            batch.expectOriginals(r, "after a drop in an app")
        }

        try dropOnShelf(r, items)
        try expectHeld(r, rowSize, "after four at once,", name: "4 files")
        let elsewhere = batch.place.item.dir.appending(path: "Moved.txt")
        try FileManager.default.moveItem(at: items[1].app, to: elsewhere)
        try reach(r)
        try expectHeld(r, rowSize, "once one was moved,", name: "3 of 4 ready")
        r.observe("one missing")
        try drag(r, "3 of 4 ready", to: try r.finderItem(batch.place.out), on: .finder)
        try r.input.mouseUp()
        try batch.expectCopies(r, "the pile without the moved one", [0, 2, 3])
        try expectHeld(r, rowSize, "after the other three left,", name: "Not found")
        try FileManager.default.moveItem(at: elsewhere, to: items[1].app)
        try reach(r)
        try expectHeld(r, rowSize, "once it was back,", name: items[1].app.lastPathComponent)
        batch.expectOriginals(r, "at the end")
        try clearTray(r)
    }
}

private let list = Case("T15", "file-tray", "The list shows every name; dragging one takes only that file, its × leaves one out, the rest stay, and the list closes at the last one", blocked: needsHotbar) { r in
    try whole(r) {
        let batch = try Batch(r), items = batch.items, names = items.map(\.app.lastPathComponent)
        defer { batch.place.close(r) }
        try dropOnShelf(r, items)
        try expectHeld(r, rowSize, "after four at once,", name: "4 files")
        try press(r, "Show files")
        for name in names { try expectSays(r, name, "with the list open,") }
        r.check("outside: the shelf's icons stay in sight", r.openState(since: r.launchMark).map { e in trayWindow(r).map { !$0.frame.insetBy(dx: 2, dy: 2).intersects(e.cg) } ?? false }, "tray \(trayWindow(r).map { rect($0.frame) } ?? [])")
        r.observe("list open")

        let m = r.mark()
        try drag(r, names[1], to: try r.finderItem(batch.place.out), on: .finder)
        try r.input.mouseUp()
        try batch.expectCopies(r, "one from the list", [1])
        r.check("app log: that drag carried only the one", carried(r, m) == [items[1].app.path], "\(carried(r, m))")
        try expectSays(r, "3 files", "after one left,")
        r.check("AX: its name is gone from the list", trayWindow(r)?.has(names[1]) == false, "\(trayWindow(r)?.texts ?? [])")

        try press(r, "Remove \(names[2])")
        try expectSays(r, "2 files", "after one was left out,")
        batch.expectOriginals(r, "after a file was left out of the tray")
        r.observe("list with two")
        try press(r, "Hide files")
        try expectHeld(r, rowSize, "with the list closed again,", name: "2 files")
        try press(r, "Show files")
        try press(r, "Remove \(names[0])")
        try expectHeld(r, rowSize, "with one left,", name: names[3])
        try clearTray(r)
        batch.expectOriginals(r, "at the end")
    }
}

/// Right-clicks Hotbar in the Dock and picks an item from its menu.
private func pickInDock(_ r: Run, _ title: String) throws {
    guard let icon = World.dockItem(r.s.appURL)?.frame, let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
        throw DriveError.setup("no Dock item for Hotbar")
    }
    let app = AXUIElementCreateApplication(dock.processIdentifier)
    try r.input.otherClick(at: CGPoint(x: icon.midX, y: icon.midY), button: .right)
    var item: AXUIElement?
    let offered = try waitUntil(4) {
        item = AX.find(app, depth: 8) { AX.role($0) == kAXMenuItemRole && AX.label($0) == title }
        return item.flatMap(AX.frame) != nil
    }
    r.observe("Dock menu, \(title)")
    r.check("AX: Hotbar's Dock menu offers \(title)", offered, "\(AX.all(app, depth: 8) { AX.role($0) == kAXMenuItemRole }.map(AX.label))")
    guard let frame = item.flatMap(AX.frame) else {
        try r.input.press("esc")
        throw DriveError.setup("no \(title) to pick")
    }
    try r.input.click(at: CGPoint(x: frame.midX, y: frame.midY))
    try pause(0.8)
}

private let card = Case("T16", "file-tray", "Open File Tray in the Dock menu shows an empty card that stays while someone looks for files; it takes several, more join from the Dock icon with the shelf closed, the shelf shows the same ones, and the card gives them all; an app dropped with a file goes on the page and the file in the tray", blocked: needsHotbar) { r in
    try whole(r, stayOpen: "standard") {
        let batch = try Batch(r), items = batch.items, start = r.mark()
        defer { batch.place.close(r) }
        try pickInDock(r, "Open File Tray")
        try expectHeld(r, cardSize, "opened from the Dock,", name: "Drop files here")
        for item in [items[3], items[0]] { try r.click(try r.finderItem(item), on: .finder) }
        try pause(0.5)
        try expectHeld(r, cardSize, "after clicks in Finder,", name: "Drop files here")

        guard let empty = tray(r, cardSize)?.bounds else { throw DriveError.setup("no card to drop on") }
        let at = CGPoint(x: empty.midX - 20, y: empty.midY)
        try lift(r, [items[0], items[1]])
        try r.bringDrag(to: at, duration: 0.3)
        try r.input.hold(0.4)
        r.observe("two over the card")
        try r.require(.shelf, at: at, "letting go")
        try r.input.mouseUp()
        try expectHeld(r, cardSize, "after two dropped on it,", name: "2 files")

        try r.startFinderDrag(items[2])
        try letGoOnDock(r)
        try expectHeld(r, cardSize, "after another dropped on the Dock icon,", name: "3 files")
        r.check("app log: the shelf stayed closed all along", !r.events(since: start).contains { $0.event == "show" }, saw(r, start))

        try pickInDock(r, "Hide File Tray")
        r.check("outside: Hide File Tray puts the card away", tray(r, cardSize) == nil)
        try pickInDock(r, "Open File Tray")
        try expectHeld(r, cardSize, "opened again,", name: "3 files")
        _ = try show(r)
        try expectHeld(r, rowSize, "with the shelf open,", name: "3 files")
        let m = r.mark()
        try r.click(try r.finderItem(items[3]), on: .finder)
        try r.expectHide("outside_click", since: m)
        try expectHeld(r, cardSize, "after the shelf closed,", name: "3 files")
        try drag(r, "3 files", to: try r.finderItem(batch.place.out), on: .finder)
        try r.input.mouseUp()
        try batch.expectCopies(r, "the card's pile", [0, 1, 2])
        r.check("outside: the card goes with the last file", try waitUntil(3) { tray(r, cardSize) == nil })

        let m2 = r.mark()
        try lift(r, [items[0], items[1], items[2]])
        try letGoOnDock(r)
        try r.expectShow("dock", since: m2)
        try expectHeld(r, rowSize, "after three at once on the Dock icon,", name: "3 files")
        try clearTray(r)

        let app = FinderCopy(dir: batch.place.item.dir, app: batch.place.item.dir.appending(path: "Sample.app"), window: batch.place.item.window)
        try FileManager.default.createDirectory(at: app.app.appending(path: "Contents"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "org.example.sample", "CFBundlePackageType": "APPL"], format: .xml, options: 0)
            .write(to: app.app.appending(path: "Contents/Info.plist"))
        try FileManager.default.removeItem(at: items[3].app)
        try pause(1.5)
        try lift(r, [app, items[0]])
        guard let open = try show(r) else { return }
        let cell = r.shelfIconPoint(3, open), m3 = r.mark()
        try r.bringDrag(to: cell)
        try r.input.hold(0.4)
        r.observe("an app and a file over the shelf")
        try r.require(.shelf, at: cell, "letting go")
        try r.input.mouseUp()
        let added = try r.next("add", since: m3)
        r.check("app log: the app goes on the page", added?.app == "org.example.sample", added?.summary ?? saw(r, m3))
        try expectHeld(r, rowSize, "after an app and a file dropped together,", name: items[0].app.lastPathComponent)
        try clearTray(r)
    }
}

private let promises = Case("T17", "file-tray", "From an app that makes its files at the drop, as Mail does, three go in at once and out to Finder; one it can't make says Unavailable, and two under one name don't stop Hotbar", blocked: needsHotbar) { r in
    try whole(r) {
        let place = try Place(r, scratch(r, "promises"), text("Report.txt"))
        defer { place.close(r) }
        let standIn = try StandIn(r, "promises", [], command: "promise-stand-in")
        defer { standIn.stop(r) }
        guard try standIn.wait("ready", timeout: 15) != nil else { throw DriveError.setup("the promising app never opened its window") }
        let three = PromiseStandIn.Zone.three.names
        @MainActor func asked(_ names: [String]) -> [[String: Any]] { standIn.lines.filter { $0["event"] as? String == "asked" && names.contains($0["name"] as? String ?? "") } }

        guard try dropPromise(r, from: PromiseStandIn.center(of: .three), "three promised files") else { return }
        try expectHeld(r, rowSize, "after an app made three,", name: "3 files")
        r.observe("three promised")
        try drag(r, "3 files", to: try r.finderItem(place.out), on: .finder)
        try r.input.mouseUp()
        let copied = try waitUntil(10) { three.allSatisfy { (try? String(contentsOf: place.out.app.appending(path: $0), encoding: .utf8)) == PromiseStandIn.text($0) } }
        r.check("outside: Finder copies all three, whole", copied && place.received == three.sorted(), "\(place.received)")
        try expectGone(r, "after the three dropped in Finder")
        try hideWithShortcut(r)

        guard try dropPromise(r, from: PromiseStandIn.center(of: .oneFails), "a file that can't be made") else { return }
        try expectHeld(r, rowSize, "after an app made one of two,", name: "1 of 2 ready")
        try press(r, "Show files")
        try expectSays(r, "Good.txt", "with the list open,")
        try expectSays(r, "Unavailable", "with the list open,")
        r.observe("one never made")
        r.note("one never made: the tray says \(trayWindow(r)?.texts ?? []); Hotbar logged \(r.events(since: r.launchMark).filter { $0.event == "tray_promise_failed" }.compactMap(\.reason))")
        try press(r, "Hide files")
        try clearTray(r)

        guard try dropPromise(r, from: PromiseStandIn.center(of: .sameName), "two files under one name") else { return }
        try pause(2)
        r.observe("one name twice")
        r.note("one name twice: the tray says \(trayTexts(r, rowSize)); the app was asked for \(asked(["Same.txt"]))")
        r.check("app log: Hotbar is still running after two under one name", World.alive(r.targetPID))
        try hideWithShortcut(r)
        guard try dropPromise(r, from: PromiseStandIn.center(of: .three), "three more") else { return }
        try pause(2)
        r.check("app log: Hotbar is still running after the next drop", World.alive(r.targetPID))
        try press(r, "Show files")
        for name in ["Same.txt"] + three { try expectSays(r, name, "after the next drop,") }
        r.observe("after the next drop")
        try press(r, "Hide files")
        try clearTray(r)
    }
}

let trayPileCases: [Case] = [pile, list, card, promises]
