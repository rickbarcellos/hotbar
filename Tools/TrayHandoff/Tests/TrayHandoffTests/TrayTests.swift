import Foundation
import HotbarCore
import Testing

@testable import TrayHandoff

struct TrayTests {
  @Test(arguments: StayOpen.allCases)
  func presentation(_ mode: StayOpen) {
    let outside = Tray.dismiss(.outsideClick, mode: mode, dock: false)
    let left = Tray.dismiss(.pointerLeft, mode: mode, dock: false)
    #expect((outside == .compact) == (mode != .untilClicked))
    #expect((left == .compact) == (mode == .whilePointerInside))
    #expect(Tray.dismiss(.outsideClick, mode: mode, dock: true) == .hidden)
    for reason in [HideReason.esc, .sameTrigger, .launch] {
      #expect(Tray.dismiss(reason, mode: mode, dock: false) == .hidden)
    }
  }

  @Test func parkCancelRetry() throws {
    let fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    var tray = Tray.empty
    #expect(tray.begin() == nil)
    let parked = tray.park()
    let replaced = tray.park()
    #expect(parked && !replaced)
    let first = tray.begin()
    let cancelled = try #require(first)
    cancelled.finish(copy: false)
    tray.update(cancelled)
    #expect(!cancelled.fulfill { try fixture.write(to: fixture.output) })
    #expect(try fixture.unchanged())
    #expect(!FileManager.default.fileExists(atPath: fixture.output.path))
    let next = tray.begin()
    let retry = try #require(next)
    retry.finish(copy: true)
    tray.update(retry)
    tray.clear()
    #expect(tray.occupied)
    #expect(tray.begin() == nil)
    #expect(retry.fulfill { try fixture.write(to: fixture.output) })
    tray.update(retry)
    #expect(tray.occupied)
    #expect(try fixture.verified())
    retry.confirm(verified: try fixture.verified())
    tray.update(retry)
    #expect(!tray.occupied)
    #expect(!retry.fulfill { Issue.record("Repeated fulfillment") })
    let again = tray.park()
    #expect(again)
    tray.update(retry)
    #expect(tray.occupied)
  }

  @Test func failedWriteAfterAcceptance() throws {
    var tray = Tray.held
    let first = tray.begin()
    let failed = try #require(first)
    failed.finish(copy: true)
    #expect(!failed.fulfill { throw Fixture.Failure.refused })
    tray.update(failed)
    let next = tray.begin()
    let retry = try #require(next)
    retry.finish(copy: true)
    #expect(!retry.fulfill { throw Fixture.Failure.unverified })
    tray.update(retry)
    #expect(tray.occupied)
    #expect(tray.begin() == nil)
    tray.clear()
    #expect(!tray.occupied)
  }

  @Test func missingRequestNeverClears() throws {
    var tray = Tray.held
    let first = tray.begin()
    let pending = try #require(first)
    pending.finish(copy: true)
    pending.expire()
    #expect(!pending.fulfill { Issue.record("Late write") })
    tray.update(pending)
    #expect(tray.occupied)
    #expect(tray.begin() == nil)
    tray.clear()
    #expect(!tray.occupied)
  }

  @Test func lateFailureLeavesReference() throws {
    let fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    var tray = Tray.held
    let first = tray.begin()
    let transfer = try #require(first)
    transfer.finish(copy: true)
    #expect(transfer.fulfill { try fixture.write(to: fixture.output) })
    try Data("changed by receiver".utf8).write(to: fixture.output)
    transfer.confirm(verified: (try? fixture.verified()) == true)
    tray.update(transfer)
    #expect(tray.occupied)
    #expect(tray.begin() == nil)
    #expect(try fixture.unchanged())
  }

  @Test(arguments: [true, false])
  func requestBeforeMouseUp(_ copy: Bool) async throws {
    let transfer = Transfer()
    let finished = AsyncStream<Bool>.makeStream()
    let writer = OperationQueue()
    await withCheckedContinuation { start in
      writer.addOperation {
        start.resume()
        finished.continuation.yield(transfer.fulfill { #expect(copy) })
        finished.continuation.finish()
      }
    }
    transfer.finish(copy: copy)
    let reply = await finished.stream.first { _ in true }
    #expect(reply == copy)
    #expect(transfer.state == (copy ? .written : .cancelled))
  }

  @Test func exclusiveDestinationAndUnrelatedPaths() throws {
    let fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let existing = Data("existing".utf8)
    try existing.write(to: fixture.output)
    #expect(fixture.accepts(fixture.source, count: 1, copy: true, promised: false, tile: false))
    #expect(!fixture.accepts(fixture.output, count: 1, copy: true, promised: false, tile: false))
    #expect(!fixture.accepts(fixture.source, count: 2, copy: true, promised: false, tile: false))
    #expect(!fixture.accepts(fixture.source, count: 1, copy: false, promised: false, tile: false))
    #expect(!fixture.accepts(fixture.source, count: 1, copy: true, promised: true, tile: false))
    #expect(!fixture.accepts(fixture.source, count: 1, copy: true, promised: false, tile: true))
    #expect(throws: (any Error).self) { try fixture.write(to: fixture.output) }
    #expect(throws: (any Error).self) { try fixture.write(to: fixture.source) }
    #expect(throws: (any Error).self) {
      try fixture.write(to: fixture.root.appendingPathComponent("Elsewhere"))
    }
    let intact = try Data(contentsOf: fixture.output) == existing
    #expect(intact)
    #expect(try fixture.unchanged())
    let files = try FileManager.default.contentsOfDirectory(
      atPath: fixture.output.deletingLastPathComponent().path)
    #expect(files.count == 1)
  }

  @Test(arguments: ["modified", "replaced", "missing", "link", "folder"])
  func stale(_ change: String) throws {
    let fixture = try Fixture()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: fixture.root) }
    switch change {
    case "modified": try Data("changed".utf8).write(to: fixture.source)
    case "replaced": try Fixture.png.write(to: fixture.source, options: .atomic)
    case "missing": try fm.removeItem(at: fixture.source)
    case "link": try fm.createSymbolicLink(at: fixture.output, withDestinationURL: fixture.source)
    default:
      let dir = fixture.output.deletingLastPathComponent()
      try fm.moveItem(at: dir, to: fixture.root.appendingPathComponent("Original"))
      try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    }
    #expect(throws: (any Error).self) { try fixture.write(to: fixture.output) }
    if change != "link" { #expect(!fm.fileExists(atPath: fixture.output.path)) }
    if change == "link" { #expect(try fixture.unchanged()) }
  }
}
