import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public final class TrayFile: Sendable {
    public enum Failure: Error {
        case refused
        case unverified
    }

    public struct Receipt: Sendable {
        fileprivate let source: TrayFile
        fileprivate let output: TrayFile

        public func verified() -> Bool {
            do {
                return try TrayFile.withoutDownloading {
                    guard !source.matches(output.info), try source.read() == output.read() else { return false }
                    let original = try source.current()
                    let copy = try output.current()
                    return TrayFile.keepsQuarantine(of: original.metadata, in: copy.metadata)
                }
            } catch {
                return false
            }
        }
    }

    private static let maximumSize = 16 * 1024 * 1024
    private static let quarantine = "com.apple.quarantine"

    public let url: URL
    private let file: FileHandle
    private let info: stat
    /// The attributes a copy carries over when macOS allows it. Only quarantine is required on the copy: macOS adds and
    /// rewrites the others by itself, and refuses to set some.
    private let metadata: [String: Data]

    public init(url: URL) throws {
        self.url = url
        (file, info, metadata) = try Self.withoutDownloading {
            let folder = try Self.parent(of: url)
            let name = url.lastPathComponent
            var before = stat()
            guard fstatat(folder.fileDescriptor, name, &before, AT_SYMLINK_NOFOLLOW) == 0,
                  Self.accepts(before) else { throw Failure.refused }
            try Self.checkLocal(url)
            let handle = try Self.handle(openat(folder.fileDescriptor, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK))
            let opened = try Self.status(handle)
            guard Self.accepts(opened), opened.st_dev == before.st_dev, opened.st_ino == before.st_ino else {
                throw Failure.refused
            }
            return (handle, opened, try Self.attributes(of: handle))
        }
    }

    public func copy(to destination: URL) throws -> Receipt {
        try Self.withoutDownloading {
            guard destination.lastPathComponent == url.lastPathComponent else { throw Failure.refused }
            let original = try current()
            let folder = try Self.parent(of: destination)
            let published = try original.publish(in: folder, to: destination)
            guard let output = try? TrayFile(url: destination), let item = try? Self.status(published),
                  output.matches(item) else { throw Failure.unverified }
            let receipt = Receipt(source: original, output: output)
            guard receipt.verified() else { throw Failure.unverified }
            return receipt
        }
    }

    /// Touching a cloud file whose contents aren't on this Mac normally downloads it and waits. In here it fails at once.
    private static func withoutDownloading<Result>(_ body: () throws -> Result) rethrows -> Result {
        #if canImport(Darwin)
        let kind = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let before = getiopolicy_np(kind, IOPOL_SCOPE_THREAD)
        setiopolicy_np(kind, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { setiopolicy_np(kind, IOPOL_SCOPE_THREAD, before) }
        #endif
        return try body()
    }

    private func publish(in folder: FileHandle, to destination: URL) throws -> FileHandle {
        let parent = folder.fileDescriptor
        let name = destination.lastPathComponent
        var existing = stat()
        guard fstatat(parent, name, &existing, AT_SYMLINK_NOFOLLOW) < 0, errno == ENOENT else { throw Failure.refused }
        let stage = ".tray-\(UUID().uuidString)"
        let output = try Self.handle(openat(parent, stage, O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC | O_RDWR, 0o600))
        func ownsStage() -> Bool {
            var item = stat()
            guard let created = try? Self.status(output), fstatat(parent, stage, &item, AT_SYMLINK_NOFOLLOW) == 0 else {
                return false
            }
            return item.st_dev == created.st_dev && item.st_ino == created.st_ino
        }
        defer {
            if ownsStage() { _ = unlinkat(folder.fileDescriptor, stage, 0) }
        }
        let bytes = try read()
        do {
            try output.write(contentsOf: bytes)
            try copyMetadata(to: output)
            try output.synchronize()
        } catch {
            throw Failure.refused
        }
        let written = try Self.status(output)
        let actual = try Self.status(Self.parent(of: destination))
        let expected = try Self.status(folder)
        guard actual.st_dev == expected.st_dev, actual.st_ino == expected.st_ino, Self.accepts(written),
              written.st_mode == info.st_mode, written.st_uid == info.st_uid, written.st_gid == info.st_gid,
              try Self.keepsQuarantine(of: current().metadata, in: Self.attributes(of: output)),
              try Self.read(output, size: info.st_size) == bytes, ownsStage(),
              Self.publish(stage, as: name, in: parent) else { throw Failure.refused }
        return output
    }

    /// Never replaces a file. A rename, because iCloud doesn't sync a file while it has a second hard link.
    private static func publish(_ stage: String, as name: String, in folder: Int32) -> Bool {
        #if canImport(Darwin)
        renameatx_np(folder, stage, folder, name, UInt32(RENAME_EXCL)) == 0
        #else
        linkat(folder, stage, folder, name, 0) == 0
        #endif
    }

    private func copyMetadata(to output: FileHandle) throws {
        if try Self.status(output).st_gid != info.st_gid {
            guard fchown(output.fileDescriptor, uid_t.max, info.st_gid) == 0 else { throw Failure.refused }
        }
        #if canImport(Darwin)
        let security = copyfile_flags_t(COPYFILE_ACL | COPYFILE_STAT)
        guard fcopyfile(file.fileDescriptor, output.fileDescriptor, nil, security) == 0 else {
            throw Failure.refused
        }
        for (name, value) in metadata {
            let result = value.withUnsafeBytes {
                fsetxattr(output.fileDescriptor, name, $0.baseAddress, $0.count, 0, 0)
            }
            guard result == 0 || name != Self.quarantine else { throw Failure.refused }
        }
        var times = [info.st_atimespec, info.st_mtimespec]
        #else
        guard fchmod(output.fileDescriptor, info.st_mode & 0o777) == 0 else { throw Failure.refused }
        var times = [info.st_atim, info.st_mtim]
        #endif
        guard futimens(output.fileDescriptor, &times) == 0 else { throw Failure.refused }
    }

    private func matches(_ other: stat) -> Bool {
        info.st_dev == other.st_dev && info.st_ino == other.st_ino
    }

    private static func keepsQuarantine(of original: [String: Data], in copy: [String: Data]) -> Bool {
        original[quarantine] == nil || copy[quarantine] != nil
    }

    /// The same file with the same contents. Its change time and attributes are left out, because macOS moves both when
    /// it adds an attribute to a held file, as it does at a drop.
    private func current() throws -> TrayFile {
        let current = try TrayFile(url: url)
        let item = current.info
        #if canImport(Darwin)
        let modified = (info.st_mtimespec, item.st_mtimespec)
        #else
        let modified = (info.st_mtim, item.st_mtim)
        #endif
        guard matches(item), item.st_size == info.st_size, item.st_mode == info.st_mode, item.st_gid == info.st_gid,
              Self.equal(modified) else { throw Failure.refused }
        return current
    }

    private static func equal(_ times: (timespec, timespec)) -> Bool {
        times.0.tv_sec == times.1.tv_sec && times.0.tv_nsec == times.1.tv_nsec
    }

    private func read() throws -> Data {
        try Self.read(file, size: info.st_size)
    }

    private static func read(_ handle: FileHandle, size: off_t) throws -> Data {
        var bytes = Data(count: Int(size) + 1)
        let count = bytes.withUnsafeMutableBytes { buffer -> Int in
            guard let address = buffer.baseAddress else { return -1 }
            return pread(handle.fileDescriptor, address, buffer.count, 0)
        }
        guard count == size else { throw Failure.refused }
        bytes.count = count
        return bytes
    }

    private static func handle(_ descriptor: Int32) throws -> FileHandle {
        guard descriptor >= 0 else { throw Failure.refused }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private static func status(_ file: FileHandle) throws -> stat {
        var result = stat()
        guard fstat(file.fileDescriptor, &result) == 0 else { throw Failure.refused }
        return result
    }

    /// Only the attributes a copy carries. Any other name is skipped, so it can't make a file unavailable.
    private static func attributes(of file: FileHandle) throws -> [String: Data] {
        #if canImport(Darwin)
        let fd = file.fileDescriptor
        let needed = flistxattr(fd, nil, 0, 0)
        guard needed >= 0 else { throw Failure.refused }
        var names = [CChar](repeating: 0, count: needed + 4096)
        let length = flistxattr(fd, &names, names.count, 0)
        guard length >= 0 else { throw Failure.refused }
        var result: [String: Data] = [:]
        for key in names.prefix(length).split(separator: 0) {
            let name = String(decoding: key.map(UInt8.init(bitPattern:)), as: UTF8.self)
            guard name.hasPrefix("com.apple.metadata:") || [
                quarantine, "com.apple.FinderInfo", "com.apple.ResourceFork", "com.apple.provenance",
                "com.apple.lastuseddate#PS", "com.apple.TextEncoding"
            ].contains(name) else { continue }
            if let value = value(of: name, in: fd) {
                result[name] = value
            } else if name == quarantine {
                throw Failure.refused
            }
        }
        return result
        #else
        return [:]
        #endif
    }

    #if canImport(Darwin)
    private static func value(of name: String, in fd: Int32) -> Data? {
        let size = fgetxattr(fd, name, nil, 0, 0, 0)
        guard (0...maximumSize).contains(size) else { return nil }
        var value = Data(count: size)
        let count = value.withUnsafeMutableBytes { fgetxattr(fd, name, $0.baseAddress, $0.count, 0, 0) }
        return count == size ? value : nil
    }
    #endif

    #if canImport(Darwin)
    /// macOS tracks a document once an app has saved versions of it, and every iCloud file. Its contents are as ordinary as
    /// any other's. A cloud file that isn't downloaded carries the dataless flag, and any other flag asks for care too.
    public static func isOrdinary(flags: UInt32) -> Bool {
        flags & ~UInt32(UF_TRACKED) == 0
    }
    #endif

    private static func accepts(_ info: stat) -> Bool {
        #if canImport(Darwin)
        guard isOrdinary(flags: info.st_flags) else { return false }
        #endif
        return info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) && info.st_mode & 0o7111 == 0
            && info.st_nlink == 1 && info.st_uid == geteuid() && (0...off_t(maximumSize)).contains(info.st_size)
    }

    private static func parent(of url: URL) throws -> FileHandle {
        let encoded = url.path(percentEncoded: true)
        guard url.isFileURL, url.baseURL == nil, (url.host ?? "").isEmpty, url.user == nil,
              url.password == nil, url.port == nil, url.query == nil, url.fragment == nil, !url.hasDirectoryPath,
              !encoded.lowercased().contains("%2f"), let decoded = encoded.removingPercentEncoding, decoded == url.path,
              decoded.hasPrefix("/"), !decoded.utf8.contains(0) else { throw Failure.refused }
        #if canImport(Darwin)
        let path = systemPath(decoded)
        #else
        let path = decoded
        #endif
        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0 != "~" }),
              parts.last.map(String.init) == url.lastPathComponent, !url.lastPathComponent.hasPrefix(".") else {
            throw Failure.refused
        }
        #if canImport(Darwin)
        let manager = FileManager.default
        guard path.hasPrefix(manager.homeDirectoryForCurrentUser.path + "/")
                || path.hasPrefix(systemPath(manager.temporaryDirectory.resolvingSymlinksInPath().path) + "/")
                || path.hasPrefix("/private/tmp/") else { throw Failure.refused }
        #endif
        #if canImport(Darwin)
        // Passing through a folder needs no right to list it. macOS denies listing Mail's and Messages' folders, even for
        // a file dropped from them.
        let access = O_SEARCH
        #else
        let access = O_RDONLY
        #endif
        let flags = O_DIRECTORY | access | O_CLOEXEC | O_NOFOLLOW
        var folder = try handle(open("/", flags))
        var location = URL(fileURLWithPath: "/", isDirectory: true)
        for part in parts.dropLast() {
            let name = String(part)
            let lower = name.lowercased()
            guard !["cloudstorage", "fileprovider", ".fileprovider"].contains(lower),
                  !lower.hasPrefix("dropbox"), !lower.hasPrefix("onedrive"), !lower.hasPrefix("google drive"),
                  !lower.hasPrefix("googledrive") else { throw Failure.refused }
            folder = try handle(openat(folder.fileDescriptor, name, flags))
            location.appendPathComponent(name, isDirectory: true)
            try checkLocal(location)
        }
        return folder
    }

    #if canImport(Darwin)
    private static func systemPath(_ path: String) -> String {
        path.hasPrefix("/var/folders/") || path.hasPrefix("/tmp/") ? "/private" + path : path
    }
    #endif

    private static func checkLocal(_ url: URL) throws {
        guard !["app", "appex", "bundle", "framework", "pkg", "plugin", "rtfd", "icloud",
                "xcodeproj", "xcworkspace", "photoslibrary"].contains(url.pathExtension.lowercased()) else {
            throw Failure.refused
        }
        #if canImport(Darwin)
        let location = URL(fileURLWithPath: systemPath(url.path), isDirectory: url.hasDirectoryPath)
        guard let values = try? location.resourceValues(forKeys: [
            .volumeIsLocalKey, .isAliasFileKey, .isPackageKey
        ]), values.volumeIsLocal == true, values.isAliasFile != true, values.isPackage != true else { throw Failure.refused }
        #endif
    }
}
