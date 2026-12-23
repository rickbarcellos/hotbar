import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// A file or folder the tray holds by its address. The app it's dropped on reads the original there, so Hotbar only asks
/// macOS whether it's in place, and never opens it, lists it or looks at the folders around it.
public struct TrayFile: Hashable, Sendable {
    /// Why it can't be dragged out right now. Either can pass, so the tray looks again.
    public enum Problem: Sendable {
        /// Moved, deleted, or on a disk that was ejected.
        case missing
        /// In a cloud folder, with its contents only online.
        case notDownloaded
    }

    public let url: URL
    public let problem: Problem?

    /// Looks once, now.
    public init(at url: URL) {
        self.url = url
        problem = Self.problem(at: url)
    }

    private static func problem(at url: URL) -> Problem? {
        var info = stat()
        let failure = withoutDownloading { lstat(url.path, &info) == 0 ? 0 : errno }
        switch failure {
        case 0: return isOnlyOnline(info) ? .notDownloaded : nil
        case ENOENT, ENOTDIR: return .missing
        case EDEADLK: return .notDownloaded
        // macOS won't say. The app it's dropped on may still be allowed to read it.
        default: return nil
        }
    }

    private static func isOnlyOnline(_ info: stat) -> Bool {
        #if canImport(Darwin)
        isOnlyOnline(flags: info.st_flags)
        #else
        false
        #endif
    }

    #if canImport(Darwin)
    public static func isOnlyOnline(flags: UInt32) -> Bool { flags & UInt32(SF_DATALESS) != 0 }
    #endif

    /// Passing through a cloud folder that isn't on this Mac normally downloads its list of files and waits. In here it
    /// fails at once.
    private static func withoutDownloading<Result>(_ body: () -> Result) -> Result {
        #if canImport(Darwin)
        let kind = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let before = getiopolicy_np(kind, IOPOL_SCOPE_THREAD)
        setiopolicy_np(kind, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { setiopolicy_np(kind, IOPOL_SCOPE_THREAD, before) }
        #endif
        return body()
    }
}
