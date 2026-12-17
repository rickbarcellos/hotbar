import AppKit
import ApplicationServices

struct ProbeResult: Encodable {
    let target: String
    var launched = false
    var parked = false
    var released = false
    var copied = false
    var identical = false
    var survived = false
    var stage = ""
    var error: String?
}

extension ReleaseControls {
    func finderWindow(_ folder: URL) async throws -> AXUIElement {
        guard NSWorkspace.shared.open(folder) else { throw Stop.launch }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
                let element = AXUIElementCreateApplication(finder.processIdentifier)
                let windows: [AXUIElement] = get(element, kAXWindowsAttribute) ?? []
                let named = windows.filter { (get($0, kAXTitleAttribute) as String?) == folder.lastPathComponent }
                if named.count == 1 { return named[0] }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Stop.missing
    }

    func place(_ window: AXUIElement) async throws -> CGRect {
        var origin = CGPoint(x: 0, y: 530)
        var size = CGSize(width: 1024, height: 175)
        if let value = AXValueCreate(.cgPoint, &origin) {
            print("DETAIL finder position", AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value).rawValue)
        }
        if let value = AXValueCreate(.cgSize, &size) {
            print("DETAIL finder size", AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value).rawValue)
        }
        try await Task.sleep(for: .milliseconds(500))
        guard let box = frame(window) else { throw Stop.missing }
        print("DETAIL finder frame", Int(box.minX), Int(box.minY), Int(box.width), Int(box.height))
        return box
    }

    func dragOut(to end: CGPoint, _ input: Input) async throws {
        try await input.press(Fixture.toggle)
        _ = try await until { shelfFrame }
        let row = try await until { rowFrame }
        _ = try await until { try trayHolds(Fixture.file) ? () : nil }
        let label = try await until { try trayLabel() }
        let start = CGPoint(x: label.minX - 15, y: label.midY)
        guard row.insetBy(dx: 4, dy: 4).contains(start) else { throw Stop.unsupported }
        try await input.glide(to: start, dragging: false)
        try input.mouse(.leftMouseDown, at: start)
        var holding = true
        defer {
            if holding { try? input.mouse(.leftMouseUp, at: input.pointer) }
        }
        try await Task.sleep(for: .milliseconds(150))
        try await input.glide(to: CGPoint(x: start.x + 30, y: start.y), dragging: true, seconds: 0.1)
        try await input.glide(to: end, dragging: true, seconds: 0.4)
        try await Task.sleep(for: .milliseconds(300))
        try input.mouse(.leftMouseUp, at: end)
        holding = false
    }
}

@main @MainActor
enum TrayProbe {
    static func main() {
        _ = NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            exit(await run())
        }
        NSApplication.shared.run()
    }

    static func same(_ copy: URL, _ source: URL) -> Bool {
        guard let left = try? Data(contentsOf: copy), let right = try? Data(contentsOf: source) else { return false }
        return !left.isEmpty && left == right
    }

    static func run() async -> Int32 {
        let arguments = CommandLine.arguments
        guard arguments.count == 4, ["finder", "receiver"].contains(arguments[3]) else { return 64 }
        let location = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let source = folder.appending(path: "source").appending(path: Fixture.file)
        let destination = arguments[3] == "finder"
            ? folder.appending(path: "drop-" + folder.lastPathComponent, directoryHint: .isDirectory)
            : folder.appending(path: "out", directoryHint: .isDirectory)
        var result = ProbeResult(target: arguments[3])
        var running: NSRunningApplication?
        var controls: ReleaseControls?
        var finder: AXUIElement?
        do {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            let app = try await NSWorkspace.shared.openApplication(at: location, configuration: configuration)
            running = app
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while !app.isFinishedLaunching || !app.isActive {
                guard !app.isTerminated, ContinuousClock.now < deadline else {
                    let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
                    Swift.print("LAUNCH finished=\(app.isFinishedLaunching) active=\(app.isActive) front=\(front)")
                    throw ReleaseControls.Stop.launch
                }
                try await Task.sleep(for: .milliseconds(60))
            }
            try await Task.sleep(for: .milliseconds(800))
            result.launched = true
            let ui = try ReleaseControls(app: app, location: location, portuguese: false) {}
            controls = ui
            let input = try Input()
            let rig = try TrayRig(folder: folder)
            try await ui.park(rig, input)
            result.parked = true
            if arguments[3] == "receiver" {
                rig.target.orderFrontRegardless()
                try await Task.sleep(for: .milliseconds(400))
                try await ui.dragOut(to: rig.point(rig.target), input)
            } else {
                let window = try await ui.finderWindow(destination)
                let box = try await ui.place(window)
                let bottom = min(box.maxY, 700)
                try await ui.dragOut(to: CGPoint(x: box.midX, y: bottom - 30), input)
                finder = window
            }
            result.released = true
            let landed = destination.appending(path: Fixture.file)
            let waited = ContinuousClock.now.advanced(by: .seconds(12))
            while ContinuousClock.now < waited, !app.isTerminated, !same(landed, source) {
                try await Task.sleep(for: .milliseconds(100))
            }
            try await Task.sleep(for: .seconds(3))
        } catch {
            result.error = String(describing: error)
        }
        result.stage = controls?.stage ?? "launch"
        let landed = destination.appending(path: Fixture.file)
        result.copied = FileManager.default.fileExists(atPath: landed.path)
        result.identical = same(landed, source)
        if let app = running {
            result.survived = !app.isTerminated && NSRunningApplication(processIdentifier: app.processIdentifier) != nil
        }
        if let data = try? JSONEncoder().encode(result) {
            Swift.print("RESULT", String(decoding: data, as: UTF8.self))
        }
        if let window = finder {
            _ = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        }
        if let app = running, !app.isTerminated { _ = app.terminate() }
        if let ui = controls, let app = running {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !app.isTerminated, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            do {
                try ui.present()
                Swift.print("IDENTITY none")
            } catch {
                Swift.print("IDENTITY", ReleaseControls.failedIdentity?.rawValue ?? "unset", error)
            }
        }
        return 0
    }
}
