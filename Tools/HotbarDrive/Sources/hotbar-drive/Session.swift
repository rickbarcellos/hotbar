import AppKit

struct Started: Codable {
    var pid: Int32
    var bundleID: String
    var role: String
}

/// What one verification session launched and the settings it must put back. Saved before anything launches.
struct Session: Codable {
    var out: String
    var app: String
    var bundleID: String
    var stateLog: String
    var snapshot: Snapshot
    var dockHost: String?
    var spaces: [String: Int]
    var started: [Started] = []
    /// A desktop the run added in Mission Control (E cases), removed at cleanup.
    var addedDesktop: Int?
    /// The HOTBAR_LIBRARY the target runs with after a case relaunched it; nil is the fixture launch wrote.
    var library: String?
    /// The app's own preferences domain when the run started, as a binary plist, put back at cleanup.
    var appDefaults: Data?

    func pid(_ role: String) -> Int32 { started.first { $0.role == role }?.pid ?? 0 }
    var appURL: URL { URL(fileURLWithPath: app) }
    /// The fixture launch writes next to the state log, where every case outside the filling feature runs.
    var fixtureURL: URL { URL(fileURLWithPath: out).appending(path: "library.json") }
    var libraryURL: URL { library.map { URL(fileURLWithPath: $0) } ?? fixtureURL }
}

nonisolated final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    func set(_ v: T) { lock.withLock { stored = v } }
    var value: T? { lock.withLock { stored } }
}

/// Settings and pids a crash handler restores and terminates, readable from a signal handler.
nonisolated(unsafe) var crashState: (snapshot: Snapshot, pids: [Int32])?

nonisolated private func crashHandler(_ sig: Int32) {
    if let s = crashState {
        Settings.apply(s.snapshot)
        for pid in s.pids { kill(pid, SIGTERM) }
    }
    signal(sig, SIG_DFL)
    raise(sig)
}

/// Sleeps without the guard check, for teardown that must finish after an abort.
func idle(_ seconds: Double) {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { RunLoop.current.run(until: min(end, Date(timeIntervalSinceNow: 0.02))) }
}

enum Store {
    static let dir = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Caches/hotbar-drive")
    static var url: URL { dir.appending(path: "session.json") }
    private static var lockFD: Int32 = -1
    private static var signalSources: [DispatchSourceSignal] = []

    static func load() -> Session? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) } }

    static func save(_ s: Session) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(s).write(to: url, options: .atomic)
        try? enc.encode(s).write(to: URL(fileURLWithPath: s.out).appending(path: "session.json"), options: .atomic)
        crashState = (s.snapshot, s.started.map(\.pid))
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
        crashState = nil
    }

    /// One driver at a time. flock dies with the process, so a crash never leaves a stale lock.
    static func lock() throws {
        guard lockFD < 0 else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        lockFD = open(dir.appending(path: "lock").path, O_CREAT | O_RDWR, 0o644)
        guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            throw DriveError.refused("another hotbar-drive is driving this Mac")
        }
    }

    /// Ctrl-C, kill and hangup run onExit on the main queue; crashes restore settings from the handler.
    static func installExitHandlers(_ onExit: @escaping () -> Void) {
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler {
                MainActor.assumeIsolated { onExit() }
                exit(128 + sig)
            }
            src.resume()
            signalSources.append(src)
        }
        for sig in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT] { signal(sig, crashHandler) }
    }
}

enum Lifecycle {
    static let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")

