import AppKit
import CryptoKit

// MARK: The tray hands over the original, and Finder makes the copy

private let finderID = "com.apple.finder"
private let hosted = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private func hostedOnly(_ r: Run) -> String? { hosted ? needsHotbar(r) : "makes test files outside hotbar-drive's own folder, so only on the hosted Mac" }

/// What a case drags: a name and how to make it.
private struct Sample {
    let name: String
    let make: (URL) throws -> Void

    static let file = Sample(name: "Report.txt") { try Data("A synthetic report for hotbar-drive.\n".utf8).write(to: $0) }
    static let folder = Sample(name: "Project") { root in
        let inner = root.appending(path: "Inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data("One.\n".utf8).write(to: root.appending(path: "One.txt"))
        try Data("Two.\n".utf8).write(to: inner.appending(path: "Two.txt"))
        guard chmod(inner.appending(path: "Two.txt").path, 0o755) == 0 else { throw DriveError.setup("chmod failed") }
    }
    static let large = Sample(name: "Large.bin") { url in
        let made = shell("/bin/dd", ["if=/dev/urandom", "of=\(url.path)", "bs=1m", "count=1024"])
        guard made.status == 0 else { throw DriveError.setup("no 1 GB file: \(made.out)") }
    }
}

/// Every item in a tree by its path from the root, with its contents. With identity, also what a move or a rewrite would
/// change: the file number, the permissions and the time of the last change to its contents.
private func survey(_ root: URL, identity: Bool) -> [String] {
    let inner = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
    return ([root] + inner).filter { $0.lastPathComponent != ".DS_Store" }.map { url in
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return "missing" }
        let isFile = info.st_mode & S_IFMT == S_IFREG, relative = url == root ? "" : String(url.path.dropFirst(root.path.count))
        let contents = isFile ? hash(url) : "folder"
        return identity ? "\(relative) \(info.st_ino) \(info.st_mode) \(info.st_flags) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec) \(contents)" : "\(relative) \(contents)"
    }.sorted()
}

private func hash(_ url: URL) -> String {
    guard let file = try? FileHandle(forReadingFrom: url) else { return "unreadable" }
    defer { try? file.close() }
    var digest = SHA256(), size = 0
    while let block = try? file.read(upToCount: 1 << 22), !block.isEmpty {
        digest.update(data: block)
        size += block.count
    }
    return "\(size) \(digest.finalize().prefix(8).map { String(format: "%02x", $0) }.joined())"
}

/// A folder in its own Finder window with the sample and an empty folder Out.
private struct Place {
    var item: FinderCopy
    var out: FinderCopy

    init(_ r: Run, _ dir: URL, _ sample: Sample, second: Bool = false) throws {
        item = FinderCopy(dir: dir, app: dir.appending(path: sample.name))
        out = FinderCopy(dir: dir, app: dir.appending(path: "Out"))
        if !r.dry {
            try FileManager.default.createDirectory(at: out.app, withIntermediateDirectories: true)
            try sample.make(item.app)
        }
        try r.showInFinder(&item, second: second)
        out.window = item.window
    }

    func close(_ r: Run, deleting: Bool = true) {
        guard !r.dry else { return }
        if deleting { return r.removeCopy(item) }
        if let w = item.window, let close: AXUIElement = AX.get(w, kAXCloseButtonAttribute) { AX.press(close) }
    }

    var received: [String] { (try? FileManager.default.contentsOfDirectory(atPath: out.app.path))?.filter { $0 != ".DS_Store" }.sorted() ?? [] }

    func emptyOut() {
        for name in received { try? FileManager.default.removeItem(at: out.app.appending(path: name)) }
    }
}

private func scratch(_ r: Run, _ label: String, in parent: URL = Store.dir.appending(path: "finder")) -> URL {
    parent.appending(path: "\(r.caseID)-\(label)")
}

