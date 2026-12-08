import AppKit

enum DriveError: Error, CustomStringConvertible {
    case usage(String), setup(String), human(String), refused(String)

    var description: String {
        switch self {
        case .usage(let s): "usage: \(s)"
        case .setup(let s): "setup: \(s)"
        case .human(let s): "aborted: input this process did not post: \(s)"
        case .refused(let s): "refused: \(s)"
        }
    }
}

/// Mach continuous time in ns, the clock the HOTBAR_STATE_LOG contract uses.
nonisolated func nowNs() -> UInt64 {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return mach_continuous_time() * UInt64(info.numer) / UInt64(info.denom)
}

func json(_ object: Any, pretty: Bool = false) -> String {
    var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
    if pretty { options.insert(.prettyPrinted) }
    return (try? JSONSerialization.data(withJSONObject: object, options: options)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
}

nonisolated func rect(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map { (v: CGFloat) -> Double in (Double(v) * 10).rounded() / 10 } }

nonisolated func point(_ p: CGPoint) -> [Double] { [p.x, p.y].map { (v: CGFloat) -> Double in (Double(v) * 10).rounded() / 10 } }

/// Spins the main run loop in 10 ms slices, checking the human-input guard each slice.
func pause(_ seconds: Double) throws {
    let end = Date(timeIntervalSinceNow: seconds)
    repeat {
        try Guard.check()
        RunLoop.current.run(until: min(end, Date(timeIntervalSinceNow: 0.01)))
    } while Date() < end
}

/// Polls cond until it holds or timeout passes. Throws only for a guard trip.
func waitUntil(_ timeout: Double, _ cond: () -> Bool) throws -> Bool {
    let end = Date(timeIntervalSinceNow: timeout)
    while true {
        if cond() { return true }
        if Date() >= end { return false }
        try pause(0.03)
    }
}

func shell(_ path: String, _ args: [String]) -> (status: Int32, out: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    guard (try? p.run()) != nil else { return (-1, "") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

struct Options {
    static let booleans: Set<String> = ["dry-run", "immediate", "double", "force", "help", "screenshots"]
    var positional: [String] = []
    var flags: [String: String] = [:]

    init(_ args: [String]) {
        var i = 0
        while i < args.count {
            let a = args[i]
            if a.hasPrefix("--") {
                let key = String(a.dropFirst(2))
                if !Self.booleans.contains(key), i + 1 < args.count {
                    flags[key] = args[i + 1]
                    i += 2
                } else {
                    flags[key] = ""
                    i += 1
                }
            } else {
                positional.append(a)
                i += 1
            }
        }
    }

    func has(_ key: String) -> Bool { flags[key] != nil }
    func double(_ key: String, _ fallback: Double) -> Double { flags[key].flatMap(Double.init) ?? fallback }
    func int(_ key: String, _ fallback: Int) -> Int { flags[key].flatMap(Int.init) ?? fallback }
    var dryRun: Bool { has("dry-run") }
    /// Seconds of human idleness (HIDIdleTime) required before the first posted event.
    var idleGate: Double { has("immediate") ? 0 : double("idle", 10) }
}

/// A GitHub-hosted runner VM: no person at the keyboard, and Input Monitoring is not in the image's TCC grants.
/// Self-hosted runners (a person's Mac) don't count, so the guard stays on there.
let hostedCI = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
    && ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted"

/// Screenshots through /usr/sbin/screencapture, only when screen capture is already granted. The preflight never
/// prompts and nothing here requests access, so on a Mac without the grant this is a no-op.
enum Shots {
    private static var pending: [Process] = []
    private(set) static var taken = 0

    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// One PNG per display: base_d1.png, base_d2.png. Without wait, capture runs alongside the caller.
    @discardableResult
    static func take(_ base: URL, wait: Bool) -> [String] {
        guard allowed else { return [] }
        let dir = base.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files = (1...max(1, CGDisplayCount.active)).map { dir.appending(path: "\(base.lastPathComponent)_d\($0).png").path }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-t", "png"] + files
        guard (try? p.run()) != nil else { return [] }
        taken += 1
        if wait { p.waitUntilExit() } else { pending.append(p) }
        return files
    }

    static func finish() {
        for p in pending { p.waitUntilExit() }
        pending = []
    }
}

extension CGDisplayCount {
    static var active: Int {
        var n: CGDisplayCount = 0
        CGGetActiveDisplayList(0, nil, &n)
        return Int(n)
    }
}
