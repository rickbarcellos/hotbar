import AppKit

// Run only, not for main: what a long hold over a Dock icon does on this macOS, for TextEdit and for Hotbar, and a drop
// that pauses on the open shelf on its way to the Dock icon.

private func dockView() -> [Win] { World.windows().filter { $0.owner == "Dock" && $0.layer == 18 } }

private func textEditTitles(_ r: Run) -> [String] {
    let app = AXUIElementCreateApplication(r.textPID)
    return (AX.get(app, kAXWindowsAttribute) as [AXUIElement]?)?.compactMap { AX.get($0, kAXTitleAttribute) as String? } ?? []
}

private func closeTextEditCopy(_ r: Run) {
    let app = AXUIElementCreateApplication(r.textPID)
    for window in (AX.get(app, kAXWindowsAttribute) as [AXUIElement]?) ?? [] where (AX.get(window, kAXTitleAttribute) as String?)?.hasPrefix("Plain sample") == true {
        if let close: AXUIElement = AX.get(window, kAXCloseButtonAttribute) { _ = AX.press(close) }
    }
}

private struct Dropped {
    var held = 0.0
    var viewWhileHeld = false
    var viewAfter = false
    var arrived = false
}

private func drop(_ r: Run, _ file: FinderCopy, on app: URL, rest: Double, _ label: String, arrived: () -> Bool) throws -> Dropped {
    var d = Dropped()
    try r.startFinderDrag(file)
    guard let icon = World.dockItem(app)?.frame else { throw DriveError.setup("no Dock item for \(app.lastPathComponent)") }
    try r.input.drag(to: CGPoint(x: icon.midX, y: icon.minY - 12), duration: 0.3)
    let start = nowNs()
    try r.input.drag(to: CGPoint(x: icon.midX, y: icon.midY), duration: 0.03)
    if rest > 2 {
        try r.input.hold(rest - 1)
        r.observe("\(label) held")
    }
    try r.input.hold(max(0, rest - Double(nowNs() - start) / 1e9))
    d.viewWhileHeld = !dockView().isEmpty
    try r.input.mouseUp()
    d.held = Double(nowNs() - start) / 1e9
    d.arrived = try waitUntil(3, arrived)
    d.viewAfter = !dockView().isEmpty
    r.observe("\(label) released")
    return d
}

private let longHold = Case("T19", "file-tray", "Probe: a long hold over TextEdit's and Hotbar's Dock icons, Esc, then a quick drop", blocked: needsHotbar) { r in
    guard !r.dry else { return }
    try onSmallShelf(r, stayOpen: "standard") {
        try withClearSample(r) { file, _ in
            // A file with no attributes of its own for TextEdit, so nothing but the Dock is in question.
            let plain = FinderCopy(dir: file.dir, app: file.dir.appending(path: "Plain sample.txt"), window: file.window)
            try Data("A plain file for hotbar-drive.\n".utf8).write(to: plain.app)
            try pause(1)
            r.note("before any drag: \(dockView().count) Dock view windows")
            for name in ["TextEdit", "Hotbar"] {
                let isTextEdit = name == "TextEdit"
                let app = isTextEdit ? Lifecycle.textEdit : r.s.appURL
                let item = isTextEdit ? plain : file
                // Closures, not local functions: those come out nonisolated and can't call the driver.
                let arrived: () -> Bool = {
                    isTextEdit ? textEditTitles(r).contains { $0.hasPrefix("Plain sample") } : trayTexts(r, rowSize).contains("Tray sample.txt")
                }
                let reset: () throws -> Void = {
                    if isTextEdit {
                        r.note("TextEdit's windows: \(textEditTitles(r))")
                        closeTextEditCopy(r)
                    } else if tray(r, rowSize) != nil {
                        try clearTray(r)
                    } else {
                        try hideWithShortcut(r)
                    }
                    try pause(0.8)
                }
                let escape: () throws -> Void = {
                    guard !dockView().isEmpty else { return }
                    try r.input.press("esc")
                    try pause(1)
                    r.note("\(name): after Esc the view is \(dockView().isEmpty ? "closed" : "still up")")
                    r.observe("\(name) after Esc")
                }
                let report: (String, Dropped) -> Void = { kind, d in
                    r.note("\(name), \(kind), \(String(format: "%.2f", d.held)) s on the icon: view while held \(d.viewWhileHeld), view after release \(d.viewAfter), drop arrived \(d.arrived)")
                }
                let quickFirst = try drop(r, item, on: app, rest: 0.3, "\(name) quick", arrived: arrived)
                report("quick drop", quickFirst)
                try escape()
                try reset()
                let long = try drop(r, item, on: app, rest: 3, "\(name) long", arrived: arrived)
                report("long hold", long)
                r.check("harness: \(name)'s long hold lasted 2.5 s or more", long.held >= 2.5, "\(long.held) s")
                try escape()
                try reset()
                let quick = try drop(r, item, on: app, rest: 0.3, "\(name) quick after", arrived: arrived)
                report("quick drop straight after", quick)
                try escape()
                try reset()
            }
            guard let e = try show(r) else { return }
            try r.startFinderDrag(file)
            try r.input.drag(to: r.shelfIconPoint(3, e), duration: 0.3)
            try r.input.hold(0.6)
            r.note("paused on the open shelf: tray \(tray(r, rowSize) != nil ? "open" : "not open")")
            r.observe("paused on the shelf")
            let held = try glideOntoDockIcon(r, r.s.appURL, rest: 0.3)
            let arrived = try waitUntil(3) { trayTexts(r, rowSize).contains("Tray sample.txt") }
            r.note("after pausing on the open shelf, \(String(format: "%.2f", held)) s on the icon: drop arrived \(arrived)")
            r.observe("after the paused drop")
            if tray(r, rowSize) != nil { try clearTray(r) } else { try hideWithShortcut(r) }
        }
    }
}

let dockProbeCases: [Case] = [longHold]
