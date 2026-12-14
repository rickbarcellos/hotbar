import AppKit

let bundle = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).resolvingSymlinksInPath()
let identifier = "app.hotbar.Hotbar"
guard NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty else { exit(1) }
let config = NSWorkspace.OpenConfiguration()
config.createsNewApplicationInstance = true
let pid: pid_t? = await withCheckedContinuation { continuation in
    NSWorkspace.shared.openApplication(at: bundle, configuration: config) { running, _ in
        continuation.resume(returning: running?.processIdentifier)
    }
}
guard let pid, let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == identifier,
      app.bundleURL?.resolvingSymlinksInPath().path == bundle.path else { exit(1) }
var visible = false
for _ in 0..<100 {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    if app.isFinishedLaunching && windows.contains(where: { window in
        guard window[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier,
              window[kCGWindowLayer as String] as? Int == 0,
              let bounds = window[kCGWindowBounds as String] as? [String: Any] else { return false }
        return (bounds["Width"] as? Double ?? 0) > 300 && (bounds["Height"] as? Double ?? 0) > 200
    }) {
        visible = true
        break
    }
    try await Task.sleep(for: .milliseconds(100))
}
guard app.terminate(), visible else { exit(1) }
for _ in 0..<50 where !app.isTerminated { try await Task.sleep(for: .milliseconds(100)) }
guard app.isTerminated else { exit(1) }
