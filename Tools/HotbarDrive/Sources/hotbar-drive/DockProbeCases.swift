import AppKit

// Run only, not for main: how often a quick drop on a Dock icon arrives, by hold length and by where Hotbar's shelf is.

private enum ProbeShelf: String {
    case open = "shelf already open", midDrag = "shelf opened mid-drag", closed = "shelf closed"
}

private struct ProbeRow {
    let hotbar: Bool
    let shelf: ProbeShelf
    var name: String { "\(hotbar ? "Hotbar" : "TextEdit"), \(shelf.rawValue)" }
}

private let rows = [ProbeRow(hotbar: true, shelf: .open), ProbeRow(hotbar: true, shelf: .midDrag), ProbeRow(hotbar: true, shelf: .closed),
                    ProbeRow(hotbar: false, shelf: .open), ProbeRow(hotbar: false, shelf: .midDrag)]
private let holds = [0.3, 0.5, 0.8]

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

/// Mean luma of a Dock icon's square as it is on screen now. The Dock darkens an icon that would take what's held over it.
private func dockLuma(_ area: CGRect) -> Double? {
    guard let pixels = Shots.grab(area) else { return nil }
    var values: [Double] = []
    for y in stride(from: area.minY + 4, to: area.maxY - 3, by: 4) {
        for x in stride(from: area.minX + 4, to: area.maxX - 3, by: 4) { values.append(pixels.luma(at: CGPoint(x: x, y: y))) }
    }
    values = values.filter { $0 >= 0 }
    return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
}

private func inTray(_ r: Run, _ name: String) -> Bool { trayTexts(r, rowSize).contains(name) || trayTexts(r, cardSize).contains(name) }

/// One drop, from the press in Finder to the answer. Returns whether it arrived.
private func attempt(_ r: Run, _ row: ProbeRow, rest: Double, _ item: FinderCopy, label: String) throws -> Bool {
    let app = row.hotbar ? r.s.appURL : Lifecycle.textEdit
    if row.shelf == .open { _ = try show(r) }
    try r.startFinderDrag(item)
    if row.shelf == .midDrag { _ = try show(r) }
    guard let icon = World.dockItem(app)?.frame else { throw DriveError.setup("no Dock item for \(app.lastPathComponent)") }
    let centre = CGPoint(x: icon.midX, y: icon.midY)
    let resting = dockLuma(icon)
    let mark = r.mark()
    try r.input.drag(to: CGPoint(x: icon.midX, y: icon.minY - 12), duration: 0.3)
    let arrivedOnIcon = nowNs()
    try r.input.drag(to: centre, duration: 0.03)
    var side: CGFloat = 3
    // A hand doesn't stop dead: the pointer keeps moving a little until the button comes up.
    while Double(nowNs() - arrivedOnIcon) / 1e9 < rest - 0.03 {
        try r.input.drag(to: CGPoint(x: centre.x + side, y: centre.y), duration: 0.01)
        side = -side
        try r.input.hold(0.02)
    }
    let lumaHeld = dockLuma(icon)
    let release = Input.pointer()
    let shelfOpen = r.last?.panelVisible == true
    let under = World.windows().filter { $0.bounds.contains(release) && $0.alpha > 0.01 }.map(\.json)
    try r.input.mouseUp()
    let time = Double(nowNs() - arrivedOnIcon) / 1e9
    let name = item.app.lastPathComponent
    let arrived = try waitUntil(3) {
        row.hotbar ? inTray(r, name) : textEditTitles(r).contains { $0.hasPrefix("Plain sample") }
    }
    r.record("attempt", ["label": label, "row": row.name, "rest": rest, "held": time, "arrived": arrived, "shelf_open": shelfOpen,
                         "luma_resting": resting ?? -1, "luma_held": lumaHeld ?? -1, "icon": rect(icon), "release": point(release)])
    if !arrived {
        r.record("miss", ["label": label, "row": row.name, "rest": rest, "windows_at_release": under,
                          "hotbar_windows": World.windows(pid: r.targetPID).map(\.json),
                          "icon_now": rect(World.dockItem(app)?.frame ?? .zero), "events": r.events(since: mark).map(\.summary)])
        _ = Shots.take(URL(fileURLWithPath: r.s.out).appending(path: "screens/T19_miss_\(label)"), wait: true)
        if row.hotbar {
            // A file that arrived but wasn't shown would be in the tray when the shelf opens again.
            try hideWithShortcut(r)
            _ = try show(r)
            let later = try waitUntil(2) { inTray(r, name) }
            r.note("\(label) missed; in the tray when the shelf was opened again: \(later)")
        }
    }
    if row.hotbar {
        if tray(r, rowSize) != nil || tray(r, cardSize) != nil { try clearTray(r) } else { try hideWithShortcut(r) }
    } else {
        closeTextEditCopy(r)
        try pause(0.3)
        try hideWithShortcut(r)
    }
    try pause(0.3)
    return arrived
}

private let repeated = Case("T19", "file-tray", "Probe: quick drops on Hotbar's and TextEdit's Dock icons, repeated", blocked: needsHotbar) { r in
    guard !r.dry else { return }
    try onSmallShelf(r, stayOpen: "standard") {
        try withClearSample(r) { file, _ in
            let plain = FinderCopy(dir: file.dir, app: file.dir.appending(path: "Plain sample.txt"), window: file.window)
            try Data("A plain file for hotbar-drive.\n".utf8).write(to: plain.app)
            try pause(1)
            var tried: [String: Int] = [:], got: [String: Int] = [:], errors = 0
            let start = Date()
            for round in 1...10 {
                if Date().timeIntervalSince(start) > 30 * 60 {
                    r.note("stopped before round \(round) for time")
                    break
                }
                for (h, rest) in holds.enumerated() {
                    for (i, row) in rows.enumerated() {
                        let key = "\(row.name), \(rest) s"
                        do {
                            let arrived = try attempt(r, row, rest: rest, row.hotbar ? file : plain, label: "r\(round)h\(h)row\(i)")
                            tried[key, default: 0] += 1
                            if arrived { got[key, default: 0] += 1 }
                        } catch let error as DriveError {
                            if case .human = error { throw error }
                            errors += 1
                            r.note("round \(round), \(key): \(error.description)")
                            r.cancelDrag()
                            try pause(1)
                            closeTextEditCopy(r)
                            try? hideWithShortcut(r)
                        }
                    }
                }
                for key in tried.keys.sorted() { r.record("tally", ["round": round, "row": key, "arrived": got[key] ?? 0, "tried": tried[key] ?? 0]) }
            }
            for key in tried.keys.sorted() { r.note("TALLY \(key): \(got[key] ?? 0) of \(tried[key] ?? 0)") }
            r.note("attempts lost to a driver error: \(errors)")
            r.check("harness: every row was tried", tried.count == rows.count * holds.count, "\(tried)")
        }
    }
}

let dockProbeCases: [Case] = [repeated]
