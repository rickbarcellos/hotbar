import AppKit
import ApplicationServices
import Security

#if !os(macOS) || !arch(arm64)
#error("Only the reviewed disposable Apple silicon runner is supported")
#endif

struct Assignment: Decodable {
    let version: String
    let repository: String
    let repository_id: String
    let ref: String
    let owner_id: String
    let run_id: String
    let attempt: String
    let head: String
    let pair_job_id: String
    let functional_job_id: String
    let ticket_sha256: String
}

struct Authority: Decodable {
    let team: String
    let key_sha256: String
    let first_cdhash: String
    let second_cdhash: String
    let first_archive: String
    let second_archive: String
    let xml: String

    func expected(previous: pid_t? = nil) -> Expected {
        Expected(build: previous == nil ? "19" : "20", team: team,
                 cdhash: previous == nil ? first_cdhash : second_cdhash, keyFingerprint: key_sha256, previousPID: previous)
    }
}

enum Scenario: String {
    case portuguese, populated
}

func processStart(_ pid: pid_t) -> Int64? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0,
          size == MemoryLayout<kinfo_proc>.stride, info.kp_proc.p_pid == pid else { return nil }
    let start = info.kp_proc.p_un.__p_starttime
    return Int64(start.tv_sec) * 1_000_000 + Int64(start.tv_usec)
}

@main @MainActor
struct Functional {
    typealias Stop = ReleaseControls.Stop
    static let location = URL(fileURLWithPath: "/Users/runner/Applications/Hotbar.app")
    static let library = URL(fileURLWithPath: "/Users/runner/Library/Application Support/Hotbar")

    enum Contradiction: Error { case extraLaunch, wrongPath, wrongBuild }

    struct Change: Encodable, Sendable {
        let kind: String
        let pid: pid_t
        let at: UInt64
        let birth: Double?
    }

    @MainActor
    final class Lifetime {
        private var tokens: [NSObjectProtocol] = []
        private(set) var history: [Change] = []
        private var gap = false
        private(set) var fault: Contradiction?

