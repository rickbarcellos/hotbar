import AppKit
import ApplicationServices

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
    static let booleans: Set<String> = ["dry-run", "immediate", "double", "force", "help", "screenshots", "overlay-now", "quit"]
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

    static func installerAppearance(_ label: String) throws {
        guard hostedCI, AXIsProcessTrusted(), ["Dark", "Light"].contains(label) else { throw DriveError.refused("appearance check requires a hosted Mac") }
        let url = "x-apple.systempreferences:com.apple.Appearance-Settings.extension"
        guard shell("/usr/bin/open", [url]).status == 0 else { throw DriveError.setup("no Appearance settings") }
        var control: AXUIElement?
        let ready = try waitUntil(15) {
            guard let settings = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first else { return false }
            let app = AXUIElementCreateApplication(settings.processIdentifier)
            let windows: [AXUIElement] = AX.get(app, kAXWindowsAttribute) ?? []
            for window in windows {
                control = AX.find(window, depth: 20) { element in
                    let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute].compactMap { AX.get(element, $0) as String? }
                    return names.contains { $0 == label || $0.lowercased() == "\(label) appearance".lowercased() || $0 == "\(label) Mode" }
                        && AX.actions(element).contains(kAXPressAction)
                }
                if control != nil { return true }
            }
            return false
        }
        guard ready, let control, AX.press(control) else { throw DriveError.setup("appearance button unavailable") }
        try pause(2)
        let current = shell("/usr/bin/defaults", ["read", "-g", "AppleInterfaceStyle"]).out
        guard current.contains("Dark") == (label == "Dark") else { throw DriveError.setup("appearance did not change") }
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.terminate()
    }

    static func installerWindow(to path: String) throws {
        guard hostedCI, allowed, AXIsProcessTrusted() else { throw DriveError.refused("installer capture needs a hosted Mac with capture and Accessibility") }
        let title = "Hotbar"
        var target: Win?
        let found = try waitUntil(12) {
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier else { return false }
            let windows: [AXUIElement] = AX.get(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
            guard let window = windows.first(where: { (AX.get($0, kAXTitleAttribute) as String?) == title }),
                  let frame = AX.frame(window) else { return false }
            target = World.windows(pid: pid).first {
                $0.id > 0 && $0.layer == 0 && abs($0.bounds.midX - frame.midX) < 2 && abs($0.bounds.midY - frame.midY) < 2
                    && abs($0.bounds.width - frame.width) < 2 && abs($0.bounds.height - frame.height) < 2
            }
            return target != nil
        }
        guard found, let target else { throw DriveError.setup("no mounted Hotbar window in Finder") }
        try pause(2)
        try captureWindow(target, to: path)
    }

    static func captureWindow(_ target: Win, to path: String) throws {
        guard hostedCI, allowed, AXIsProcessTrusted(), target.id > 0 else { throw DriveError.refused("window capture requires hosted preflight") }
        guard World.windows(pid: target.pid).contains(where: { $0.id == target.id && $0.bounds == target.bounds }),
              shell("/usr/sbin/screencapture", ["-x", "-o", "-l\(target.id)", "-t", "png", path]).status == 0,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              [1, 2].contains(where: { scale in
                  abs(Int(target.bounds.width) * scale - image.width) < 3 && abs(Int(target.bounds.height) * scale - image.height) < 3
              })
        else { throw DriveError.setup("could not isolate the target window") }
        print("Window \(image.width) x \(image.height)")
    }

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

    /// Films the screen inside rect (CG points) alongside the caller, and stops by itself. False without the grant.
    static func film(_ rect: CGRect, seconds: Int, to file: URL) -> Bool {
        guard allowed else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let p = Process(), r = rect.integral
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-v", "-V\(seconds)", "-R\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))", file.path]
        guard (try? p.run()) != nil else { return false }
        pending.append(p)
        return true
    }

    /// The screen inside rect (CG points) saved as a PNG at file and read back. Nil without the grant or when it fails.
    static func capture(_ rect: CGRect, to file: URL) -> Pixels? {
        guard allowed else { return nil }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let r = rect.integral
        guard shell("/usr/sbin/screencapture", ["-x", "-t", "png", "-R\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))", file.path]).status == 0,
              let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        taken += 1
        return Pixels(image, area: r)
    }

    private typealias CreateImage = @convention(c) (CGDirectDisplayID, CGRect) -> Unmanaged<CGImage>?
    private static let createImage = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGDisplayCreateImageForRect").map { unsafeBitCast($0, to: CreateImage.self) }

    /// The main display inside rect, read in this process in a few ms, for changes screencapture is too slow to follow. The
    /// SDK hides the call, so it's looked up by name. Nil without the grant or once macOS stops answering it.
    static func grab(_ rect: CGRect) -> Pixels? {
        guard allowed, let image = createImage?(CGMainDisplayID(), rect.integral)?.takeRetainedValue() else { return nil }
        return Pixels(image, area: rect.integral)
    }
}

/// A captured screen area as 8-bit RGBA, top row first, addressed in global CG points.
struct Pixels {
    let area: CGRect
    let scale: Double
    private let width: Int
    private let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage, area: CGRect) {
        let w = image.width, h = image.height
        guard w > 0, area.width > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                .map { $0.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); return true } ?? false
        }
        guard drawn else { return nil }
        self.area = area
        scale = Double(w) / area.width
        width = w
        height = h
        self.bytes = bytes
    }

    /// How many pixels inside rect are closest to each 0xRRGGBB color, counting only pixels within 60 of it.
    func counts(of colors: [Int], in rect: CGRect) -> [Int] {
        var counts = colors.map { _ in 0 }
        let r = rect.intersection(area).offsetBy(dx: -area.minX, dy: -area.minY)
        guard !r.isEmpty else { return counts }
        for y in Int(r.minY * scale)..<min(height, Int(r.maxY * scale)) {
            for x in Int(r.minX * scale)..<min(width, Int(r.maxX * scale)) {
                let i = (y * width + x) * 4
                let distances = colors.map { c in
                    hypot(hypot(Double(bytes[i]) - Double(c >> 16 & 0xFF), Double(bytes[i + 1]) - Double(c >> 8 & 0xFF)), Double(bytes[i + 2]) - Double(c & 0xFF))
                }
                if let nearest = distances.indices.min(by: { distances[$0] < distances[$1] }), distances[nearest] < 60 { counts[nearest] += 1 }
            }
        }
        return counts
    }

    /// Mean Rec. 709 luma, 0 to 255, over a 2 × 2 pt square centred on p.
    func luma(at p: CGPoint) -> Double {
        let x0 = Int(((p.x - area.minX - 1) * scale).rounded()), y0 = Int(((p.y - area.minY - 1) * scale).rounded())
        let side = max(1, Int((2 * scale).rounded()))
        var sum = 0.0, n = 0
        for y in max(0, y0)..<min(height, y0 + side) {
            for x in max(0, x0)..<min(width, x0 + side) {
                let i = (y * width + x) * 4
                sum += 0.2126 * Double(bytes[i]) + 0.7152 * Double(bytes[i + 1]) + 0.0722 * Double(bytes[i + 2])
                n += 1
            }
        }
        return n == 0 ? -1 : sum / Double(n)
    }
}

extension CGDisplayCount {
    static var active: Int {
        var n: CGDisplayCount = 0
        CGGetActiveDisplayList(0, nil, &n)
        return Int(n)
    }
}