/// One straight drag from Finder into the tray, on a shelf that stays open.
private func park(_ r: Run, _ item: FinderCopy) throws {
    let name = item.app.lastPathComponent
    let open = r.last?.panelVisible == true ? r.openState(since: r.launchMark) : try show(r)
    try r.startFinderDrag(item)
    guard let open else { return }
    try r.input.drag(to: r.shelfIconPoint(3, open), duration: 0.15)
    guard try waitUntil(2, { tray(r, rowSize) != nil }), let row = tray(r, rowSize)?.bounds else {
        try r.input.mouseUp()
        throw DriveError.setup("the tray never opened for \(name)")
    }
    let slot = CGPoint(x: row.midX, y: row.midY)
    try r.input.drag(to: slot, duration: 0.1)
    try r.input.hold(0.3)
    try r.require(.shelf, at: slot, "letting go")
    try r.input.mouseUp()
    try expectHeld(r, rowSize, "after a drop of \(name),", name: name)
}

/// Drags the held item onto a folder in Finder and lets go, with modifiers held from before it gets there.
private func dropOut(_ r: Run, _ name: String, on out: FinderCopy, holding keys: [String] = []) throws {
    guard !r.dry else { return }
    let target = try r.finderItem(out)
    try dragOut(r, to: CGPoint(x: target.x, y: target.y + 90), name: name)
    try r.input.holding(keys) {
        try r.input.drag(to: target, duration: 0.15)
        try r.input.hold(0.4)
        try r.require(.finder, at: target, "letting go")
        try r.input.mouseUp()
        try pause(0.3)
    }
}

/// Finder's copy has the original's contents, and the original is the same file as before, where it was.
private func expectCopy(_ r: Run, _ what: String, of item: FinderCopy, before: [String], at copy: URL, timeout: Double = 15) throws {
    guard !r.dry else { return }
    let want = survey(item.app, identity: false), start = nowNs()
    let copied = try waitUntil(timeout) { survey(copy, identity: false) == want }
    r.check("outside: \(what), Finder makes a whole copy", copied, "after \((nowNs() - start) / 1_000_000) ms; want \(want), got \(survey(copy, identity: false))")
    expectUntouched(r, what, item, before)
}

private func expectUntouched(_ r: Run, _ what: String, _ item: FinderCopy, _ before: [String]) {
    guard !r.dry else { return }
    let after = survey(item.app, identity: true)
    r.check("outside: \(what), the original is the same one, unchanged", !before.isEmpty && !before.contains("missing") && after == before, after == before ? "" : "before \(before), after \(after)")
}

/// Clicks one answer to Finder's question about a name that's already there.
private func answer(_ r: Run, _ button: String) throws {
    guard !r.dry, let pid = NSRunningApplication.runningApplications(withBundleIdentifier: finderID).first?.processIdentifier else { return }
    let finder = AXUIElementCreateApplication(pid)
    func windows() -> [AXUIElement] { AX.get(finder, kAXWindowsAttribute) ?? [] }
    var hit: AXUIElement?
    let asked = try waitUntil(8) {
        hit = windows().lazy.compactMap { AX.find($0, depth: 8) { AX.role($0) == kAXButtonRole && AX.label($0) == button } }.first
        return hit != nil
    }
    r.observe("Finder asks, \(button)")
    r.check("outside: Finder asks about the name that's already there, with \(button)", asked, asked ? "" : "\(windows().map { json(AX.dump($0, depth: 4)).prefix(900) })")
    guard let hit, let frame = AX.frame(hit) else { return }
    try r.click(CGPoint(x: frame.midX, y: frame.midY), on: .finder)
    try pause(0.8)
}

