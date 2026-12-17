import Foundation
import HotbarCore
import Testing
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

final class TrayFileTests {
    private let root: URL
    private let folder: URL
    private let source: URL
    private let output: URL
    private let bytes = Data([0, 1, 2, 255, 0])
    private let manager = FileManager.default

    init() throws {
        root = manager.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        folder = root.appendingPathComponent("Destination", isDirectory: true)
        source = root.appendingPathComponent("Example file.png", isDirectory: false)
        output = folder.appendingPathComponent(source.lastPathComponent, isDirectory: false)
        try #require(mkdir(root.path, 0o700) == 0)
        try #require(mkdir(folder.path, 0o700) == 0)
        try bytes.write(to: source, options: .withoutOverwriting)
    }

    deinit {
        try? manager.removeItem(at: root)
    }

    @Test func parkingOnlyHoldsAReferenceAndCopyPreservesTheOriginal() throws {
        let before = try manager.attributesOfItem(atPath: source.path)
        let file = try TrayFile(url: source)
        let sameURL = file.url == source
        #expect(sameURL)
        #expect(try manager.contentsOfDirectory(atPath: root.path).count == 2)
        #expect(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
        let receipt = try file.copy(to: output)
        #expect(receipt.verified())
        let originalIntact = try Data(contentsOf: source) == bytes
        let copiedBytes = try Data(contentsOf: output) == bytes
        #expect(originalIntact && copiedBytes)
        let after = try manager.attributesOfItem(atPath: source.path)
        let result = try manager.attributesOfItem(atPath: output.path)
        let inode = try #require(before[.systemFileNumber] as? NSNumber)
        #expect(after[.systemFileNumber] as? NSNumber == inode)
        #expect(result[.systemFileNumber] as? NSNumber != inode)
        #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
        #expect(result[.modificationDate] as? Date == before[.modificationDate] as? Date)
        #expect(result[.posixPermissions] as? NSNumber == before[.posixPermissions] as? NSNumber)
        #expect(result[.groupOwnerAccountID] as? NSNumber == before[.groupOwnerAccountID] as? NSNumber)
        #expect(try manager.contentsOfDirectory(atPath: folder.path).count == 1)
    }

