import AppKit

// Run only, not for main: what a long hold over a Dock icon does on this macOS, for TextEdit and for Hotbar.

private func dockView() -> [Win] { World.windows().filter { $0.owner == "Dock" && $0.layer == 18 } }

private func textEditDocument(_ r: Run) -> AXUIElement? {
    let app = AXUIElementCreateApplication(r.textPID)
    return (AX.get(app, kAXWindowsAttribute) as [AXUIElement]?)?.first { (AX.get($0, kAXTitleAttribute) as String?)?.hasPrefix("Tray sample") == true }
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
    try r.input.drag(to: CGPoint(x: icon.midX, y: icon.minY - 60), duration: 0.3)
    try r.input.hold(0.2)
    let start = nowNs()
    try r.input.drag(to: CGPoint(x: icon.midX - 4, y: icon.midY), duration: 0.01)
    try r.input.drag(to: CGPoint(x: icon.midX, y: icon.midY), duration: 0.01)
    if rest > 2 {
        try r.input.hold(rest - 1)
        r.observe("\(label) held")
    }
    try r.input.hold(max(0, rest - Double(nowNs() - start) / 1e9))
    d.viewWhileHeld = !dockView().isEmpty
    r.record("dock-windows", ["label": label, "windows": World.windows().filter { $0.owner == "Dock" }.map(\.json)])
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
            r.note("before any drag: \(dockView().count) Dock view windows")
            for name in ["TextEdit", "Hotbar"] {
                let isTextEdit = name == "TextEdit"
                let app = isTextEdit ? Lifecycle.textEdit : r.s.appURL
                // Closures, not local functions: those come out nonisolated and can't call the driver.
                let arrived: () -> Bool = { isTextEdit ? textEditDocument(r) != nil : trayTexts(r, rowSize).contains("Tray sample.txt") }
                let reset: () throws -> Void = {
                    if isTextEdit {
                        if let doc = textEditDocument(r), let close: AXUIElement = AX.get(doc, kAXCloseButtonAttribute) { _ = AX.press(close) }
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
                let long = try drop(r, file, on: app, rest: 3, "\(name) long", arrived: arrived)
                report("long hold", long)
                r.check("harness: \(name)'s long hold lasted 2.5 s or more", long.held >= 2.5, "\(long.held) s")
                try escape()
                try reset()
                let quick = try drop(r, file, on: app, rest: 0.3, "\(name) quick", arrived: arrived)
                report("quick drop straight after", quick)
                try escape()
                try reset()
            }
        }
    }
}

let dockProbeCases: [Case] = [longHold]