    /// Starts TextEdit (the stand-in for the user's app, on a fresh untitled document) and the target with
    /// HOTBAR_STATE_LOG set and HOTBAR_LIBRARY pointing at the fixture page, records both pids, and waits until the
    /// target logs and has a Dock item.
    static func launch(app: URL, out: URL) throws -> Session {
        if let old = Store.load() {
            if World.alive(old.pid("target")) {
                throw DriveError.refused("a session is already running (\(old.out)); run hotbar-drive cleanup first")
            }
            cleanup(old, note: "stale session left by a crashed run")
        }
        guard let bundleID = Bundle(url: app)?.bundleIdentifier else { throw DriveError.setup("not an app bundle: \(app.path)") }
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            throw DriveError.refused("\(bundleID) is already running (pid \(other.processIdentifier)) and this run did not start it; quit it first")
        }
        if let te = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first {
            throw DriveError.refused("TextEdit is already running (pid \(te.processIdentifier)); quit it so the run never touches your documents")
        }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let stateLog = out.appending(path: "state.jsonl")
        var s = Session(out: out.path, app: app.path, bundleID: bundleID, stateLog: stateLog.path, snapshot: Settings.read(),
                        dockHost: World.dock()?.host?.uuid, spaces: Spaces.current())
        s.appDefaults = AppDefaults.take(bundleID)
        Store.save(s)
        AppDefaults.clear(bundleID)
        let te = try open(textEdit, args: ["-NSShowAppCentricOpenPanelInsteadOfUntitledFile", "NO", "-ApplePersistenceIgnoreState", "YES"], env: [:])
        s.started.append(Started(pid: te, bundleID: "com.apple.TextEdit", role: "textedit"))
        Store.save(s)
        let library = out.appending(path: "library.json")
        try Fixture.write(to: library)
        let target = try open(app, args: [], env: ["HOTBAR_STATE_LOG": stateLog.path, "HOTBAR_LIBRARY": library.path])
        s.started.append(Started(pid: target, bundleID: bundleID, role: "target"))
        Store.save(s)
        guard try waitUntil(10, { FileManager.default.fileExists(atPath: stateLog.path) }) else {
            throw DriveError.setup("the app never created \(stateLog.path); is this a build that writes the HOTBAR_STATE_LOG contract?")
        }
        guard try waitUntil(10, { World.dockItem(app) != nil }) else { throw DriveError.setup("no Dock item for \(app.path)") }
        guard try waitUntil(10, { World.textArea(pid: te) != nil }) else { throw DriveError.setup("TextEdit opened no document window") }
        try pause(1.0)
        if let w = World.mainWindow(pid: te) {
            let main = CGDisplayBounds(CGMainDisplayID())
            var origin = CGPoint(x: main.minX + 80, y: main.minY + 140), size = CGSize(width: 720, height: 460)
            AX.set(w, kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
            AX.set(w, kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
        }
        return s
    }

    /// Quits the recorded target and opens the same app again with the same state log, HOTBAR_LIBRARY=library and any
    /// extra environment (HOTBAR_TODAY_OFFSET, HOTBAR_FEEDBACK_URL), on an empty preferences domain when freshDefaults,
    /// and records the new pid as the target. whileOpening runs as soon as the open is requested, before the app has
    /// started. Then it waits until the app is ready: the launch's `hotkeys` line (M5 builds, whose warm-up never takes
    /// key) or the off-screen warm-up's became_key (builds before M5), then the Dock item. Posts nothing itself and never
    /// waits on the guard, so it also runs after a trip. Returns the state-log line count before the open.
    static func relaunch(_ s: inout Session, library: URL, env: [String: String] = [:], freshDefaults: Bool = false, languages: [String] = [],
                         files: [URL] = [], whileOpening: () throws -> Void = {}) throws -> (pid: Int32, mark: Int, quit: String) {
        let old = s.pid("target")
        let quit = World.alive(old) ? terminate(old) : "already gone"
        if freshDefaults { AppDefaults.clear(s.bundleID) }
        let log = StateLog(path: s.stateLog)
        let mark = log.events().count
        let args = languages.isEmpty ? [] : ["-AppleLanguages", "(" + languages.map { "\"\($0)\"" }.joined(separator: ", ") + ")"]
        let opening = request(s.appURL, args: args, env: env.merging(["HOTBAR_STATE_LOG": s.stateLog, "HOTBAR_LIBRARY": library.path]) { $1 }, newInstance: true, files: files)
        try whileOpening()
        let pid = try opened(s.appURL, opening)
        s.started.removeAll { $0.role == "target" }
        s.started.append(Started(pid: pid, bundleID: s.bundleID, role: "target"))
        s.library = library.path == s.fixtureURL.path ? nil : library.path
        Store.save(s)
        var ready: String?
        guard poll(10, {
            ready = log.events().dropFirst(mark).first { $0.event == "hotkeys" || $0.event == "became_key" }?.event
            return ready != nil
        }) else {
            throw DriveError.setup("the relaunched app (pid \(pid)) logged neither its launch hotkeys line nor a warm-up became_key within 10 s")
        }
        if ready == "became_key" {
            _ = poll(2) { log.events().dropFirst(mark).contains { $0.event == "resigned_key" } }
        } else {
            idle(0.6)
        }
        guard poll(10, { World.dockItem(s.appURL) != nil }) else { throw DriveError.setup("no Dock item for \(s.app) after the relaunch") }
        return (pid, mark, quit)
    }

    private static func open(_ app: URL, args: [String], env: [String: String], newInstance: Bool = false) throws -> Int32 {
        try opened(app, request(app, args: args, env: env, newInstance: newInstance))
    }

    /// Asks LaunchServices to open the app and returns at once; opened waits for the pid.
    private static func request(_ app: URL, args: [String], env: [String: String], newInstance: Bool, files: [URL] = []) -> (pid: Box<Int32>, failure: Box<String>) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        config.createsNewApplicationInstance = newInstance
        config.arguments = args
        config.environment = env
        let box = Box<Int32>()
        let failure = Box<String>()
        let done: @Sendable (NSRunningApplication?, (any Error)?) -> Void = { running, error in
            if let running { box.set(running.processIdentifier) } else { failure.set(error?.localizedDescription ?? "unknown error") }
        }
        if files.isEmpty {
            NSWorkspace.shared.openApplication(at: app, configuration: config, completionHandler: done)
        } else {
            NSWorkspace.shared.open(files, withApplicationAt: app, configuration: config, completionHandler: done)
        }
        return (box, failure)
    }