        func start() {
            let center = NSWorkspace.shared.notificationCenter
            let key = NSWorkspace.applicationUserInfoKey
            let notices = [(NSWorkspace.didLaunchApplicationNotification, "launch"),
                           (NSWorkspace.didTerminateApplicationNotification, "exit")]
            for (name, kind) in notices {
                tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    guard let self else { return }
                    let app = note.userInfo?[key] as? NSRunningApplication
                    let change = Change(kind: kind, pid: app?.processIdentifier ?? 0,
                                        at: DispatchTime.now().uptimeNanoseconds,
                                        birth: kind == "launch" ? app?.launchDate?.timeIntervalSince1970 : nil)
                    let id = app?.bundleIdentifier
                    let bundle = app?.bundleURL?.path
                    let binary = app?.executableURL?.path
                    MainActor.assumeIsolated {
                        self.receive(change, id: id, bundle: bundle, binary: binary)
                    }
                })
            }
        }

        func stop() {
            for token in tokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
            tokens.removeAll()
        }

        private func receive(_ change: Change, id: String?, bundle: String?, binary: String?) {
            let path = Functional.location.path
            let executable = Functional.location.appending(path: "Contents/MacOS/Hotbar").path
            let known = history.last?.kind == "launch" && history.last?.pid == change.pid
            guard id == identifier || bundle == path || binary == executable || known else {
                if id == nil && bundle == nil && binary == nil { gap = true }
                return
            }
            if let id, id != identifier { gap = true; return }
            if let bundle, bundle != path { fault = .wrongPath; return }
            if let binary, binary != executable { fault = .wrongPath; return }
            guard change.pid > 1 else { gap = true; return }
            if change.kind == "launch" {
                guard id == identifier, bundle == path, binary == executable, change.birth != nil else {
                    gap = true
                    return
                }
                let starts = history.filter { $0.kind == "launch" }
                if starts.contains(where: { $0.pid == change.pid && $0.birth == change.birth }) {
                    gap = true
                    return
                }
                if starts.count >= 2 { fault = .extraLaunch; return }
            } else if !known {
                gap = true
                return
            }
            guard history.count < 4 else { gap = true; return }
            history.append(change)
        }

        func check() throws {
            if let fault { throw fault }
            guard tokens.count == 2, !gap else { throw Stop.missing }
        }
    }

    static let lifetime = Lifetime()

    struct Event: Encodable {
        let step: String
        let pid: pid_t
        let returned: UInt64
        let history: [Change]
        let windows: String?
    }

    static func report(_ step: String, _ pid: pid_t, at stamp: UInt64, windows: String? = nil) throws {
        try lifetime.check()
        try send(Event(step: step, pid: pid, returned: stamp, history: lifetime.history, windows: windows))
    }

    static func send(_ value: some Encodable) throws {
        var line = try JSONEncoder().encode(value)
        line.append(10)
        try FileHandle.standardOutput.write(contentsOf: line)
    }

    static func context() throws -> Authority {
        guard geteuid() != 0, isatty(STDIN_FILENO) == 0, isatty(STDOUT_FILENO) == 0,
              let binding = readLine(), binding.utf8.count <= 2048, let line = readLine(), line.utf8.count <= 2048,
              digest(Data((binding + "\n" + line).utf8)) == authorityDigest
        else { throw Stop.context }
        let job = try JSONDecoder().decode(Assignment.self, from: Data(binding.utf8))
        let approval = try JSONDecoder().decode(Authority.self, from: Data(line.utf8))
        let ids = [job.owner_id, job.run_id, job.pair_job_id, job.functional_job_id]
        let hashes = [job.ticket_sha256, approval.key_sha256, approval.first_archive, approval.second_archive, approval.xml]
        guard job.version == "hotbar-managed-consumer-v1", job.attempt == "1",
              job.repository == "rickbarcellos/hotbar", job.repository_id == "1486946646",
              job.ref == "refs/heads/native-upgrade-19-20-4",
              job.pair_job_id != job.functional_job_id,
              ids.allSatisfy({ $0.wholeMatch(of: /[1-9][0-9]{0,19}/) != nil }),
              job.head.wholeMatch(of: /[0-9a-f]{40}/) != nil,
              Set(hashes).count == hashes.count,
              hashes.allSatisfy({ $0.wholeMatch(of: /[0-9a-f]{64}/) != nil }) else { throw Stop.context }
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
              env["GITHUB_EVENT_NAME"] == "push", env["GITHUB_RUN_ATTEMPT"] == job.attempt,
              env["GITHUB_ACTOR"] == "rickbarcellos", env["GITHUB_TRIGGERING_ACTOR"] == "rickbarcellos",
              env["GITHUB_ACTOR_ID"] == job.owner_id, env["GITHUB_REPOSITORY_OWNER_ID"] == job.owner_id,
              env["GITHUB_REPOSITORY"] == job.repository, env["GITHUB_REPOSITORY_ID"] == job.repository_id,
              env["GITHUB_REF_TYPE"] == "branch", env["GITHUB_REF"] == job.ref, env["GITHUB_SHA"] == job.head,
              env["GITHUB_RUN_ID"] == job.run_id, env["GITHUB_JOB"] == "functional",
              env["HOME"] == "/Users/runner", FileManager.default.homeDirectoryForCurrentUser.path == "/Users/runner",
              env.keys.allSatisfy({ !$0.hasPrefix("HOTBAR_") && !$0.hasPrefix("DYLD_") }),
              approval.first_cdhash != approval.second_cdhash,
              approval.team.wholeMatch(of: /[A-Z0-9]{10}/) != nil,
              approval.first_cdhash.wholeMatch(of: /[0-9a-f]{40}/) != nil,
              approval.second_cdhash.wholeMatch(of: /[0-9a-f]{40}/) != nil,
              location.resolvingSymlinksInPath().path == location.path,
              library.resolvingSymlinksInPath().path == library.path else { throw Stop.context }
        return approval
    }

    static func verifyDisk(_ expected: Expected) throws {
        let binary = location.appending(path: "Contents/MacOS/Hotbar")
        let rule = codeRule(expected)
        var requirement: SecRequirement?
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: 0)
        guard location.resolvingSymlinksInPath().path == location.path,
              binary.resolvingSymlinksInPath().path == binary.path,
              SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(location as CFURL, flags, &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { throw Stop.identity }
        let data = try Data(contentsOf: location.appending(path: "Contents/Info.plist"))
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw Stop.identity }
        if let build = plist["CFBundleVersion"] as? String, build != expected.build { throw Contradiction.wrongBuild }
        guard plist["CFBundleVersion"] as? String == expected.build,
              plist["HotbarUpdateRehearsal"] as? Bool == true,
              plist["SUFeedURL"] as? String == "http://127.0.0.1:41738/appcast.xml",
              let value = plist["SUPublicEDKey"] as? String, let bytes = Data(base64Encoded: value),
              bytes.count == 32, digest(bytes) == expected.keyFingerprint else { throw Stop.identity }
    }

    static var instances: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    }

    static func bind(_ app: NSRunningApplication, to expected: Expected, excluding other: Expected,
                     portuguese: Bool) throws -> ReleaseControls {
        if validCode(app.processIdentifier, other) { throw Contradiction.wrongBuild }
        try verifyDisk(expected)
        let pid = app.processIdentifier
        guard app.launchDate != nil, let started = processStart(pid) else { throw Stop.identity }
        return try ReleaseControls(app: app, location: location, portuguese: portuguese) {
            guard processStart(pid) == started else { throw IdentityCheck.processStart }
            guard validCode(pid, expected) else { throw IdentityCheck.code }
        }
    }

    static func prepared(_ scenario: Scenario) -> Bool {
        let names = Set(CFPreferencesCopyKeyList(identifier as CFString, kCFPreferencesCurrentUser,
                                                 kCFPreferencesAnyHost) as? [String] ?? [])
        switch scenario {
        case .portuguese:
            return !FileManager.default.fileExists(atPath: library.path) && names == ["AppleLanguages"]
                && preference("AppleLanguages") as? [String] == ["pt-BR"]
        case .populated:
            return (try? FileManager.default.contentsOfDirectory(atPath: library.path)) == ["library.json"]
                && names == ["onboarding"] && preference("onboarding") as? String == "finished"
        }
    }

    static func launch(_ approval: Authority, _ scenario: Scenario) async throws -> ReleaseControls {
        guard AXIsProcessTrusted(), instances.isEmpty, prepared(scenario) else { throw Stop.context }
        let expected = approval.expected()
        try verifyDisk(expected)
        let app = try await NSWorkspace.shared.openApplication(at: location, configuration: .init())
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        while !app.isFinishedLaunching || !app.isActive || lifetime.history.isEmpty {
            try lifetime.check()
            guard !app.isTerminated, ContinuousClock.now < deadline else { throw Stop.launch }
            try await Task.sleep(for: .milliseconds(60))
        }
        guard lifetime.history.count == 1, lifetime.history.first?.pid == app.processIdentifier,
              lifetime.history.first?.birth == app.launchDate?.timeIntervalSince1970 else { throw Stop.identity }
        return try bind(app, to: expected, excluding: approval.expected(previous: app.processIdentifier),
                        portuguese: scenario == .portuguese)
    }

    static func replacement(_ old: ReleaseControls, _ approval: Authority, after: Date) async throws -> ReleaseControls {
        let deadline = ContinuousClock.now.advanced(by: .seconds(90))
        while ContinuousClock.now < deadline {
            try lifetime.check()
            let running = instances
            guard running.count <= 1 else { throw Stop.ambiguous }
            let events = lifetime.history
            guard events.count <= 3 else { throw Stop.identity }
            if events.count == 3 {
                guard events.map(\.kind) == ["launch", "exit", "launch"],
                      events[0].pid == old.pid, events[1].pid == old.pid, events[2].pid != old.pid
                else { throw Stop.identity }
                if let app = running.first, app.processIdentifier == events[2].pid,
                   old.app.isTerminated, NSRunningApplication(processIdentifier: old.pid) == nil,
                   app.isFinishedLaunching, app.isActive {
                    guard let date = app.launchDate, date > after, events[2].birth == date.timeIntervalSince1970
                    else { throw Stop.identity }
                    return try bind(app, to: approval.expected(previous: old.pid), excluding: approval.expected(),
                                    portuguese: old.portuguese)
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Stop.launch
    }

    static func command(_ name: String) async throws {
        let line: String? = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: readLine()) }
        }
        guard line == name else { throw Stop.context }
        try lifetime.check()
    }

    static func observed(_ step: String, _ ui: ReleaseControls, windows: String? = nil) throws {
        try ui.owned()
        try report(step, ui.pid, at: DispatchTime.now().uptimeNanoseconds, windows: windows)
    }

    static func noticed(_ step: String, _ ui: ReleaseControls) throws {
        try ui.present()
        try report(step, ui.pid, at: DispatchTime.now().uptimeNanoseconds)
    }

    static func choice(_ name: String, _ button: ReleaseControls.Choice, _ ui: ReleaseControls) async throws {
        try await command(name)
        let returned = try ui.press(button)
        try report(name, ui.pid, at: returned)
    }

    static func windowState(_ ui: ReleaseControls) throws -> String {
        try ui.owned()
        guard let windows: [AXUIElement] = ui.get(ui.root, kAXWindowsAttribute),
              windows.allSatisfy({ ui.mine($0) }) else { throw Stop.missing }
        if windows.isEmpty { return "none" }
        let general = try windows.filter { window in
            guard let role: String = ui.get(window, kAXRoleAttribute) else { throw Stop.missing }
            guard role == kAXWindowRole else { return false }
            guard let title: String = ui.get(window, kAXTitleAttribute) else { throw Stop.missing }
            return title == ui.text("General", "Geral")
        }
        guard general.count <= 1 else { throw Stop.ambiguous }
        return general.isEmpty ? "otherListed" : "generalListed"
    }

    static func untouched() throws {
        guard preference("HotbarAutomaticUpdateChecks") == nil,
              preference("HotbarReleaseAutomaticUpdateChecks") == nil,
              preference("SUFeedURL") == nil, preference("SUScheduledCheckInterval") == nil else { throw Stop.context }
        for key in ["SUEnableAutomaticChecks", "SUAutomaticallyUpdate", "SUSendProfileInfo"] {
            if let value = preference(key), value as? Bool != false { throw Stop.context }
        }
    }

    static func terminate(_ second: ReleaseControls) async throws {
        guard second.app.terminate() else { throw Stop.quit }
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while !second.app.isTerminated || lifetime.history.count < 4 {
            try lifetime.check()
            guard ContinuousClock.now < deadline else { throw Stop.quit }
            try await Task.sleep(for: .milliseconds(60))
        }
        guard instances.isEmpty, lifetime.history.last?.kind == "exit",
              lifetime.history.last?.pid == second.pid else { throw Stop.quit }
        try report("quit", second.pid, at: DispatchTime.now().uptimeNanoseconds)
    }

    static func portuguese(_ approval: Authority) async throws {
        lifetime.start()
        defer { lifetime.stop() }
        try await command("launch")
        let first = try await launch(approval, .portuguese)
        try observed("launch", first)
        try await command("setup")
        try await first.setup()
        try await first.openSettings()
        try await first.observe(.idle)
        try untouched()
        try observed("setup", first)
        try await choice("offer", .check, first)
        try await command("available")
        try await first.observe(.offered)
        try observed("available", first)
        try await choice("decline", .decline, first)
        try await command("declined")
        try await first.observe(.idle)
        try observed("declined", first)
        try await choice("retry", .check, first)
        try await command("ready")
        try await first.observe(.offered)
        try observed("ready", first)
        try await choice("install", .install, first)
        try await command("downloading")
        try await first.observe(.downloading)
        let prior = Date()
        try observed("downloading", first)
        try await command("relaunch")
        let second = try await replacement(first, approval, after: prior)
        try observed("relaunch", second)
        try await command("reopen")
        let windows = try windowState(second)
        try await second.openSettings()
        try await second.observe(.idle)
        try observed("reopen", second, windows: windows)
        try await choice("current", .check, second)
        try await command("done")
        try await second.observe(.current)
        try observed("done", second)
        try await command("quit")
        try await second.observe(.current)
        try second.owned()
        try await terminate(second)
        try await command("settled")
        guard instances.isEmpty else { throw Stop.quit }
        try report("settled", second.pid, at: DispatchTime.now().uptimeNanoseconds)
    }

    static func populated(_ approval: Authority, folder: URL) async throws {
        lifetime.start()
        defer { lifetime.stop() }
        let input = try Input()
        try await command("launch")
        let first = try await launch(approval, .populated)
        try observed("launch", first)
        try await command("setup")
        try await first.established()
        try await first.openSettings()
        try await first.observe(.idle)
        try untouched()
        try observed("setup", first)
        try await command("shortcuts")
        try await first.openPage(Fixture.daily, with: Fixture.daily.chord, input: input)
        try await first.openPage(Fixture.numbers, with: Fixture.numbers.chord, input: input)
        try await first.refocus(input)
        try await first.observe(.idle)
        try observed("shortcuts", first)
        try await choice("offer", .check, first)
        try await command("available")
        try await first.observe(.offered)
        try observed("available", first)
        try await choice("decline", .decline, first)
        try await command("declined")
        try await first.observe(.idle)
        try observed("declined", first)
        try await choice("retry", .check, first)
        try await command("ready")
        try await first.observe(.offered)
        try observed("ready", first)
        try await command("park")
        let rig = try TrayRig(folder: folder)
        try await first.park(rig, input)
        try await first.refocus(input)
        try await first.observe(.blocked)
        try observed("park", first)
        try await command("blocked")
        try await first.observe(.blocked)
        try first.attemptInstall()
        try await Task.sleep(for: .milliseconds(1500))
        try await first.observe(.blocked)
        try observed("blocked", first)
        try await command("copy")
        try await first.copyOut(rig, input)
        try await first.refocus(input)
        try observed("copy", first)
        try await command("unblocked")
        try await first.observe(.offered)
        try observed("unblocked", first)
        try await choice("install", .install, first)
        try await command("downloading")
        try await first.observe(.downloading)
        let prior = Date()
        try observed("downloading", first)
        try await command("relaunch")
        let second = try await replacement(first, approval, after: prior)
        try observed("relaunch", second)
        try await command("reopen")
        let windows = try windowState(second)
        try await second.openSettings()
        try await second.observe(.idle)
        try observed("reopen", second, windows: windows)
        try await choice("current", .check, second)
        try await command("done")
        try await second.observe(.current)
        try observed("done", second)
        try await command("companion")
        try await second.openPage(Fixture.writing, with: Fixture.writing.chord, input: input)
        try await second.openPage(Fixture.numbers, with: Fixture.numbers.chord, input: input)
        let editor = try await second.companion(input)
        try noticed("companion", second)
        try await command("quit")
        try second.present()
        try await terminate(second)
        try await command("settled")
        guard instances.isEmpty else { throw Stop.quit }
        _ = editor.terminate()
        try report("settled", second.pid, at: DispatchTime.now().uptimeNanoseconds)
    }

    static func workFolder() throws -> URL {
        guard let line = readLine(), line.utf8.count < 1024, line.hasPrefix("/") else { throw Stop.context }
        let folder = URL(fileURLWithPath: line, isDirectory: true)
        let manager = FileManager.default
        var directory: ObjCBool = false
        guard folder.resolvingSymlinksInPath().path == folder.path,
              folder.path.hasPrefix(manager.homeDirectoryForCurrentUser.path + "/"),
              manager.fileExists(atPath: folder.path, isDirectory: &directory), directory.boolValue,
              try manager.contentsOfDirectory(atPath: folder.path).sorted() == ["out", "source"],
              try manager.contentsOfDirectory(atPath: folder.appending(path: "out").path).isEmpty,
              try manager.contentsOfDirectory(atPath: folder.appending(path: "source").path) == [Fixture.file]
        else { throw Stop.context }
        return folder
    }

    static func finished(_ scenario: Scenario) throws {
        guard instances.isEmpty, preference("onboarding") as? String == "finished",
              preference("onboardingDraft") == nil, preference("HotbarAutomaticUpdateChecks") == nil,
              preference("HotbarReleaseAutomaticUpdateChecks") == nil,
              preference("SUEnableAutomaticChecks") as? Bool == false else { throw Stop.saved }
        switch scenario {
        case .portuguese: guard preference("AppleLanguages") as? [String] == ["pt-BR"] else { throw Stop.saved }
        case .populated: guard preference("AppleLanguages") == nil else { throw Stop.saved }
        }
    }

    static func run(_ mode: String) async -> Int32 {
        do {
            let approval = try context()
            switch mode {
            case Scenario.portuguese.rawValue:
                try await portuguese(approval)
            case Scenario.populated.rawValue:
                let folder = try workFolder()
                try await populated(approval, folder: folder)
            case "probe":
                guard let line = readLine(), line.utf8.count < 1024 else { throw Stop.context }
                let request = try JSONDecoder().decode(Expected.self, from: Data(line.utf8))
                let wanted = approval.expected(previous: request.previousPID)
                guard request.team == wanted.team, request.cdhash == wanted.cdhash, request.build == wanted.build,
                      request.keyFingerprint == wanted.keyFingerprint else { throw Stop.identity }
                try verifyDisk(wanted)
                guard let result = try sample(wanted), result.consent == "unset" else { throw Stop.saved }
                try send(result)
            case "finished":
                guard let line = readLine(), let scenario = Scenario(rawValue: line) else { throw Stop.context }
                try finished(scenario)
                try send(["result": "finished"])
            default:
                throw Stop.context
            }
            return 0
        } catch is Contradiction {
            ReleaseControls.stopped(mode, "contradiction")
            return 2
        } catch {
            if (error as? Stop) == .identity {
                try? send(["stop": "identity", "check": (ReleaseControls.failedIdentity ?? .elsewhere).rawValue])
            }
            ReleaseControls.stopped(mode, String(describing: error))
            return lifetime.fault == nil ? 1 : 2
        }
    }

    static func main() {
        let mode = CommandLine.arguments.count == 2 ? CommandLine.arguments[1] : ""
        let windows = mode == Scenario.populated.rawValue
        if windows {
            _ = NSApplication.shared.setActivationPolicy(.accessory)
        }
        Task { @MainActor in
            exit(await run(mode))
        }
        if windows {
            NSApplication.shared.run()
        } else {
            CFRunLoopRun()
        }
    }
}
