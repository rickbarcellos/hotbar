import Foundation
import Testing

@testable import TrayHandoff

struct ProbeTests {
  @Test func fixedGripRequiresTwoTimedStaticSamples() {
    let pair = ["press 88 fixed 1", "lift 148 fixed 2"].compactMap(Probe.Timing.init)
    #expect(Probe.Timing.stationary(pair, fixed: true))
    #expect(!Probe.Timing.stationary(pair))
    #expect(!Probe.Timing.caught(pair))
    for lift in [
      "lift 150 fixed 1", "lift 120 moving 1", "lift 120 reduced 1", "lift 120 absent 1",
    ] {
      let samples = ["press 88 fixed 1", lift].compactMap(Probe.Timing.init)
      #expect(!Probe.Timing.stationary(samples, fixed: true))
    }
  }

  @Test func reducedMotionIsNotMovingEvidence() {
    let reduced = ["press 44 reduced 0", "lift 69 reduced 1"].compactMap(Probe.Timing.init)
    #expect(Probe.Timing.stationary(reduced))
    #expect(!Probe.Timing.caught(reduced))
    #expect(
      !Probe.Timing.stationary(
        ["press 90 moving 1", "lift 110 moving 2"].compactMap(Probe.Timing.init)))
    #expect(
      !Probe.Timing.stationary(
        ["press 92 reduced 1", "lift 160 reduced 2"].compactMap(Probe.Timing.init)))
  }

  @Test func onlyAnObservedMovingGripCounts() {
    func caught(_ lines: [String]) -> Bool {
      Probe.Timing.caught(lines.compactMap(Probe.Timing.init))
    }
    #expect(caught(["press 45 moving 1", "lift 58 moving 2"]))
    #expect(caught(["press 105 moving 3", "lift 149 moving 2"]))
    #expect(!caught(["press 45 moving 0", "lift 150 moving 0"]))
    #expect(!caught(["press 105 moving 1", "lift 106 installed 0"]))
    #expect(!caught(["press 45 reduced 2", "lift 60 reduced 2"]))
    #expect(!caught(["press 33 absent 0", "lift 35 absent 0"]))
    #expect(!caught(["lift 55 moving 1", "press 45 moving 2"]))
    #expect(!caught(["press 45 moving 1", "lift 42 moving 1"]))
    #expect(Probe.Timing("press 45 private 0") == nil)
  }

  @Test func pickupStagesRemainDistinct() {
    #expect(Probe.missedPickup([], dragChanged: false) == .noDragObserved)
    #expect(Probe.missedPickup([], dragChanged: true) == .noDestinationReport)
    #expect(Probe.missedPickup([.witness, .concrete], dragChanged: true) == .dragMissedGrid)
    #expect(
      Probe.missedPickup([.witness, .notFile], dragChanged: false) == .unsupportedRepresentation)
    #expect(
      Probe.missedPickup([.gridEntered, .unsupported, .multiple], dragChanged: true)
        == .unsupportedRepresentation)
    #expect(
      Probe.missedPickup([.gridEntered, .candidate, .gateOccupied], dragChanged: true)
        == .validOfferBlocked)
    #expect(Probe.missedPickup([.candidate, .offered], dragChanged: true) == .companionMissing)
    #expect(Probe.missedPickup([.offered, .companion], dragChanged: true) == .wellMissing)
  }

  @Test func repeatNeedsSeparateDestinationAndFinalReset() {
    let first: [Probe] = [
      .dragOut, .dragEnd, .accepted, .firstFolder, .requestAfterEnd, .replied, .verified,
      .resetAfterCopy,
    ]
    let second: [Probe] = [
      .dragOut, .secondFolder, .requestBeforeEnd, .dragEnd, .accepted, .replied, .verified,
      .resetAfterCopy,
    ]
    #expect(Probe.verifiedDelivery(first, to: .firstFolder))
    #expect(Probe.verifiedDelivery(second, to: .secondFolder))
    #expect(!Probe.verifiedDelivery(first, to: .secondFolder))
    #expect(!Probe.verifiedDelivery(first + second, to: .secondFolder))
    #expect(!Probe.verifiedDelivery(Array(second.dropLast()), to: .secondFolder))
  }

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

  @Test func refusalNeedsTheSameFolderAndAReusableItem() {
    let alternate: [Probe] = [
      .dragOut, .firstFolder, .targetSameFolder, .offTarget, .requestBeforeEnd, .dragEnd,
      .accepted, .refused, .failed, .stillAvailable,
    ]
    let direct: [Probe] = [
      .dragOut, .dragEnd, .accepted, .firstFolder, .requestAfterEnd, .refused, .failed,
      .stillAvailable,
    ]
    #expect(Probe.verifiedRefusal(alternate))
    #expect(Probe.verifiedRefusal(direct))
    for event in direct {
      #expect(!Probe.verifiedRefusal(direct.filter { $0 != event }))
    }
    for event in [Probe.secondFolder, .mainThread, .verified, .replied, .unconfirmed, .refused] {
      #expect(!Probe.verifiedRefusal(alternate + [event]))
    }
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