private let finderCopies = Case("T9", "file-tray", "Finder copies the original of a file and a folder and asks about a name that's already there; the original stays the same one, also with Command, Option or both held, after Esc and on a Dock folder", blocked: hostedOnly) { r in
    try onSmallShelf(r, stayOpen: "untilClicked") {
        let folder = try Place(r, scratch(r, "folder"), .folder)
        do {
            defer { folder.close(r) }
            let name = Sample.folder.name, before = survey(folder.item.app, identity: true)
            for keys in [[], ["cmd"]] {
                try park(r, folder.item)
                try dropOut(r, name, on: folder.out, holding: keys)
                try expectCopy(r, "a folder\(keys.isEmpty ? "" : " with Command held")", of: folder.item, before: before, at: folder.out.app.appending(path: name))
                try expectGone(r, "after the folder drop")
                folder.emptyOut()
            }
        }

        let place = try Place(r, scratch(r, "file"), .file)
        defer { place.close(r) }
        let name = Sample.file.name, before = survey(place.item.app, identity: true), copy = place.out.app.appending(path: name)

        try park(r, place.item)
        for keys in [[], ["cmd"]] where !r.dry {
            try r.input.holding(keys) {
                let target = try r.finderItem(place.out)
                try dragOut(r, to: target, name: name)
                try r.input.press("esc")
                try pause(0.3)
                try r.input.mouseUp()
                try pause(0.8)
            }
            r.check("outside: Esc\(keys.isEmpty ? "" : " with Command held") copies nothing", place.received.isEmpty, "\(place.received)")
            expectUntouched(r, "after Esc", place.item, before)
            try expectHeld(r, rowSize, "after Esc", name: name)
        }
        try dropOut(r, name, on: place.out)
        try expectCopy(r, "a file", of: place.item, before: before, at: copy)
        try expectGone(r, "after the file drop")

        let old = Data("Already here.\n".utf8)
        for (button, want) in [("Stop", [name]), ("Keep Both", [name, "Report 2.txt"]), ("Replace", [name])] where !r.dry {
            place.emptyOut()
            try old.write(to: copy)
            try park(r, place.item)
            try dropOut(r, name, on: place.out)
            try answer(r, button)
            _ = try waitUntil(5) { place.received == want.sorted() }
            r.check("outside: \(button) leaves \(want)", place.received == want.sorted(), "\(place.received)")
            r.check("outside: \(button) \(button == "Replace" ? "replaces" : "keeps") the file that was there", (try? Data(contentsOf: copy)) == (button == "Replace" ? try? Data(contentsOf: place.item.app) : old))
            expectUntouched(r, "after \(button)", place.item, before)
            r.note("\(button): the tray says \(trayTexts(r, rowSize))")
            if tray(r, rowSize) != nil { try clearTray(r) }
        }

        for keys in [["cmd"], ["opt"], ["cmd", "opt"]] where !r.dry {
            place.emptyOut()
            try park(r, place.item)
            try dropOut(r, name, on: place.out, holding: keys)
            try expectCopy(r, "with \(keys.joined(separator: " and ")) held", of: place.item, before: before, at: copy)
            if tray(r, rowSize) != nil { try clearTray(r) }
        }

        guard !r.dry, let downloads = World.dock()?.items.first(where: { $0.title == "Downloads" }) else { return r.note("no Downloads in the Dock") }
        let landed = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Downloads/\(name)")
        try? FileManager.default.removeItem(at: landed)
        try park(r, place.item)
        try dragOut(r, to: CGPoint(x: downloads.frame.midX, y: downloads.frame.midY), name: name)
        try r.input.mouseUp()
        try pause(2)
        expectUntouched(r, "after a drop on the Dock's Downloads", place.item, before)
        r.note("Dock's Downloads: \(FileManager.default.fileExists(atPath: landed.path) ? "got a copy" : "got nothing"); the tray says \(trayTexts(r, rowSize))")
        try? FileManager.default.removeItem(at: landed)
    }
}

