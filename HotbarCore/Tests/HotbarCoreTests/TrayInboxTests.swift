import Foundation
import HotbarCore
import Testing

final class TrayInboxTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let day: TimeInterval = 24 * 60 * 60

    deinit { try? FileManager.default.removeItem(at: root) }

    private func promised(_ inbox: TrayInbox) throws -> URL {
        let file = inbox.newFolder().appending(path: "Attachment.pdf")
        try Data([1, 2, 3]).write(to: file)
        return file
    }

    @Test func twoFilesOfTheSameNameStayApartAndPrivate() throws {
        let inbox = TrayInbox(root: root)
        let first = try promised(inbox), second = try promised(inbox)
        #expect(first != second)
        let mode = try FileManager.default.attributesOfItem(atPath: first.deletingLastPathComponent().path)[.posixPermissions] as? NSNumber
        #expect(mode == 0o700)
    }

    @Test func aFileOutlivesARelaunchForADay() throws {
        let file = try promised(TrayInbox(root: root)), reopened = TrayInbox(root: root)
        reopened.tidy()
        #expect(FileManager.default.fileExists(atPath: file.path))
        reopened.tidy(now: .now + day - 60)
        #expect(FileManager.default.fileExists(atPath: file.path))
        reopened.tidy(now: .now + day + 60)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func tidyingBeforeAnythingArrivedIsHarmless() {
        TrayInbox(root: root).tidy()
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}