    private static func opened(_ app: URL, _ opening: (pid: Box<Int32>, failure: Box<String>)) throws -> Int32 {
        guard poll(20, { opening.pid.value != nil || opening.failure.value != nil }), let pid = opening.pid.value else {
            throw DriveError.setup("could not open \(app.path): \(opening.failure.value ?? "timed out")")
        }
        return pid
    }

    private static func poll(_ timeout: Double, _ cond: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: timeout)
        while !cond() {
            if Date() >= end { return false }
            idle(0.03)
        }
        return true
    }

    /// Closes TextEdit's documents without saving, terminates only the recorded pids, puts the settings
    /// back and deletes the session. Evidence in session.out stays. Safe to run twice.
    @discardableResult
    static func cleanup(_ s: Session, note: String = "") -> [String: Any] {
        var report: [String: Any] = ["note": note, "out": s.out]
        let te = s.pid("textedit")
        if World.alive(te) {
            if let text = World.text(pid: te) {
                try? text.write(toFile: URL(fileURLWithPath: s.out).appending(path: "textedit_final.txt").path, atomically: true, encoding: .utf8)
            }
            report["textedit_documents_closed"] = closeDocuments(pid: te)
        }
        var terminated: [[String: Any]] = []
        for p in s.started.reversed() where World.alive(p.pid) {
            terminated.append(["pid": p.pid, "bundle": p.bundleID, "role": p.role, "how": terminate(p.pid)])
        }
        report["terminated"] = terminated
        if let defaults = s.appDefaults { report["app_defaults_restored"] = AppDefaults.restore(s.bundleID, defaults) }
        if let id = s.addedDesktop { report["desktop_removed"] = MissionControl.removeDesktop(id) }
        report["settings_changed_back"] = Settings.apply(s.snapshot)
        var now = Settings.read()
        let end = Date(timeIntervalSinceNow: 3)
        while now != s.snapshot, Date() < end {
            idle(0.2)
            now = Settings.read()
        }
        report["snapshot"] = s.snapshot.json
        report["settings_after"] = now.json
        report["settings_match_snapshot"] = now == s.snapshot
        report["spaces_match_start"] = Spaces.current() == s.spaces
        report["dock_host_matches_start"] = World.dock()?.host?.uuid == s.dockHost
        try? json(report, pretty: true).write(toFile: URL(fileURLWithPath: s.out).appending(path: "cleanup.json").path, atomically: true, encoding: .utf8)
        Store.clear()
        return report
    }

    /// Answers TextEdit's "keep this new document?" with Delete, so nothing is saved.
    private static func closeDocuments(pid: Int32) -> Int {
        let app = AXUIElementCreateApplication(pid)
        var closed = 0
        for _ in 0..<6 {
            let windows: [AXUIElement] = AX.get(app, kAXWindowsAttribute) ?? []
            guard let w = windows.first else { break }
            if (AX.get(w, "AXFullScreen") as Bool?) == true {
                AX.set(w, "AXFullScreen", kCFBooleanFalse)
                idle(1.5)
            }
            if let close: AXUIElement = AX.get(w, kAXCloseButtonAttribute) { AX.press(close) }
            idle(0.6)
            let discard = ["Delete", "Don't Save", "Don\u{2019}t Save", "Revert Changes"]
            if let button = AX.find(w, depth: 4, { AX.role($0) == "AXButton" && discard.contains(AX.get($0, kAXTitleAttribute) ?? "") }) {
                AX.press(button)
                idle(0.4)
            }
            closed += 1
        }
        return closed
    }

    static func terminate(_ pid: Int32) -> String {
        kill(pid, SIGTERM)
        for _ in 0..<60 {
            if !World.alive(pid) { return "SIGTERM" }
            usleep(50_000)
        }
        kill(pid, SIGKILL)
        usleep(200_000)
        return World.alive(pid) ? "still alive" : "SIGKILL"
    }
}