    @Test(arguments: ["edited", "replaced", "removed", "linked"])
    func aStaleReferenceNeverPublishes(_ change: String) throws {
        let file = try TrayFile(url: source)
        switch change {
        case "edited": try Data([1, 2]).write(to: source)
        case "replaced": try bytes.write(to: source, options: .atomic)
        case "removed": try manager.removeItem(at: source)
        default: try manager.linkItem(at: source, to: root.appendingPathComponent("Second"))
        }
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: output) }
        #expect(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test(arguments: [true, false], [true, false])
    func receiptRechecksBothContentsAndIdentities(_ original: Bool, _ replace: Bool) throws {
        let receipt = try TrayFile(url: source).copy(to: output)
        let item = original ? source : output
        if replace {
            try bytes.write(to: item, options: .atomic)
        } else {
            try Data(bytes.reversed()).write(to: item)
        }
        #expect(!receipt.verified())
    }

    @Test func collisionsAreNotOverwrittenOrRenamedAndCanBeRetried() throws {
        let file = try TrayFile(url: source)
        let other = Data([42])
        try other.write(to: output)
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: output) }
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: source) }
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: folder.appendingPathComponent("Other.png")) }
        let intact = try Data(contentsOf: output) == other
        #expect(intact)
        #expect(try manager.contentsOfDirectory(atPath: folder.path).count == 1)
        try manager.removeItem(at: output)
        let receipt = try file.copy(to: output)
        #expect(receipt.verified())
    }

    @Test func simultaneousCopiesHaveOneWinner() async throws {
        let file = try TrayFile(url: source)
        let destination = output
        let results = await withTaskGroup(of: TrayFile.Receipt?.self) { group in
            for _ in 0..<8 {
                group.addTask { try? file.copy(to: destination) }
            }
            var receipts = [TrayFile.Receipt]()
            for await result in group {
                if let result { receipts.append(result) }
            }
            return receipts
        }
        #expect(results.count == 1)
        #expect(results.first?.verified() == true)
        #expect(try manager.contentsOfDirectory(atPath: folder.path).count == 1)
    }

    @Test func refusesSymlinksAtAnyLevelAndDoesNotFollowDanglingTargets() throws {
        let file = try TrayFile(url: source)
        let link = root.appendingPathComponent("Shortcut")
        try manager.createSymbolicLink(at: link, withDestinationURL: folder)
        let indirect = link.appendingPathComponent(source.lastPathComponent)
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: indirect) }
        try manager.createSymbolicLink(at: output, withDestinationURL: source)
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: output) }
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: output) }
        try manager.removeItem(at: output)
        let missing = root.appendingPathComponent("Missing")
        try manager.createSymbolicLink(at: output, withDestinationURL: missing)
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: output) }
        let targetExists = manager.fileExists(atPath: missing.path)
        #expect(!targetExists)
        try manager.removeItem(at: output)
        try bytes.write(to: output)
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: indirect) }
    }

    @Test(arguments: ["Sample.app", "Sample.bundle", "CloudStorage", "Mobile Documents", "OneDrive", "~", "com~apple~CloudDocs"])
    func refusesPackagesAndProviderFoldersAtEitherEnd(_ name: String) throws {
        let parent = root.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: parent, withIntermediateDirectories: false)
        let item = parent.appendingPathComponent(source.lastPathComponent)
        let file = try TrayFile(url: source)
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: item) }
        try bytes.write(to: item, options: .withoutOverwriting)
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: item) }
    }

    @Test func refusesNonlocalAndAmbiguousURLs() throws {
        let file = try TrayFile(url: source)
        for item in [source, output] {
            for text in [
                "file://remote.invalid\(item.path(percentEncoded: true))",
                item.absoluteString + "?query", item.absoluteString + "#fragment",
                item.absoluteString + "%00", item.absoluteString + "/",
                "https://example.invalid/file.png"
            ] {
                let url = try #require(URL(string: text))
                #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: url) }
                #expect(throws: TrayFile.Failure.refused) { try file.copy(to: url) }
            }
        }
        #expect(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func refusesTraversalEvenIfItWouldReachTheSameFile() throws {
        let file = try TrayFile(url: source)
        let input = try #require(URL(string: folder.absoluteString + "../Example%20file.png"))
        let destination = try #require(URL(string: folder.absoluteString + "./Example%20file.png"))
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: input) }
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: destination) }
        #expect(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func refusesDirectoriesSpecialFilesExecutablesAndOversizedFiles() throws {
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: folder) }
        try #require(mkfifo(output.path, 0o600) == 0)
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: output) }
        try #require(chmod(source.path, 0o700) == 0)
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: source) }
        try #require(chmod(source.path, 0o600) == 0)
        try #require(truncate(source.path, 16 * 1024 * 1024 + 1) == 0)
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: source) }
    }

    @Test(arguments: ["Archive.app", "Installer.pkg", "Placeholder.icloud"])
    func refusesPackageNamesEvenOnRegularFiles(_ name: String) throws {
        let item = root.appendingPathComponent(name)
        try bytes.write(to: item, options: .withoutOverwriting)
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: item) }
    }

    #if canImport(Darwin)
    @Test func finderTemporaryAliasUsesTheSameLocalFile() throws {
        let folder = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try #require(mkdir(folder.path, 0o700) == 0)
        defer { try? manager.removeItem(at: folder) }
        try #require(chown(folder.path, uid_t.max, getegid()) == 0)
        let url = folder.appendingPathComponent("Sample.png")
        try bytes.write(to: url, options: .withoutOverwriting)
        let alias = URL(fileURLWithPath: "/tmp/\(folder.lastPathComponent)/Sample.png")
        let item = try TrayFile(url: alias)
        let result = try item.copy(to: self.folder.appendingPathComponent("Sample.png"))
        #expect(result.verified())
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test func inheritedGroupMustBePreservedOrRefused() throws {
        let temporary = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try #require(mkdir(temporary.path, 0o700) == 0)
        defer { try? manager.removeItem(at: temporary) }
        let url = temporary.appendingPathComponent("Sample.png")
        try bytes.write(to: url, options: .withoutOverwriting)
        let item = try TrayFile(url: URL(fileURLWithPath: "/tmp/\(temporary.lastPathComponent)/Sample.png"))
        let target = folder.appendingPathComponent("Sample.png")
        let probe = folder.appendingPathComponent("GroupCheck")
        try Data().write(to: probe, options: .withoutOverwriting)
        var original = stat()
        var staged = stat()
        try #require(lstat(url.path, &original) == 0)
        try #require(lstat(probe.path, &staged) == 0)
        let canPreserve = staged.st_gid == original.st_gid || chown(probe.path, uid_t.max, original.st_gid) == 0
        try manager.removeItem(at: probe)
        if canPreserve {
            let result = try item.copy(to: target)
            #expect(result.verified())
            var copy = stat()
            try #require(lstat(target.path, &copy) == 0)
            #expect(copy.st_gid == original.st_gid)
        } else {
            #expect(throws: TrayFile.Failure.refused) { try item.copy(to: target) }
            #expect(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
        }
        var after = stat()
        try #require(lstat(url.path, &after) == 0)
        #expect(after.st_ino == original.st_ino)
        #expect(after.st_gid == original.st_gid)
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test func preservesQuarantineAddedBetweenParkingAndCopy() throws {
        let file = try TrayFile(url: source)
        let attribute = "com.apple.quarantine"
        let value = Data("0081;00000000;Test;".utf8)
        let result = value.withUnsafeBytes { setxattr(source.path, attribute, $0.baseAddress, $0.count, 0, 0) }
        try #require(result == 0)
        let receipt = try file.copy(to: output)
        #expect(receipt.verified())
        for item in [source, output] {
            var data = Data(count: value.count)
            let count = data.withUnsafeMutableBytes { getxattr(item.path, attribute, $0.baseAddress, $0.count, 0, 0) }
            let preserved = count == value.count && data == value
            #expect(preserved)
        }
        try #require(removexattr(output.path, attribute, 0) == 0)
        #expect(!receipt.verified())
    }

    @Test func refusesUnsupportedMetadataRatherThanStrippingIt() throws {
        let file = try TrayFile(url: source)
        let attribute = "org.example.unsupported"
        var value: UInt8 = 1
        let result = setxattr(source.path, attribute, &value, 1, 0, 0)
        try #require(result == 0)
        #expect(throws: TrayFile.Failure.refused) { try TrayFile(url: source) }
        #expect(throws: TrayFile.Failure.refused) { try file.copy(to: output) }
        #expect(getxattr(source.path, attribute, nil, 0, 0, 0) == 1)
        #expect(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
    #endif
}