/// Mounts a disk image as a double-click would, and ejects it whatever body does.
private func withDisk(_ r: Run, _ name: String, _ create: [String], _ body: (URL) throws -> Void) throws {
    guard !r.dry else { return }
    let image = Store.dir.appending(path: "finder/\(r.caseID)-\(name).\(create.contains("SPARSE") ? "sparseimage" : "dmg")"), volume = URL(fileURLWithPath: "/Volumes/\(name)", isDirectory: true)
    try? FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: image)
    let made = shell("/usr/bin/hdiutil", ["create", "-volname", name] + create + [image.path])
    guard made.status == 0 else { throw DriveError.setup("hdiutil create: \(made.out)") }
    let mounted = shell("/usr/bin/hdiutil", ["attach", "-noautoopen", image.path])
    guard mounted.status == 0, FileManager.default.fileExists(atPath: volume.path) else { throw DriveError.setup("hdiutil attach: \(mounted.out)") }
    defer {
        let ejected = shell("/usr/bin/hdiutil", ["detach", "-force", volume.path])
        r.record("disk-ejected", ["name": name, "status": Int(ejected.status)])
        try? FileManager.default.removeItem(at: image)
    }
    try body(volume)
}

private let disks = Case("T10", "file-tray", "A 1 GB file, and a disk image as source and destination, also read-only and with Command held, which moves a file between disks in Finder: whole copies, and the originals stay", blocked: hostedOnly) { r in
    guard !r.dry else { return }
    try onSmallShelf(r, stayOpen: "untilClicked") {
        let here = try Place(r, scratch(r, "large"), .large)
        defer { here.close(r) }
        let before = survey(here.item.app, identity: true), memory = Idle.footprint(r.targetPID)
        try withDisk(r, "Tray disk", ["-size", "3g", "-fs", "APFS", "-type", "SPARSE"]) { volume in
            for keys in [[], ["cmd"]] {
                let there = try Place(r, volume, .folder, second: true)
                defer { there.close(r, deleting: false) }
                let name = Sample.large.name, held = keys.isEmpty ? "" : " with Command held"
                for (place, where_) in [(here, "beside it"), (there, "on a disk image")] {
                    try park(r, here.item)
                    let m = r.mark()
                    try dropOut(r, name, on: place.out, holding: keys)
                    try expectGone(r, "after 1 GB dropped \(where_)")
                    try expectCopy(r, "1 GB \(where_)\(held)", of: here.item, before: before, at: place.out.app.appending(path: name), timeout: 120)
                    r.note("1 GB \(where_)\(held): \(saw(r, m))")
                    place.emptyOut()
                }

                let folder = there.item, folderBefore = survey(folder.app, identity: true)
                try park(r, folder)
                try dropOut(r, folder.app.lastPathComponent, on: here.out, holding: keys)
                try expectCopy(r, "a folder from a disk image\(held)", of: folder, before: folderBefore, at: here.out.app.appending(path: folder.app.lastPathComponent))
                here.emptyOut()
                r.observe("disk image\(held)")
            }
        }
        r.note("Hotbar's memory: \(memory) MB before the 1 GB file, \(Idle.footprint(r.targetPID)) MB after")

        let contents = scratch(r, "contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: contents) }
        try Sample.file.make(contents.appending(path: Sample.file.name))
        try withDisk(r, "Read-only disk", ["-srcfolder", contents.path, "-format", "UDZO"]) { volume in
            var item = FinderCopy(dir: volume, app: volume.appending(path: Sample.file.name))
            try r.showInFinder(&item, second: true)
            let fileBefore = survey(item.app, identity: true)
            for keys in [[], ["cmd"]] {
                try park(r, item)
                try dropOut(r, Sample.file.name, on: here.out, holding: keys)
                try expectCopy(r, "a file from a read-only disk image\(keys.isEmpty ? "" : " with Command held")", of: item, before: fileBefore, at: here.out.app.appending(path: Sample.file.name))
                here.emptyOut()
            }
            if let w = item.window, let close: AXUIElement = AX.get(w, kAXCloseButtonAttribute) { AX.press(close) }
        }
    }
}

/// What the privacy system wrote about Hotbar since a moment: which services came up, and whether a question was shown.
private func privacyLog(_ r: Run, since: Date) -> (lines: [String], all: Int) {
    let format = DateFormatter()
    format.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let out = shell("/usr/bin/log", ["show", "--start", format.string(from: since), "--info", "--debug", "--style", "compact", "--predicate", "subsystem == \"com.apple.TCC\""]).out
    let all = out.split(separator: "\n").map(String.init)
    return (all.filter { $0.contains(r.s.bundleID) || $0.contains("[\(r.targetPID)]") || $0.contains("pid=\(r.targetPID)") }, all.count)
}

private let privacy = Case("T11", "file-tray", "Files in Desktop, Documents, Downloads, another app's folder and a disk image go through the tray into Finder and into TextEdit, a sandboxed app, with no question from macOS", blocked: hostedOnly) { r in
    guard !r.dry else { return }
    let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true), picture = Sample(name: "Picture.png") { url in
        let image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation.flatMap(NSBitmapImageRep.init)
        try image?.representation(using: .png, properties: [:])?.write(to: url)
    }
    let start = Date()
    try onSmallShelf(r, stayOpen: "untilClicked") {
        @MainActor func through(_ what: String, _ dir: URL) throws {
            let source = try Place(r, dir, picture)
            defer { source.close(r, deleting: !dir.path.hasPrefix("/Volumes/")) }
            let before = survey(source.item.app, identity: true)
            try park(r, source.item)
            try dropOut(r, picture.name, on: source.out)
            try expectCopy(r, "from \(what)", of: source.item, before: before, at: source.out.app.appending(path: picture.name))

            guard let window = World.mainWindow(pid: r.textPID), let area = World.textArea(pid: r.textPID), let frame = AX.frame(window) else { throw DriveError.setup("no TextEdit window") }
            @MainActor func place(_ to: CGRect) {
                var origin = to.origin, size = to.size
                AX.set(window, kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
                AX.set(window, kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
            }
            place(CGRect(x: 530, y: 60, width: 480, height: 330))
            defer { place(frame) }
            try pause(0.5)
            try park(r, source.item)
            let typed = r.text(), body = (AX.frame(area) ?? .zero).intersection(AX.frame(window) ?? .zero), at = CGPoint(x: body.midX, y: body.midY)
            try dragOut(r, to: at, name: picture.name)
            try r.require(.textEdit, at: at, "letting go")
            try r.input.mouseUp()
            let got = try waitUntil(4) { r.text().contains("\u{FFFC}") }
            r.check("outside: from \(what), TextEdit reads the picture into its document", got, "text \(r.text().debugDescription.prefix(120))")
            r.observe("TextEdit from \(what)")
            AX.set(area, kAXValueAttribute, typed as CFString)
            expectUntouched(r, "from \(what) into TextEdit", source.item, before)
            if tray(r, rowSize) != nil { try clearTray(r) }
        }
        for folder in ["Desktop", "Documents", "Downloads"] { try through(folder, home.appending(path: "\(folder)/hotbar-drive-\(r.caseID)")) }
        try withDisk(r, "Privacy disk", ["-size", "50m", "-fs", "APFS", "-type", "SPARSE"]) { try through("a disk image", $0) }
        try through("another app's folder", home.appending(path: "Library/Group Containers/hotbar-drive-\(r.caseID)"))
    }
    let asking = World.windows().filter { ["UserNotificationCenter", "SecurityAgent", "CoreServicesUIAgent"].contains($0.owner) }
    r.check("outside: no question from macOS is on screen", asking.isEmpty, "\(asking.map(\.json))")
    let log = privacyLog(r, since: start)
    let services = Set(log.lines.flatMap { $0.matches(of: /kTCCService\w+/).map { String($0.0) } })
    r.check("outside: the privacy log is readable", log.all > 0, "\(log.all) lines")
    r.check("outside: the privacy log shows no question for Hotbar", !log.lines.contains { $0.contains("PROMPTING") }, "\(log.lines.filter { $0.contains("PROMPTING") }.prefix(4))")
    r.note("privacy log: \(log.lines.count) of \(log.all) lines name Hotbar, services \(services.sorted())")
    for line in log.lines.prefix(25) { r.note(String(line.prefix(420))) }
}

let trayOriginalCases: [Case] = [finderCopies, disks, privacy]
