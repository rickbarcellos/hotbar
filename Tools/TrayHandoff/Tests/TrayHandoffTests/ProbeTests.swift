import Foundation
import Testing

@testable import TrayHandoff

struct ProbeTests {
  @Test func bothCallbackOrders() {
    let early: [Probe] = [.dragOut, .requestBeforeEnd, .dragEnd, .accepted, .replied, .verified]
    let late: [Probe] = [.dragOut, .dragEnd, .accepted, .requestAfterEnd, .replied, .verified]
    #expect(Probe.verifiedCopy(early))
    #expect(Probe.verifiedCopy(late))
    for event in late {
      #expect(!Probe.verifiedCopy(late.filter { $0 != event }))
    }
    for event in [
      Probe.mainThread, .offTarget, .cardKey, .refused, .cancelled, .failed,
      .requestBeforeEnd, .unconfirmed,
    ] {
      var invalid = late
      invalid.insert(event, at: 3)
      #expect(!Probe.verifiedCopy(invalid))
    }
    #expect(
      !Probe.verifiedCopy([.dragOut, .dragEnd, .accepted, .replied, .requestAfterEnd, .verified]))
    #expect(
      !Probe.verifiedCopy([.dragOut, .dragEnd, .accepted, .requestAfterEnd, .verified, .replied]))
  }

  @Test func completeSignalsOnly() {
    let data = Data("unrelated\ntray held\ntray unknown\ntray verified".utf8)
    #expect(Probe.read(data) == [.held])
    #expect(Probe.read(data + Data("\n".utf8)) == [.held, .verified])
  }

  @Test func reusedDestinationCannotReplaceVerifiedCopy() throws {
    let id = UUID()
    let fixture = try Fixture(id: id)
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    #expect(throws: (any Error).self) { try Fixture(id: id) }
    try fixture.write(to: fixture.output)
    let original = try FileManager.default.attributesOfItem(atPath: fixture.output.path)
    #expect(throws: Fixture.Failure.refused) { try fixture.write(to: fixture.output) }
    let after = try FileManager.default.attributesOfItem(atPath: fixture.output.path)
    #expect(original[.systemFileNumber] as? NSNumber == after[.systemFileNumber] as? NSNumber)
    #expect(try fixture.verified())
  }
}
