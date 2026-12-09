import Foundation

/// One library file as read at launch.
public enum LibraryRead: Hashable, Sendable {
    case missing
    case decoded(LibraryCodec.Decoded)
    case failed(LibraryCodec.DecodeError)
}

/// What launch does with `library.json` and its backup (architecture.md, Data and ownership). A file this version can't
/// read is never overwritten: an unreadable one is renamed aside and kept, and a newer Hotbar's file makes the whole run
/// read-only. The user hears about anything that touched their library.
public struct LibraryLoadPlan: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case primary, backup
        /// The Dock's apps, as on a first launch.
        case firstLaunch
    }

    public enum Notice: Hashable, Sendable {
        /// The library was unreadable: it is kept under another name and the backup loaded.
        case restored
        /// The library was unreadable and there was no usable backup: it is kept, and the Dock's apps stand in.
        case startedOver
        /// A newer Hotbar wrote the library: nothing is saved this run.
        case readOnly
    }

    public let source: Source
    public let renamePrimary: Bool
    public let renameBackup: Bool
    public let readOnly: Bool
    public let notice: Notice?

    public init(primary: LibraryRead, backup: LibraryRead) {
        let backupReadable: LibraryCodec.Decoded? = if case let .decoded(d) = backup { d } else { nil }
        let backupBroken = if case .failed = backup { true } else { false }
        switch primary {
        case let .decoded(decoded):
            source = .primary
            readOnly = decoded.isReadOnly
            renamePrimary = false
            renameBackup = backupBroken && !readOnly
            notice = readOnly ? .readOnly : nil
        case .missing:
            source = backupReadable == nil ? .firstLaunch : .backup
            readOnly = backupReadable?.isReadOnly ?? false
            renamePrimary = false
            renameBackup = backupBroken
            notice = readOnly ? .readOnly : nil
        case .failed(.newerSchema):
            source = backupReadable == nil ? .firstLaunch : .backup
            readOnly = true
            renamePrimary = false
            renameBackup = false
            notice = .readOnly
        case .failed:
            source = backupReadable == nil ? .firstLaunch : .backup
            readOnly = backupReadable?.isReadOnly ?? false
            renamePrimary = true
            renameBackup = backupBroken
            notice = backupReadable == nil ? .startedOver : .restored
        }
    }
}
