import Foundation
import HotbarCore
import Testing

final class TrayContentsTests {
    private let root: URL
    private let manager = FileManager.default

    init() throws {
        root = manager.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
    }

    deinit { try? manager.removeItem(at: root) }

    private func file(_ name: String) throws -> URL {
        let url = root.appending(path: name)
        try Data(name.utf8).write(to: url)
        return url
    }

    private func names(_ contents: TrayContents) -> [String] { contents.entries.map { $0.file?.url.lastPathComponent ?? "" } }

    @Test func aFileIsInOnceHoweverOftenItsDropped() throws {
        let a = try file("a.txt"), b = try file("b.txt"), c = try file("c.txt")
        var tray = TrayContents()
        tray.add([a, b, a])
        #expect(names(tray) == ["a.txt", "b.txt"])
        let sameA = root.appending(path: "./a.txt")
        #expect(tray.countNew([sameA, b]) == 0)
        #expect(tray.countNew([sameA, c, c]) == 1)
        tray.add([c, sameA])
        #expect(names(tray) == ["a.txt", "b.txt", "c.txt"])
    }

    @Test func aFolderIsTheSameWithOrWithoutItsSlash() throws {
        let folder = root.appending(path: "Project", directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        var tray = TrayContents()
        tray.add([folder])
        #expect(tray.countNew([root.appending(path: "Project", directoryHint: .notDirectory)]) == 0)
    }

    @Test func whatWasDroppedLeavesAndTheRestStays() throws {
        var tray = TrayContents()
        tray.add([try file("a.txt"), try file("b.txt"), try file("c.txt")])
        tray.remove([tray.entries[0].id, tray.entries[2].id])
        #expect(names(tray) == ["b.txt"])
    }

    @Test func aMovedFileStopsCountingAsReadyUntilItsBack() throws {
        let a = try file("a.txt"), b = try file("b.txt"), elsewhere = root.appending(path: "moved.txt")
        var tray = TrayContents()
        tray.add([a, b])
        #expect(tray.readyCount == 2)
        try manager.moveItem(at: a, to: elsewhere)
        tray.update(tray.files.map { TrayFile(at: $0.url) })
        #expect(tray.readyCount == 1)
        #expect(tray.files.map(\.problem) == [.missing, nil])
        try manager.moveItem(at: elsewhere, to: a)
        tray.add([a])
        #expect(tray.readyCount == 2)
        #expect(names(tray) == ["a.txt", "b.txt"])
    }

    @Test func aLookThatEndsAfterAFileLeftDoesntBringItBack() throws {
        var tray = TrayContents()
        tray.add([try file("a.txt"), try file("b.txt")])
        let looked = tray.files
        tray.remove([tray.entries[0].id])
        tray.update(looked)
        #expect(names(tray) == ["b.txt"])
    }

    @Test func aPromisedFileTakesThePlaceKeptForIt() throws {
        let promise = UUID()
        var tray = TrayContents()
        tray.add([try file("a.txt")])
        tray.expect(promise)
        tray.add([try file("c.txt")])
        #expect(tray.entries.count == 3)
        #expect(tray.readyCount == 2)
        tray.arrive(TrayFile(at: try file("b.txt")), for: promise)
        #expect(names(tray) == ["a.txt", "b.txt", "c.txt"])
        #expect(tray.readyCount == 3)
    }

    @Test func aPromiseThatNeverCameIsNeverReady() {
        let promise = UUID()
        var tray = TrayContents()
        tray.expect(promise)
        tray.arrive(TrayFile(at: root.appending(path: "never.txt")), for: promise)
        #expect(tray.entries == [.failed(promise)])
        #expect(tray.readyCount == 0 && tray.files.isEmpty)
    }

    @Test func aFilePromisedTwiceIsInOnce() throws {
        let first = UUID(), second = UUID(), made = try file("made.txt")
        var tray = TrayContents()
        tray.expect(first)
        tray.expect(second)
        tray.arrive(TrayFile(at: made), for: first)
        tray.arrive(TrayFile(at: made), for: second)
        #expect(names(tray) == ["made.txt"])
        tray.add([try file("next.txt")])
        #expect(names(tray) == ["made.txt", "next.txt"])
    }

    @Test func aPromiseThatFailedShowsNoFile() {
        let promise = UUID()
        var tray = TrayContents()
        tray.expect(promise)
        tray.arrive(nil, for: promise)
        #expect(tray.entries == [.failed(promise)])
        #expect(tray.readyCount == 0)
    }

    #if canImport(Darwin)
    @Test func twoAddressesOfOneFileDontStopTheNextDrop() throws {
        let short = root.appending(path: "back.txt"), long = URL(filePath: "/private" + short.path)
        var tray = TrayContents()
        tray.add([short, long])
        try #require(tray.entries.count == 2)
        _ = try file("back.txt")
        try #require(tray.entries[0].id == tray.entries[1].id)
        tray.add([try file("next.txt")])
        #expect(names(tray).last == "next.txt")
    }
    #endif

    @Test func aPromiseRemovedBeforeItCameIsTurnedAway() throws {
        let promise = UUID()
        var tray = TrayContents()
        tray.expect(promise)
        tray.remove([tray.entries[0].id])
        tray.arrive(TrayFile(at: try file("late.txt")), for: promise)
        #expect(tray.isEmpty)
    }
}
