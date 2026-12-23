import AppKit
import CryptoKit

// MARK: The tray hands over the original, and Finder makes the copy

private let finderID = "com.apple.finder"
private let hosted = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"

private func saw(_ r: Run, _ m: Int) -> String { "saw \(r.events(since: m).map(\.summary))" }

private struct Stopped: Error, CustomStringConvertible { let description: String }

/// Runs a case on a shelf that stays open. Stopping partway fails it instead of leaving it blocked, so a green run means
/// every check ran.
private func whole(_ r: Run, _ body: () throws -> Void) throws {
    guard !r.dry else { return }
    do {
        try onSmallShelf(r, stayOpen: "untilClicked", body)
    } catch DriveError.setup(let why), DriveError.refused(let why) {
        throw Stopped(description: "stopped partway: \(why)")
    }
}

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
        try FileManager.default.createDirectory(at: out.app, withIntermediateDirectories: true)
        try sample.make(item.app)
        try r.showInFinder(&item, second: second)
        out.window = item.window
    }

    func close(_ r: Run, deleting: Bool = true) {
        if deleting { return r.removeCopy(item) }
        r.cancelDrag()
        if let w = item.window, let close: AXUIElement = AX.get(w, kAXCloseButtonAttribute) { AX.press(close) }
    }

    var received: [String] { (try? FileManager.default.contentsOfDirectory(atPath: out.app.path))?.filter { $0 != ".DS_Store" }.sorted() ?? [] }

    func emptyOut() {
        for name in received {
            let url = out.app.appending(path: name)
            lchflags(url.path, 0)
            try? FileManager.default.removeItem(at: url)
        }
    }
}

private func scratch(_ r: Run, _ label: String, in parent: URL = Store.dir.appending(path: "finder")) -> URL {
    parent.appending(path: "\(r.caseID)-\(label)")
}

/// One straight drag from Finder into the tray, on a shelf that stays open.
private func park(_ r: Run, _ item: FinderCopy) throws {
    let name = item.app.lastPathComponent
    if let alert = try finderAlert(r) { r.check("outside: Finder has nothing to report before the drag of \(name)", false, alert) }
    let open = r.last?.panelVisible == true ? r.openState(since: r.launchMark) : try show(r)
    try r.startFinderDrag(item)
    guard let open else { return }
    try r.bringDrag(to: r.shelfIconPoint(3, open), duration: 0.15)
    guard try waitUntil(2, { tray(r, rowSize) != nil }), let row = tray(r, rowSize)?.bounds else {
        try r.input.mouseUp()
        throw DriveError.setup("the tray never opened for \(name)")
    }
    let slot = CGPoint(x: row.midX, y: row.midY)
    try r.bringDrag(to: slot, duration: 0.1)
    try r.input.hold(0.3)
    try r.require(.shelf, at: slot, "letting go")
    try r.input.mouseUp()
    try expectHeld(r, rowSize, "after a drop of \(name),", name: name)
}

/// Drags the held item onto a folder in Finder and lets go, with modifiers held from before it gets there. The app must
/// have handed over the original's own address.
private func dropOut(_ r: Run, _ item: FinderCopy, on out: FinderCopy, holding keys: [String] = []) throws {
    let target = try r.finderItem(out), name = item.app.lastPathComponent, m = r.mark()
    try dragOut(r, to: CGPoint(x: target.x, y: target.y + 90), name: name)
    try r.input.holding(keys) {
        try r.input.drag(to: target, duration: 0.08)
        try r.input.hold(0.1)
        try r.require(.finder, at: target, "letting go")
        try r.input.mouseUp()
        try pause(0.3)
    }
    let path = r.events(since: m).first { $0.event == "tray_drag_began" }?.path
    r.check("app log: the drag carries the original's address", path == item.app.path, "\(path ?? "none")")
}

/// Finder's copy has the original's contents, and the original is the same file as before, where it was.
private func expectCopy(_ r: Run, _ what: String, of item: FinderCopy, before: [String], at copy: URL, timeout: Double = 15) throws {
    let want = survey(item.app, identity: false), start = nowNs()
    let copied = try waitUntil(timeout) { survey(copy, identity: false) == want }
    r.check("outside: \(what), Finder makes a whole copy", copied, "after \((nowNs() - start) / 1_000_000) ms; want \(want), got \(survey(copy, identity: false))")
    try pause(1)
    let alert = try finderAlert(r)
    r.check("outside: \(what), Finder reports no problem", alert == nil, alert ?? "")
    expectUntouched(r, what, item, before)
}

