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
    private let file: URL
    private let manager = FileManager.default

    init() throws {
        root = manager.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        file = root.appending(path: "Example file.png")
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        try Data([0, 1, 2]).write(to: file)
    }

    deinit {
        #if canImport(Darwin)
        chflags(file.path, 0)
        #endif
        try? manager.removeItem(at: root)
    }

    private func problem(_ url: URL) -> TrayFile.Problem? { TrayFile(at: url).problem }

    @Test func aFileOfAnySizeIsReady() throws {
        #expect(problem(file) == nil)
        try #require(truncate(file.path, 5 << 30) == 0)
        #expect(problem(file) == nil)
    }

    @Test func runnableLockedAndHiddenFilesAreReady() throws {
        try #require(chmod(file.path, 0o755) == 0)
        #expect(problem(file) == nil)
        let hidden = root.appending(path: ".settings")
        try Data().write(to: hidden)
        #expect(problem(hidden) == nil)
        #if canImport(Darwin)
        try #require(chflags(file.path, UInt32(UF_IMMUTABLE)) == 0)
        #expect(problem(file) == nil)
        #endif
    }

    @Test(arguments: ["Project", "Notes.rtfd", "Library.photoslibrary", "Dropbox screenshots", "OneDrive", "CloudStorage"])
    func aFolderAndWhatIsInItAreReadyWhateverItsName(_ name: String) throws {
        let folder = root.appending(path: name, directoryHint: .isDirectory), inner = folder.appending(path: "Inside.txt")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data().write(to: inner)
        #expect(problem(folder) == nil)
        #expect(problem(inner) == nil)
    }

    @Test func aLinkIsReadyEvenWhenWhatItPointsAtIsGone() throws {
        let link = root.appending(path: "Shortcut")
        try manager.createSymbolicLink(at: link, withDestinationURL: root.appending(path: "Nowhere"))
        #expect(problem(link) == nil)
    }

    @Test func aFileHotbarMayNotReadIsStillReady() throws {
        let folder = root.appending(path: "Private", directoryHint: .isDirectory), inner = folder.appending(path: "Inside.txt")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data().write(to: inner)
        try #require(chmod(file.path, 0) == 0)
        try #require(chmod(folder.path, 0) == 0)
        defer { chmod(folder.path, 0o700) }
        #expect(problem(file) == nil)
        #expect(problem(folder) == nil)
        #expect(problem(inner) == nil)
    }

    @Test func aMovedFileIsMissingUntilItsBack() throws {
        let elsewhere = root.appending(path: "Moved.png")
        try manager.moveItem(at: file, to: elsewhere)
        #expect(problem(file) == .missing)
        try manager.moveItem(at: elsewhere, to: file)
        #expect(problem(file) == nil)
    }

    @Test func aDeletedFileAndOneWhoseFolderIsGoneAreMissing() throws {
        let folder = root.appending(path: "Disk", directoryHint: .isDirectory), inner = folder.appending(path: "Inside.txt")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data().write(to: inner)
        try manager.removeItem(at: folder)
        #expect(problem(folder) == .missing)
        #expect(problem(inner) == .missing)
        try manager.removeItem(at: file)
        #expect(problem(file) == .missing)
        #expect(problem(file.appending(path: "Inside.txt")) == .missing)
    }

    @Test func anAppSavingOverTheFileKeepsItReady() throws {
        try Data([9]).write(to: file, options: .atomic)
        #expect(problem(file) == nil)
    }

    @Test func aLookChangesNothing() throws {
        let before = try manager.attributesOfItem(atPath: file.path) as NSDictionary
        _ = TrayFile(at: file)
        #expect(try manager.attributesOfItem(atPath: file.path) as NSDictionary == before)
        #expect(try manager.contentsOfDirectory(atPath: root.path) == [file.lastPathComponent])
    }

    #if canImport(Darwin)
    @Test func onlyAFileWithoutItsContentsIsOnlyOnline() {
        #expect(TrayFile.isOnlyOnline(flags: UInt32(SF_DATALESS)))
        #expect(TrayFile.isOnlyOnline(flags: UInt32(SF_DATALESS) | UInt32(UF_TRACKED) | UInt32(UF_COMPRESSED)))
        for flags in [0, UF_TRACKED, UF_HIDDEN, UF_IMMUTABLE, UF_COMPRESSED] { #expect(!TrayFile.isOnlyOnline(flags: UInt32(flags))) }
    }

    @Test func aLookLeavesTheThreadsDownloadPolicyAlone() {
        let kind = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let before = getiopolicy_np(kind, IOPOL_SCOPE_THREAD)
        _ = TrayFile(at: file)
        #expect(getiopolicy_np(kind, IOPOL_SCOPE_THREAD) == before)
    }
    #endif
}
