import AppKit

// MARK: The Dock icon's color

private let textEditID = "com.apple.TextEdit"

/// The top card, the icon's largest, in each color these cases use (IconColorway.palette).
private let topCards: [(name: String, card: Int)] = [
    ("original", 0xFFC94D), ("frost", 0xD7ECFF), ("tide", 0x5CD6FF), ("fern", 0xD4F27A), ("ember", 0xFFA27A),
]

extension Run {
    /// The color the Dock draws Hotbar's icon in, from pixels in the middle of its tile. Nil when no card's color stands out.
    private func readDockIcon(_ frame: CGRect) -> String? {
        let middle = frame.insetBy(dx: frame.width * 0.2, dy: frame.height * 0.2)
        let file = URL(fileURLWithPath: s.out).appending(path: "dock-icon.png")
        guard let counts = (Shots.grab(frame) ?? Shots.capture(frame, to: file))?.counts(of: topCards.map(\.card), in: middle),
              let best = counts.indices.max(by: { counts[$0] < counts[$1] }), counts[best] >= 12 else { return nil }
        return topCards[best].name
    }

    var dockIconColor: String? { World.dockItem(s.appURL).flatMap { readDockIcon($0.frame) } }

    /// Every color the app gave the icon since m.
    func dockIconsSet(since m: Int) -> [String] { events(since: m).filter { $0.event == "dock_icon" }.map { $0.reason ?? "?" } }

