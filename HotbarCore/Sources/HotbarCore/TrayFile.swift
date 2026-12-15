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
                guard !source.matches(output.info), try source.read() == output.read() else { return false }
                let original = try source.current()
                let copy = try output.current()
                return original.metadata.allSatisfy { copy.metadata[$0.key] == $0.value }
            } catch {
                return false
            }
        }
    }

    public let url: URL
    private let file: FileHandle
    private let info: stat
    private let metadata: [String: Data]

    public init(url: URL) throws {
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
        self.url = url
        file = handle
        info = opened
        metadata = try Self.attributes(of: handle)
    }

    public func copy(to destination: URL) throws -> Receipt {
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
              try Self.attributes(of: output) == metadata, try Self.read(output, size: info.st_size) == bytes,
              try current().metadata == metadata, ownsStage(),
              linkat(parent, stage, parent, name, 0) == 0 else { throw Failure.refused }
        return output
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
            guard result == 0 else { throw Failure.refused }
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

    private func current() throws -> TrayFile {
        let current = try TrayFile(url: url)
        let item = current.info
        #if canImport(Darwin)
        let modified = (info.st_mtimespec, item.st_mtimespec)
        let changed = (info.st_ctimespec, item.st_ctimespec)
        #else
        let modified = (info.st_mtim, item.st_mtim)
        let changed = (info.st_ctim, item.st_ctim)
        #endif
        guard matches(item), item.st_size == info.st_size, item.st_mode == info.st_mode, item.st_gid == info.st_gid,
              Self.equal(modified), Self.equal(changed) || current.metadata.count > metadata.count,
              metadata.allSatisfy({ current.metadata[$0.key] == $0.value }) else { throw Failure.refused }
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

    private static func attributes(of file: FileHandle) throws -> [String: Data] {
        #if canImport(Darwin)
        let fd = file.fileDescriptor
        var names = [CChar](repeating: 0, count: 4096)
        let length = flistxattr(fd, &names, names.count, 0)
        guard length >= 0, length <= names.count else { throw Failure.refused }
        var result: [String: Data] = [:]
        var remaining = 64 * 1024
        for key in names.prefix(length).split(separator: 0) {
            let name = String(decoding: key.map(UInt8.init(bitPattern:)), as: UTF8.self)
            guard name.hasPrefix("com.apple.metadata:") || [
                "com.apple.FinderInfo", "com.apple.quarantine", "com.apple.provenance",
                "com.apple.lastuseddate#PS", "com.apple.TextEncoding"
            ].contains(name) else { throw Failure.refused }
            let size = fgetxattr(fd, name, nil, 0, 0, 0)
            guard size >= 0, size <= remaining else { throw Failure.refused }
            var value = Data(count: size)
            let count = value.withUnsafeMutableBytes { fgetxattr(fd, name, $0.baseAddress, $0.count, 0, 0) }
            guard count == size else { throw Failure.refused }
            result[name] = value
            remaining -= size
        }
        return result
        #else
        return [:]
        #endif
    }

    private static func accepts(_ info: stat) -> Bool {
        #if canImport(Darwin)
        guard info.st_flags == 0 else { return false }
        #endif
        return info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) && info.st_mode & 0o7111 == 0
            && info.st_nlink == 1 && info.st_uid == geteuid() && (0...16 * 1024 * 1024).contains(info.st_size)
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
        let flags = O_DIRECTORY | O_RDONLY | O_CLOEXEC | O_NOFOLLOW
        var folder = try handle(open("/", flags))
        var location = URL(fileURLWithPath: "/", isDirectory: true)
        for part in parts.dropLast() {
            let name = String(part)
            let lower = name.lowercased()
            guard !["cloudstorage", "mobile documents", "fileprovider", ".fileprovider",
                    "icloud drive", "com~apple~clouddocs"].contains(lower),
                  !lower.hasPrefix("dropbox"), !lower.hasPrefix("onedrive"), !lower.hasPrefix("google drive"),
                  !lower.hasPrefix("googledrive"), !lower.hasPrefix("icloud~") else { throw Failure.refused }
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
            .volumeIsLocalKey, .isUbiquitousItemKey, .isAliasFileKey, .isPackageKey
        ]), values.volumeIsLocal == true, values.isUbiquitousItem != true,
            values.isAliasFile != true, values.isPackage != true else { throw Failure.refused }
        #endif
    }
}