/// What Finder's alert says, and puts it away. Left alone, it covers the windows that later cases click.
private func finderAlert(_ r: Run) throws -> String? {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: finderID).first?.processIdentifier else { return nil }
    let windows: [AXUIElement] = AX.get(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
    for window in windows {
        let buttons = AX.all(window, depth: 8) { AX.role($0) == kAXButtonRole }
        guard let ok = buttons.first(where: { AX.label($0) == "OK" }) else { continue }
        r.observe("Finder alert")
        let text = AX.all(window, depth: 8) { AX.role($0) == kAXStaticTextRole }.compactMap { AX.get($0, kAXValueAttribute) as String? }.joined(separator: " ")
        AX.press(ok)
        try pause(0.5)
        return text.isEmpty ? "an alert with no text" : text
    }
    return nil
}

private func expectUntouched(_ r: Run, _ what: String, _ item: FinderCopy, _ before: [String]) {
    let after = survey(item.app, identity: true)
    r.check("outside: \(what), the original is the same one, unchanged", !before.isEmpty && !before.contains("missing") && after == before, after == before ? "" : "before \(before), after \(after)")
}

/// Clicks one answer to Finder's question about a name that's already there.
private func answer(_ r: Run, _ button: String) throws {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: finderID).first?.processIdentifier else { return }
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
    try whole(r) {
        let folder = try Place(r, scratch(r, "folder"), .folder)
        do {
            defer { folder.close(r) }
            let name = Sample.folder.name, before = survey(folder.item.app, identity: true)
            for keys in [[], ["cmd"]] {
                try park(r, folder.item)
                try dropOut(r, folder.item, on: folder.out, holding: keys)
                try expectCopy(r, "a folder\(keys.isEmpty ? "" : " with Command held")", of: folder.item, before: before, at: folder.out.app.appending(path: name))
                try expectGone(r, "after the folder drop")
                folder.emptyOut()
            }
        }

        let place = try Place(r, scratch(r, "file"), .file)
        defer { place.close(r) }
        let name = Sample.file.name, before = survey(place.item.app, identity: true), copy = place.out.app.appending(path: name)

        try park(r, place.item)
        for keys in [[], ["cmd"]] {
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
        try dropOut(r, place.item, on: place.out)
        try expectCopy(r, "a file", of: place.item, before: before, at: copy)
        try expectGone(r, "after the file drop")

        let old = Data("Already here.\n".utf8)
        for (button, want) in [("Stop", [name]), ("Keep Both", [name, "Report 2.txt"]), ("Replace", [name])] {
            place.emptyOut()
            try old.write(to: copy)
            try park(r, place.item)
            try dropOut(r, place.item, on: place.out)
            try answer(r, button)
            let kept = button == "Replace" ? try Data(contentsOf: place.item.app) : old
            _ = try waitUntil(5) { place.received == want.sorted() && (try? Data(contentsOf: copy)) == kept }
            r.check("outside: \(button) leaves \(want)", place.received == want.sorted(), "\(place.received)")
            r.check("outside: \(button) \(button == "Replace" ? "replaces" : "keeps") the file that was there", (try? Data(contentsOf: copy)) == kept)
            expectUntouched(r, "after \(button)", place.item, before)
            r.note("\(button): the tray says \(trayTexts(r, rowSize))")
            if tray(r, rowSize) != nil { try clearTray(r) }
        }

        for keys in [["cmd"], ["opt"], ["cmd", "opt"]] {
            place.emptyOut()
            try park(r, place.item)
            try dropOut(r, place.item, on: place.out, holding: keys)
            try expectCopy(r, "with \(keys.joined(separator: " and ")) held", of: place.item, before: before, at: copy)
            if tray(r, rowSize) != nil { try clearTray(r) }
        }

        guard let downloads = World.dock()?.items.first(where: { $0.title == "Downloads" }) else { return r.note("no Downloads in the Dock") }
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
    try whole(r) {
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
                    try dropOut(r, here.item, on: place.out, holding: keys)
                    try expectGone(r, "after 1 GB dropped \(where_)")
                    try expectCopy(r, "1 GB \(where_)\(held)", of: here.item, before: before, at: place.out.app.appending(path: name), timeout: 120)
                    r.note("1 GB \(where_)\(held): \(saw(r, m))")
                    place.emptyOut()
                }

                let folder = there.item, folderBefore = survey(folder.app, identity: true)
                try park(r, folder)
                try dropOut(r, folder, on: here.out, holding: keys)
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
                try dropOut(r, item, on: here.out, holding: keys)
                try expectCopy(r, "a file from a read-only disk image\(keys.isEmpty ? "" : " with Command held")", of: item, before: fileBefore, at: here.out.app.appending(path: Sample.file.name))
                here.emptyOut()
            }
            if let w = item.window, let close: AXUIElement = AX.get(w, kAXCloseButtonAttribute) { AX.press(close) }
        }
    }
}

