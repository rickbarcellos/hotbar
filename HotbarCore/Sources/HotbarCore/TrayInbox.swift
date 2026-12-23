import Foundation

/// Where other apps make the files they promise at a drop, as Mail does with an attachment. A file stays here after it's
/// dragged out, because Finder may still be copying it, even after Hotbar quits.
public struct TrayInbox: Sendable {
    private let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// A new folder for one promised file, which only this user can open.
    public func newFolder() -> URL {
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// Removes what has been here for more than a day.
    public func tidy(now: Date = .now) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders {
            guard let filled = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(filled) > 24 * 60 * 60 else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
