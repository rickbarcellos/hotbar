import AppKit

private func preview() -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Preview").first
}

private func trial(_ r: Run, name: String, control: Bool, cancel: Bool = false, open: Bool = false, flip: Bool = false) throws {
    let pages = Fixture.pages()
    guard let image = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFklEQVR4nGPQ6FpDEmIY1TCqYfhqAACOaV4QRT91nQAAAABJRU5ErkJggg=="),
          let index = pages[0].items.firstIndex(where: { $0.path == "/System/Applications/Preview.app" }),
          let other = pages[0].items.firstIndex(where: { $0.path == Fixture.calculator }),
          preview() == nil else { throw DriveError.setup("The PNG needs Preview installed but closed, and Calculator installed") }
    let library = try r.relaunch("X1-\(name)", env: ["HOTBAR_PNG_PROBE": control ? "control" : "trial"]) { try Fixture.write(pages, to: $0) }
    let before = try Data(contentsOf: library)
    let dir = Store.dir.appending(path: "finder/X1-\(name)")
    let stem = "HotbarSample-X1-\(name)"
    var copy = FinderCopy(dir: dir, app: dir.appending(path: "\(stem).png"))
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try image.write(to: copy.app)
    defer { r.removeCopy(copy) }
    try r.showInFinder(&copy)
    let m = r.mark()
    try r.startFinderDrag(copy)
    if flip { try r.pageShortcut(2) } else { try r.shortcut() }
    guard let e = try r.expectShow(flip ? "page_shortcut" : "hotkey", since: m) else {
        r.input.releaseAll()
        throw DriveError.setup("No shelf during Finder drag")
    }
    r.check("\(name): shortcut opened the expected page", e.page == pages[flip ? 1 : 0].id)
    let dest = r.shelfIconPoint(index, e)
    let reject = r.shelfIconPoint(other, e)
    try r.require(.shelf, at: dest, "Preview tile")
    try r.require(.shelf, at: CGPoint(x: dest.x + 2, y: dest.y), "Preview release")
    try r.require(.shelf, at: reject, "Calculator tile")
    if flip {
        let dot = Shelf.dot(0, current: 1, of: pages.count, in: e.cg)
        try r.require(.shelf, at: dot, "first page dot")
        try r.input.drag(to: dot, duration: 0.1)
        try r.input.drag(to: CGPoint(x: dot.x + 1, y: dot.y), duration: 0)
        let turn = try r.next("page", since: m, timeout: 2) { $0.reason == "drag" }
        r.check("Dwell changed to the Preview page", turn?.page == pages[0].id)
    }
    try r.input.drag(to: dest, duration: open ? 0.15 : 0)
    if !open { try r.input.hold(0.35) }
    try r.input.drag(to: CGPoint(x: dest.x + 2, y: dest.y), duration: 0)
    try r.input.hold(0.35)
    if cancel {
        if r.last?.panelKey == true {
            try r.esc()
        } else {
            r.check("Key shelf available for Escape", false)
            try r.input.drag(to: reject, duration: 0)
        }
    } else if !open {
        try r.input.drag(to: reject, duration: 0.08)
        try r.input.hold(0.25)
    }
    let released = nowNs()
    try r.input.mouseUp()
    if open {
        var exactDocument = false
        let seen = try waitUntil(8) {
            guard let pid = preview()?.processIdentifier else { return false }
            let windows: [AXUIElement] = AX.get(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
            for window in windows {
                let doc: String = AX.get(window, kAXDocumentAttribute) ?? ""
                let title: String = AX.get(window, kAXTitleAttribute) ?? ""
                exactDocument = URL(string: doc)?.path == copy.app.path
                if exactDocument || title.contains(stem) { return true }
            }
            return false
        }
        r.check("Preview shows the generated document", seen, "exact URL: \(exactDocument), observed after \(Double(nowNs() - released) / 1e6) ms")
        try pause(0.5)
        if let app = preview() {
            app.terminate()
            _ = try waitUntil(5) { preview() == nil }
        }
    } else {
        try pause(0.6)
        r.check("\(name): no Preview or Calculator", preview() == nil && NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").isEmpty)
    }
    let samples = try FileManager.default.contentsOfDirectory(atPath: library.deletingLastPathComponent().path)
    r.check("\(name): drag callback samples", samples.contains { $0.hasPrefix("probe-") })
    r.check("\(name): no library edit or backup", before == r.libraryBytes && !samples.contains("library.backup.json"))
    r.check("\(name): PNG intact", (try? Data(contentsOf: copy.app)) == image)
    r.check("\(name): no app edit or bare launch", !r.events(since: m).contains { ["add", "move", "remove", "saved", "launch"].contains($0.event) })
}

let dropCases: [Case] = hostedCI && (ProcessInfo.processInfo.environment["CASES"] ?? "").split(separator: " ").contains("X1") ? [
    Case("X1", "probe", "Finder PNG control, refusal, cancellation and drop after a page turn") { r in
        guard !r.dry else { return }
        try r.restoringFixture {
            for i in 1...5 {
                try trial(r, name: "control\(i)", control: true)
                try trial(r, name: "trial\(i)", control: false)
            }
            try trial(r, name: "cancel", control: false, cancel: true)
            try trial(r, name: "direct", control: false, open: true)
            try trial(r, name: "open", control: false, open: true, flip: true)
        }
    }
] : []