private func questions() -> [Win] { World.windows().filter { ["UserNotificationCenter", "SecurityAgent", "CoreServicesUIAgent"].contains($0.owner) } }

private func asks(_ line: String) -> Bool { line.contains("PROMPTING") }

/// What the privacy system wrote about an app since a moment, and how much it wrote about everything.
private func privacyLog(_ bundleID: String, _ pid: Int32, since: Date) -> (lines: [String], all: Int) {
    let format = DateFormatter()
    format.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let out = shell("/usr/bin/log", ["show", "--start", format.string(from: since), "--info", "--debug", "--style", "compact", "--predicate", "subsystem == \"com.apple.TCC\""]).out
    let all = out.split(separator: "\n").map(String.init)
    return (all.filter { $0.contains(bundleID) || $0.contains("pid=\(pid),") }, all.count)
}

/// What the quiet above is worth. An app macOS has never seen looks at the same places as Hotbar does, which must stay
/// quiet, and then lists Desktop, which a person's Mac asks about. GitHub's Mac has let it through without asking.
private func compareWithAnAppThatIsAsked(_ r: Run) throws {
    let app = Store.dir.appending(path: "finder/Compare.app"), marker = URL(fileURLWithPath: r.s.out).appending(path: "stand-ins/\(r.caseID)-look.jsonl")
    let binary = app.appending(path: "Contents/MacOS/Compare"), bundleID = "org.example.hotbar-drive.compare"
    try? FileManager.default.removeItem(at: app)
    defer { try? FileManager.default.removeItem(at: app) }
    try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(atPath: Bundle.main.executablePath ?? CommandLine.arguments[0], toPath: binary.path)
    try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundleID, "CFBundleExecutable": "Compare", "CFBundlePackageType": "APPL", "LSUIElement": true], format: .xml, options: 0)
        .write(to: app.appending(path: "Contents/Info.plist"))
    let signed = shell("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
    guard signed.status == 0 else { throw Stopped(description: "codesign: \(signed.out)") }

    let home = URL(fileURLWithPath: NSHomeDirectory()), start = Date()
    let files = ["Desktop", "Documents", "Downloads", "Library/Group Containers"].map { home.appending(path: "\($0)/hotbar-drive-compare.txt") }
    for file in files { try Data("x".utf8).write(to: file) }
    defer { for file in files { try? FileManager.default.removeItem(at: file) } }
    _ = shell("/usr/bin/open", ["-g", "-n", app.path, "--args", "look-stand-in", "--marker", marker.path, "--list", home.appending(path: "Desktop").path] + files.map(\.path))
    func lines() -> String { (try? String(contentsOf: marker, encoding: .utf8)) ?? "" }
    let looked = try waitUntil(15) { lines().contains("looked") }
    r.check("outside: an app macOS has never seen can look at files in those places", looked && !lines().contains("errno"), lines())
    try pause(1.5)
    let quiet = privacyLog(bundleID, -1, since: start)
    r.check("outside: looking raises no question", questions().isEmpty && !quiet.lines.contains(where: asks), "\(quiet.lines.filter(asks).prefix(3))")
    let asked = try waitUntil(10) { !questions().isEmpty }
    r.observe("compare app")
    let log = privacyLog(bundleID, -1, since: start)
    r.note(asked || log.lines.contains(where: asks) ? "this Mac asks about an app that lists Desktop" : "this Mac doesn't ask even about an app that lists Desktop, so only a person's Mac can show that Hotbar raises no question; windows \(questions().map(\.json)); services \(Set(log.lines.flatMap { $0.matches(of: /kTCCService\w+/).map { String($0.0) } }).sorted()); \(lines())")
    for window in questions() {
        guard let button = AX.find(AXUIElementCreateApplication(window.pid), depth: 8, { AX.role($0) == kAXButtonRole && AX.label($0).hasPrefix("Don") }) else { continue }
        AX.press(button)
    }
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) { app.forceTerminate() }
}