    /// The app set the icon to this color and to nothing else since m, and the Dock draws it.
    func expectDockIcon(_ color: String, since m: Int, _ when: String) throws {
        guard !dry else { return check("app log: \(when), the Dock icon turns \(color)", nil) }
        _ = try next("dock_icon", since: m) { $0.reason == color }
        try pause(0.6)
        check("app log: \(when), the Dock icon turns \(color), with no other color on the way", dockIconsSet(since: m) == [color], "set \(dockIconsSet(since: m))")
        let drawn = try waitUntil(1) { dockIconColor == color }
        check("pixels: \(when), the Dock draws \(color)", drawn, "the Dock draws \(dockIconColor ?? "no color of Hotbar's")")
    }

    /// The app left the icon alone since m.
    func expectDockIconKept(_ color: String, since m: Int, _ when: String) throws {
        check("app log: \(when), the Dock icon isn't set", try none("dock_icon", since: m, for: 0.7), "set \(dockIconsSet(since: m))")
        check("pixels: \(when), the Dock still draws \(color)", dry ? nil : dockIconColor == color, "the Dock draws \(dockIconColor ?? "no color of Hotbar's")")
    }

    /// Magnifies the icon under the pointer for a picture of it. The shelf must be closed, since it covers magnified icons.
    fileprivate func pictureDockIcon(_ name: String) throws {
        guard !dry, screenshots, let icon = World.dockItem(s.appURL)?.frame else { return }
        let settings = Settings.read()
        var magnified = settings
        magnified.magnification = true
        Settings.apply(magnified)
        defer { Settings.apply(settings) }
        try pause(0.5)
        try input.move(to: CGPoint(x: icon.midX, y: icon.midY), duration: 0.2)
        try pause(0.8)
        let large = World.dockItem(s.appURL)?.frame ?? icon
        let file = URL(fileURLWithPath: s.out).appending(path: "screens/\(caseID)_dock-\(name).png")
        if Shots.capture(large.insetBy(dx: -12, dy: -12), to: file) != nil {
            record("screenshot", ["label": "dock icon \(name)", "frame": rect(large), "files": [file.path]])
        }
        try input.move(to: CGPoint(x: icon.midX, y: icon.minY - 300), duration: 0.1)
        try pause(0.5)
    }

    /// Wheel notches 0.12 s apart, with the Dock icon read as fast as the screen can be from the first notch until 1.2 s
    /// after the last. The Dock must go straight from one color to the other, never blank and never a page's on the way.
    fileprivate func scrollQuickly(_ e: StateEvent?, _ notches: Int, pages: [String], from old: String, to new: String) throws {
        let m = mark()
        let what = "\(abs(notches)) quick notches to \(pages.last ?? "?")"
        guard !dry, let icon = World.dockItem(s.appURL)?.frame else { return check("pixels: \(what)", nil, "no Dock item") }
        var seen: [(color: String, from: Double)] = [], reads = 0
        let start = nowNs()
        func read(for seconds: Double) {
            let until = nowNs() + UInt64(seconds * 1e9)
            repeat {
                let color = readDockIcon(icon) ?? "blank"
                reads += 1
                if seen.last?.color != color { seen.append((color, Double(nowNs() - start) / 1e9)) }
            } while nowNs() < until
        }
        for n in 0..<abs(notches) {
            if n == 0 { try wheel(e, notches.signum()) } else { try input.wheel(notches.signum(), interval: 0) }
            read(for: n == abs(notches) - 1 ? 1.2 : 0.12)
        }
        let turned = events(since: m).filter { $0.event == "page" }
        check("app log: \(what) turn every page", turned.compactMap(\.page) == pages, "\(turned.map(\.summary))")
        check("app log: \(what) set the Dock icon once, to \(new)", dockIconsSet(since: m) == [new], "set \(dockIconsSet(since: m))")
        let period = Double(nowNs() - start) / 1e6 / Double(reads)
        check("pixels: over \(what) the Dock goes from \(old) straight to \(new)", seen.map(\.color) == [old, new],
              seen.map { "\($0.color) at \(String(format: "%.2f", $0.from)) s" }.joined(separator: ", ") + String(format: "; %d reads, one every %.0f ms", reads, period))
        if let last = turned.last, let set = events(since: m).first(where: { $0.event == "dock_icon" }) {
            note(String(format: "%@: the icon was set %.0f ms after the last page turned.", what, Double(set.tNs - last.tNs) / 1e6))
        }
    }
}

private let followsPage = Case("H8", "dock-icon", "The Dock icon takes a page's color once the page rests: a quick scroll sets it once, it stays with the shelf closed and a Dock click opens that page, a page with no color takes General's, a Companion Page counts, and quitting puts the app's own icon back", blocked: { r in
    r.isStandIn ? "the stand-in has no colors" : Shots.allowed ? nil : "screen capture is not granted to this process, and H8 reads the icon from pixels"
}) { r in
    let pages = Fixture.colored(Fixture.pages(5), ["tide", "fern", "ember", nil, "original"])
    try r.keptInDock { try r.restoringFixture {
        try r.relaunch("H8") { try Fixture.write(pages, to: $0, settings: ["icon": "frost", "companionPages": [textEditID: pages[2].id]]) }
        try r.expectDockIcon("tide", since: r.launchMark, "at launch")
        try r.pictureDockIcon("tide")

        var m = r.mark()
        try r.pageShortcut(2)
        try r.expectShow("page_shortcut", since: m)
        try r.expectDockIcon("fern", since: m, "opened by Second's shortcut")
        r.observe("fern page")
        m = r.mark()
        try r.esc()
        try r.expectHide("esc", since: m)
        try r.expectDockIconKept("fern", since: m, "with the shelf closed")
        try r.pictureDockIcon("fern")
        m = r.mark()
        _ = try r.clickDock()
        let e = try r.expectShow("dock", since: m)
        r.check("app log: a Dock click opens the page the icon shows", e?.page == pages[1].id, e?.summary ?? "no show")
        try r.expectDockIconKept("fern", since: m, "opened with a Dock click")

        try r.scrollQuickly(e, -3, pages: pages[2...4].map(\.id), from: "fern", to: "original")
        r.observe("original page")
        try r.scrollQuickly(e, 4, pages: pages[0...3].reversed().map(\.id), from: "original", to: "tide")

        m = r.mark()
        try r.pageShortcut(4)
        try r.expectDockIcon("frost", since: m, "on a page with no color, General's")
        r.observe("page with no color")
        m = r.mark()
        try r.pageShortcut(4)
        try r.expectHide("same_trigger", since: m)
        try r.pictureDockIcon("frost")

        try r.clickTextEdit(avoiding: nil)
        try r.expectFront(textEditID, "TextEdit in front")
        m = r.mark()
        try r.shortcut()
        let companion = try r.expectShow("hotkey", since: m)
        r.check("app log: TextEdit's Companion Page opens", companion?.page == pages[2].id, companion?.summary ?? "no show")
        try r.expectDockIcon("ember", since: m, "on a Companion Page")
        r.observe("ember page")
        try r.close()
        try r.pictureDockIcon("ember")

        m = r.mark()
        try r.pageShortcut(5)
        try r.expectDockIcon("original", since: m, "on a page set to Original")
        m = r.mark()
        try r.pageShortcut(5)
        try r.expectHide("same_trigger", since: m)
        try r.pictureDockIcon("original")

        try r.pageShortcut(2)
        try r.expectDockIcon("fern", since: m, "before quitting")
        guard !r.dry else { return }
        let pid = r.targetPID
        NSRunningApplication(processIdentifier: pid)?.terminate()
        r.check("outside: Hotbar quits when asked", try waitUntil(5) { !World.alive(pid) }, "pid \(pid)")
        try pause(2)
        r.check("pixels: once Hotbar quits, its icon in the Dock is the app's own again", r.dockIconColor == "original",
                World.dockItem(r.s.appURL) == nil ? "the Dock has no Hotbar icon" : "the Dock draws \(r.dockIconColor ?? "no color of Hotbar's")")
        try r.pictureDockIcon("after-quitting")
    } }
}

let dockIconCases: [Case] = [followsPage]
