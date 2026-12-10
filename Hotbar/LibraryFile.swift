import Foundation
import HotbarCore
import os
import Synchronization

/// `library.json` in `~/Library/Application Support/Hotbar/`, or the file `HOTBAR_LIBRARY` names (E2E fixtures, the bench),
/// with `library.backup.json` beside it: the last file that parsed cleanly.
enum LibraryFile {
    nonisolated static let log = Logger(subsystem: "app.hotbar.Hotbar", category: "library")

    struct Loaded {
        let library: Library
        /// Nil when this run must never write: a newer Hotbar's library, or an unreadable one that couldn't be moved aside.
        let writer: LibraryWriter?
        let notice: LibraryLoadPlan.Notice?
        /// Where an unreadable library was moved, for Show File.
        let kept: URL?
        /// No library and no backup, and nothing went wrong: first run, which onboarding asks about.
        let fresh: Bool
    }

    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["HOTBAR_LIBRARY"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return URL.applicationSupportDirectory.appending(path: "Hotbar/library.json")
    }

    static func backup(of url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: url.deletingPathExtension().lastPathComponent + ".backup.json")
    }

    /// Reads the library and its backup and carries out LibraryLoadPlan: an unreadable file is renamed aside and kept,
    /// never overwritten. Nothing else here writes; the first edit does.
    static func load() -> Loaded {
        let url = url, backupURL = backup(of: url)
        let primary = read(url), backup = read(backupURL)
        let plan = LibraryLoadPlan(primary: primary.read, backup: backup.read)
        var writable = !plan.readOnly
        var kept: URL?
        if plan.renamePrimary {
            kept = keepAside(url)
            if kept == nil { writable = false }
        }
        if plan.renameBackup, keepAside(backupURL) == nil { writable = false }
        let library: Library, lastGood: Data?
        switch (plan.source, primary.read, backup.read) {
        case let (.primary, .decoded(decoded), _):
            (library, lastGood) = (decoded.library, primary.data)
        case let (.backup, _, .decoded(decoded)):
            (library, lastGood) = (decoded.library, backup.data)
        case (.firstLaunch, _, _) where plan.notice == nil:
            (library, lastGood) = (Onboarding.startingLibrary(), nil)
        default:
            (library, lastGood) = (.firstLaunch(dockApps: dockApps()), nil)
        }
        if let notice = plan.notice {
            log.error("\(url.path): \(String(describing: notice)), loaded \(String(describing: plan.source)), kept \(kept?.path ?? "-")")
        }
        return Loaded(library: library, writer: writable ? LibraryWriter(url: url, backup: backupURL, lastGood: lastGood) : nil,
                      notice: plan.notice, kept: kept, fresh: plan.source == .firstLaunch && plan.notice == nil)
    }

    private static func read(_ url: URL) -> (read: LibraryRead, data: Data?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (.missing, nil) }
        guard let data = try? Data(contentsOf: url) else { return (.failed(.malformed), nil) }
        do {
            return (.decoded(try LibraryCodec.decode(data)), data)
        } catch {
            return (.failed(error), nil)
        }
    }

    /// library.json becomes library-unreadable-20261209-164205.json beside it, with -2, -3 when taken.
    private static func keepAside(_ url: URL) -> URL? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        let stem = url.deletingPathExtension().lastPathComponent + "-unreadable-" + format.string(from: Date())
        for n in 1...99 {
            let target = url.deletingLastPathComponent().appending(path: (n == 1 ? stem : "\(stem)-\(n)") + ".json")
            guard !FileManager.default.fileExists(atPath: target.path) else { continue }
            do {
                try FileManager.default.moveItem(at: url, to: target)
                return target
            } catch {
                log.error("Can't move \(url.path) aside: \(error.localizedDescription)")
                return nil
            }
        }
        return nil
    }

    static func dockApps() -> [AppRef] {
        DockApps.parse(UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-apps") ?? [])
    }
}

/// Writes the library off the main actor after every edit, so no write lands on the open or flip path and no timer
/// runs. Each write first puts the previous good file in the backup, then replaces the library with a temporary file
/// and a rename, so a crash leaves one whole file or the other. A snapshot queued behind a newer one is skipped.
nonisolated final class LibraryWriter: @unchecked Sendable {
    private let url: URL
    private let backup: URL
    private let queue = DispatchQueue(label: "app.hotbar.library-writer", qos: .utility)
    private let latest = Mutex<UInt64>(0)
    /// The bytes of the file on disk now, which parsed at launch or were written by this run. Only touched on queue.
    private var lastGood: Data?

    init(url: URL, backup: URL, lastGood: Data?) {
        self.url = url
        self.backup = backup
        self.lastGood = lastGood
    }

    /// done runs on the main queue with the error, or nil once the file is on disk.
    func save(_ library: Library, done: @escaping @MainActor (Error?) -> Void) {
        let generation = latest.withLock { value in
            value += 1
            return value
        }
        queue.async { [self] in
            guard generation == latest.withLock({ $0 }) else { return }
            let result: Error?
            do {
                let data = try LibraryCodec.encode(library)
                if data != lastGood {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if let lastGood { try lastGood.write(to: backup, options: .atomic) }
                    try data.write(to: url, options: .atomic)
                    lastGood = data
                }
                result = nil
            } catch {
                LibraryFile.log.error("Saving \(self.url.path) failed: \(error.localizedDescription)")
                result = error
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
        }
    }

    /// Waits for the write in flight, for quitting.
    func flush() {
        queue.sync {}
    }
}