/// The app that comparison opens: looks at each file with lstat, as Hotbar does, then lists a folder.
enum LookStandIn {
    static func run(_ o: Options) throws -> Never {
        guard let path = o.flags["marker"], let folder = o.flags["list"] else { throw DriveError.usage("look-stand-in --marker PATH --list FOLDER FILE...") }
        FileManager.default.createFile(atPath: path, contents: nil)
        let marker = FileHandle(forWritingAtPath: path)
        func write(_ fields: [String: Any]) { marker?.write(Data((json(fields) + "\n").utf8)) }
        for file in o.positional {
            var info = stat()
            if lstat(file, &info) != 0 { write(["file": file, "errno": Int(errno)]) }
        }
        write(["event": "looked", "files": o.positional.count])
        Thread.sleep(forTimeInterval: 5)
        let listed = try? FileManager.default.contentsOfDirectory(atPath: folder).count
        write(["event": "listed", "count": listed ?? -1])
        exit(0)
    }
}

private let privacy = Case("T11", "file-tray", "Files in Desktop, Documents, Downloads, another app's folder and a disk image go through the tray into Finder and into TextEdit, a sandboxed app, with no question from macOS", blocked: hostedOnly) { r in
    guard !r.dry else { return }
    let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true), picture = Sample(name: "Picture.png") { url in
        let image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation.flatMap(NSBitmapImageRep.init)
        try image?.representation(using: .png, properties: [:])?.write(to: url)
    }
    let start = Date()
    try whole(r) {
        @MainActor func through(_ what: String, _ dir: URL) throws {
            let source = try Place(r, dir, picture)
            defer { source.close(r, deleting: !dir.path.hasPrefix("/Volumes/")) }
            let before = survey(source.item.app, identity: true)
            try park(r, source.item)
            try dropOut(r, source.item, on: source.out)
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
    r.check("outside: no question from macOS is on screen", questions().isEmpty, "\(questions().map(\.json))")
    let log = privacyLog(r.s.bundleID, r.targetPID, since: start)
    let services = Set(log.lines.flatMap { $0.matches(of: /kTCCService\w+/).map { String($0.0) } })
    r.check("outside: the privacy log shows no question for Hotbar", log.all > 0 && !log.lines.contains(where: asks), "\(log.lines.filter(asks).prefix(4))")
    r.note("privacy log: \(log.lines.count) of \(log.all) lines name Hotbar, services \(services.sorted())")
    try compareWithAnAppThatIsAsked(r)
}

/// Moves the pointer off the tray and back onto it, as a hand reaching for the file does.
private func reach(_ r: Run) throws {
    guard let row = tray(r, rowSize)?.bounds else { throw DriveError.setup("no tray to reach for") }
    try r.input.move(to: CGPoint(x: row.midX, y: row.minY - 60))
    try r.input.move(to: CGPoint(x: row.midX, y: row.midY))
}

/// Presses the tray where the file is and drags toward a folder, which must start no drag.
private func expectNoDrag(_ r: Run, _ what: String, toward out: FinderCopy) throws {
    guard let row = tray(r, rowSize)?.bounds else { throw DriveError.setup("no tray to press") }
    let m = r.mark(), at = CGPoint(x: row.midX, y: row.midY), target = try r.finderItem(out)
    try r.require(.shelf, at: at, "a press on the tray")
    try r.input.mouseDown(at: at)
    try pause(0.1)
    try r.input.drag(to: CGPoint(x: at.x, y: at.y - 20), duration: 0.1)
    try r.input.drag(to: target, duration: 0.3)
    try r.input.mouseUp()
    r.check("app log: \(what), no drag starts", try r.none("tray_drag_began", since: m, for: 0.4), saw(r, m))
}

private let gone = Case("T12", "file-tray", "A held file that was moved or deleted, or whose disk was ejected, says Not found and starts no drag, and is ready again once it's back; a locked, runnable file goes through", blocked: hostedOnly) { r in
    try whole(r) {
        let place = try Place(r, scratch(r, "file"), .file), name = Sample.file.name, copy = place.out.app.appending(path: name)
        defer {
            lchflags(place.item.app.path, 0)
            place.close(r)
        }
        guard chmod(place.item.app.path, 0o755) == 0, lchflags(place.item.app.path, UInt32(UF_IMMUTABLE)) == 0 else { throw DriveError.setup("could not lock the file") }
        let locked = survey(place.item.app, identity: true)
        try park(r, place.item)
        try dropOut(r, place.item, on: place.out)
        try expectCopy(r, "a locked, runnable file", of: place.item, before: locked, at: copy)
        place.emptyOut()
        guard lchflags(place.item.app.path, 0) == 0 else { throw DriveError.setup("could not unlock the file") }

        let elsewhere = place.item.dir.appending(path: "Moved.txt"), before = survey(place.item.app, identity: true)
        try park(r, place.item)
        try FileManager.default.moveItem(at: place.item.app, to: elsewhere)
        try reach(r)
        try expectHeld(r, rowSize, "once the file was moved and the pointer came back,", name: "Not found")
        r.observe("moved")
        try expectNoDrag(r, "for a moved file", toward: place.out)
        try FileManager.default.moveItem(at: elsewhere, to: place.item.app)
        try reach(r)
        try expectHeld(r, rowSize, "once the file was back,", name: name)
        try FileManager.default.moveItem(at: place.item.app, to: elsewhere)
        try expectNoDrag(r, "for a file moved under a resting pointer", toward: place.out)
        try expectHeld(r, rowSize, "after that press", name: "Not found")
        try FileManager.default.moveItem(at: elsewhere, to: place.item.app)
        try reach(r)
        try expectHeld(r, rowSize, "once the file was back again,", name: name)
        try dropOut(r, place.item, on: place.out)
        try expectCopy(r, "a file that went and came back", of: place.item, before: before, at: copy)
        place.emptyOut()

        try park(r, place.item)
        try FileManager.default.removeItem(at: place.item.app)
        try hideWithShortcut(r)
        _ = try show(r)
        try expectHeld(r, rowSize, "with the shelf open again after the file was deleted,", name: "Not found")
        try clearTray(r)

        try withDisk(r, "Ejected disk", ["-size", "50m", "-fs", "APFS", "-type", "SPARSE"]) { volume in
            let disk = try Place(r, volume, .file, second: true)
            try park(r, disk.item)
            disk.close(r, deleting: false)
            let ejected = shell("/usr/bin/hdiutil", ["detach", volume.path])
            r.check("outside: a disk ejects while the tray holds a file on it", ejected.status == 0, ejected.out)
            try reach(r)
            try expectHeld(r, rowSize, "once the disk was ejected,", name: "Not found")
            try clearTray(r)
        }
    }
}

private let anywhere = Case("T13", "file-tray", "A file let go anywhere on the shelf goes to the tray: on an app's icon, an empty cell, the header, the bottom edge, the open search field and its results. The shelf lights up only while the file is over it, Esc and a drop elsewhere put nothing in, and no app opens", blocked: needsHotbar) { r in
    try whole(r) {
        let place = try Place(r, scratch(r, "file"), .file), name = Sample.file.name
        defer { place.close(r) }
        let before = survey(place.item.app, identity: true), start = r.mark()

        @MainActor func edge(_ open: StateEvent, _ label: String) -> Double {
            let area = CGRect(x: open.cg.minX, y: open.cg.midY - 10, width: 20, height: 20)
            let file = URL(fileURLWithPath: r.s.out).appending(path: "screens/\(r.caseID)_edge_\(label.replacingOccurrences(of: " ", with: "-")).png")
            return Shots.capture(area, to: file)?.luma(at: CGPoint(x: area.minX + 1, y: area.midY)) ?? -1
        }

        /// Brings the file over a spot, checks that the shelf and the tray are ready for it, and hands over to end the drag.
        @MainActor func bring(over what: String, _ spot: CGPoint, _ open: StateEvent, end: (_ from: CGPoint) throws -> Void) throws {
            let from = try r.finderItem(place.item), dark = edge(open, "before \(what)")
            try r.startFinderDrag(place.item)
            try r.input.drag(to: CGPoint(x: spot.x - 8, y: spot.y), duration: 0.2)
            try r.input.hold(0.4)
            r.note("\(what): with the pointer stopped dead, the tray is \(tray(r, rowSize) == nil ? "not on screen" : "on screen")")
            try r.bringDrag(to: spot, duration: 0.05)
            try r.input.hold(0.4)
            r.check("outside: over \(what), the tray is on screen", tray(r, rowSize) != nil, "target windows \(World.windows(pid: r.targetPID).map { rect($0.bounds) })")
            let lit = edge(open, "over \(what)")
            r.check("outside: over \(what), the shelf's edge lights up", dark >= 0 && lit > dark + 60, "luma \(dark) before, \(lit) over it")
            r.observe("over \(what)")
            try r.require(.shelf, at: spot, "letting go")
            try end(from)
            try pause(0.3)
            guard r.last?.panelVisible == true else { return r.note("\(what): the shelf closed") }
            let after = edge(open, "after \(what)")
            r.check("outside: after \(what), the shelf's edge is dark again", abs(after - dark) < 20, "luma \(dark) before, \(after) after")
        }

        @MainActor func drop(on what: String, searching text: String? = nil, at spot: (StateEvent) throws -> CGPoint) throws {
            guard let open = try show(r) else { return }
            if let text {
                let shelf = r.shelfAX(open)
                try r.click(shelf?.control("Search", roles: [kAXButtonRole]), "the header's Search button", in: shelf, on: .shelf)
                try pause(0.3)
                try r.input.type(text)
                try pause(0.5)
            }
            try bring(over: what, try spot(open), open) { _ in try r.input.mouseUp() }
            try expectHeld(r, rowSize, "after a drop on \(what),", name: name)
            expectUntouched(r, "after a drop on \(what)", place.item, before)
            try clearTray(r)
        }

        try drop(on: "an app's icon") { r.shelfIconPoint(0, $0) }
        try drop(on: "an empty cell") { r.shelfIconPoint(4, $0) }
        try drop(on: "the header") { CGPoint(x: $0.cg.midX, y: $0.cg.minY + 28) }
        try drop(on: "the bottom edge") { CGPoint(x: $0.cg.midX, y: $0.cg.maxY - 8) }
        try drop(on: "the search field", searching: "calc") { open in
            guard let field = r.shelfAX(open)?.control(where: { [kAXTextFieldRole, "AXSearchField"].contains($0.role) && $0.label == "Search" }) else { throw DriveError.setup("no search field") }
            return field.mid
        }
        try drop(on: "a search result", searching: "calc") { r.shelfIconPoint(0, $0) }

        guard let open = try show(r) else { return }
        try bring(over: "an icon, then Esc", r.shelfIconPoint(0, open), open) { _ in
            try r.input.press("esc")
            try pause(0.3)
            try r.input.mouseUp()
        }
        r.check("outside: after Esc the tray is gone", try waitUntil(1.5) { tray(r, rowSize) == nil }, "AX \(trayTexts(r, rowSize))")
        guard let again = r.last?.panelVisible == true ? open : try show(r) else { return }
        try bring(over: "an icon, then back to Finder", r.shelfIconPoint(0, again), again) { try r.input.drag(to: $0, duration: 0.2) }
        try r.input.mouseUp()
        r.check("outside: after a drop back in Finder the tray is gone", try waitUntil(1.5) { tray(r, rowSize) == nil }, "AX \(trayTexts(r, rowSize))")
        r.check("app log: no app opened", r.events(since: start).allSatisfy { $0.event != "launch" }, saw(r, start))
        expectUntouched(r, "at the end", place.item, before)
        try hideWithShortcut(r)
    }
}

private let probe = Case("T90", "file-tray", "Probe: does Finder's alert come from Hotbar's drag, from a locked file or from deleting the copy", blocked: hostedOnly) { r in
    try whole(r) {
        let place = try Place(r, scratch(r, "file"), .file), copy = place.out.app.appending(path: Sample.file.name)
        defer {
            lchflags(place.item.app.path, 0)
            place.close(r)
        }
        for locked in [false, true] {
            guard lchflags(place.item.app.path, locked ? UInt32(UF_IMMUTABLE) : 0) == 0 else { throw DriveError.setup("could not lock the file") }
            for way in ["Hotbar", "Finder"] {
                for round in 1...3 {
                    let what = "\(locked ? "locked" : "plain") file from \(way), \(round)"
                    if way == "Hotbar" {
                        try park(r, place.item)
                        try dropOut(r, place.item, on: place.out)
                    } else {
                        let target = try r.finderItem(place.out)
                        try r.startFinderDrag(place.item)
                        try r.input.holding(["opt"]) {
                            try r.input.drag(to: CGPoint(x: target.x + 60, y: target.y), duration: 0.1)
                            try r.input.drag(to: target, duration: 0.08)
                            try r.input.hold(0.1)
                            try r.input.mouseUp()
                            try pause(0.3)
                        }
                    }
                    let copied = try waitUntil(10) { FileManager.default.fileExists(atPath: copy.path) }
                    try pause(1)
                    let early = try finderAlert(r)
                    place.emptyOut()
                    try pause(2)
                    let late = try finderAlert(r)
                    r.check("\(what): copied, no alert", copied && early == nil && late == nil, "copied \(copied); before deleting: \(early ?? "none"); after: \(late ?? "none"); folder \((try? FileManager.default.contentsOfDirectory(atPath: place.item.dir.path)) ?? [])")
                }
            }
        }
    }
}

private let replaceProbe = Case("T91", "file-tray", "Probe: does Finder's Replace work from Hotbar's drag as from its own", blocked: hostedOnly) { r in
    try whole(r) {
        let desktop = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Desktop/hotbar-drive-T91")
        for (label, dir) in [("Caches", scratch(r, "file")), ("Desktop", desktop)] {
            let place = try Place(r, dir, .file), copy = place.out.app.appending(path: Sample.file.name)
            defer { place.close(r) }
            let before = survey(place.item.app, identity: true), new = try Data(contentsOf: place.item.app)
            for round in 1...2 {
                for way in ["Hotbar", "Finder"] {
                    let what = "\(label), \(way), \(round)"
                    place.emptyOut()
                    try pause(1)
                    try Data("Already here.\n".utf8).write(to: copy)
                    try pause(4)
                    if way == "Hotbar" {
                        try park(r, place.item)
                        try dropOut(r, place.item, on: place.out)
                    } else {
                        let target = try r.finderItem(place.out)
                        try r.startFinderDrag(place.item)
                        try r.input.holding(["opt"]) {
                            try r.input.drag(to: CGPoint(x: target.x + 60, y: target.y), duration: 0.1)
                            try r.input.drag(to: target, duration: 0.08)
                            try r.input.hold(0.1)
                            try r.input.mouseUp()
                            try pause(0.3)
                        }
                    }
                    try answer(r, "Replace")
                    let start = nowNs(), replaced = try waitUntil(12) { (try? Data(contentsOf: copy)) == new }
                    let took = (nowNs() - start) / 1_000_000
                    try pause(1)
                    r.observe("after Replace, \(what)")
                    let alert = try finderAlert(r)
                    r.check("\(what): Replace replaces, no alert", replaced && alert == nil, "replaced \(replaced) after \(took) ms; alert \(alert ?? "none"); Out \(place.received); the copy says \((try? String(contentsOf: copy, encoding: .utf8)) ?? "nothing")")
                    expectUntouched(r, what, place.item, before)
                    if tray(r, rowSize) != nil { try clearTray(r) }
                }
            }
        }
    }
}

let trayOriginalCases: [Case] = [finderCopies, disks, privacy, gone, anywhere, probe, replaceProbe]
