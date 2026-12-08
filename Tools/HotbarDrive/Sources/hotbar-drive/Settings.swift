import Foundation

/// The user settings a run may change. Every run records one before it starts and puts it back on exit.
nonisolated struct Snapshot: Codable, Equatable, Sendable {
    var orientation: Int32
    var pinning: Int32
    var autohide: Bool
    var magnification: Bool
    var stageManager: Bool

    var edge: DockEdge {
        switch orientation {
        case 3: .left
        case 4: .right
        default: .bottom
        }
    }

    static func orientation(_ edge: DockEdge) -> Int32 {
        switch edge {
        case .bottom: 2
        case .left: 3
        case .right: 4
        }
    }

    var json: [String: Any] {
        ["dock_orientation": edge.rawValue, "dock_pinning": pinning, "dock_autohide": autohide,
         "dock_magnification": magnification, "stage_manager": stageManager]
    }
}

/// Dock settings through HIServices' CoreDock calls, which System Settings uses: they apply live without
/// restarting the Dock. Stage Manager through its WindowManager preference.
nonisolated enum Settings {
    private typealias GetBool = @convention(c) () -> DarwinBoolean
    private typealias SetBool = @convention(c) (DarwinBoolean) -> Void
    private typealias GetOrientation = @convention(c) (UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Void
    private typealias SetOrientation = @convention(c) (Int32, Int32) -> Void
    nonisolated(unsafe) private static let hi = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices", RTLD_NOW)

    private static func fn<T>(_ name: String, _ type: T.Type) -> T {
        guard let p = dlsym(hi, name) else { fatalError("HIServices is missing \(name)") }
        return unsafeBitCast(p, to: type)
    }

    static func read() -> Snapshot {
        var o: Int32 = 0, p: Int32 = 0
        fn("CoreDockGetOrientationAndPinning", GetOrientation.self)(&o, &p)
        CFPreferencesAppSynchronize("com.apple.WindowManager" as CFString)
        let sm = CFPreferencesCopyAppValue("GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString) as? Bool ?? false
        return Snapshot(orientation: o, pinning: p,
                        autohide: fn("CoreDockGetAutoHideEnabled", GetBool.self)().boolValue,
                        magnification: fn("CoreDockIsMagnificationEnabled", GetBool.self)().boolValue,
                        stageManager: sm)
    }

    /// Converges the live settings to target, touching only what differs. Returns the names it changed.
    @discardableResult
    static func apply(_ target: Snapshot) -> [String] {
        let now = read()
        var changed: [String] = []
        if now.orientation != target.orientation || now.pinning != target.pinning {
            fn("CoreDockSetOrientationAndPinning", SetOrientation.self)(target.orientation, target.pinning)
            changed.append("dock_orientation")
        }
        if now.autohide != target.autohide {
            fn("CoreDockSetAutoHideEnabled", SetBool.self)(DarwinBoolean(target.autohide))
            changed.append("dock_autohide")
        }
        if now.magnification != target.magnification {
            fn("CoreDockSetMagnificationEnabled", SetBool.self)(DarwinBoolean(target.magnification))
            changed.append("dock_magnification")
        }
        if now.stageManager != target.stageManager {
            CFPreferencesSetAppValue("GloballyEnabled" as CFString, target.stageManager as CFBoolean, "com.apple.WindowManager" as CFString)
            CFPreferencesAppSynchronize("com.apple.WindowManager" as CFString)
            changed.append("stage_manager")
        }
        return changed
    }
}
