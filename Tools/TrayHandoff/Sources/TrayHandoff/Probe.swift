import Foundation

nonisolated enum Probe: String {
  case portuguese, ready, finderUnavailable, setupFailed, companion, offered, rejected, target
  case held, notParked, glass, solid, hiddenHeld, restored, cardKey
  case dragOut, dragEnd, accepted, cancelled, failed, unconfirmed, verified
  case mainThread, offTarget, requestBeforeEnd, requestAfterEnd, replied, refused
  case occupied, notShown, results, internalSource, wrongCount, noFileURL, notLocal, noCopy, tile
  case promiseRepresentation, alternateURL, exactURL, differentFile, rowStarted, rowLeft,
    invalidated
  case targetDirectory, targetName, targetOther, targetSameFolder, waiting, dragReturned
  case gridEntered, gridBusy, appRoute, unsupported, candidate, gateOpen, gateOccupied, gateClosed
  case witness, concrete, wrongFile, noMask, notFile, localDrag, multiple, promiseOnly, privateTile
  case firstFolder, secondFolder, resetAfterCopy, stillAvailable
  case english

  struct Timing {
    let phase: String
    let elapsed: Int
    let state: String
    let eventAge: Int

    init?(_ line: String) {
      let parts = line.split(separator: " ")
      guard parts.count == 4, ["press", "lift"].contains(parts[0]),
        let elapsed = Int(parts[1]),
        ["moving", "installed", "absent", "reduced", "fixed"].contains(parts[2]),
        let age = Int(parts[3])
      else { return nil }
      phase = String(parts[0])
      self.elapsed = elapsed
      state = String(parts[2])
      eventAge = age
    }

    static func caught(_ samples: [Self]) -> Bool {
      guard samples.count >= 2, samples[0].phase == "press", samples[1].phase == "lift",
        samples[0].elapsed <= samples[1].elapsed
      else { return false }
      return samples.prefix(2).allSatisfy { (0..<150).contains($0.elapsed) && $0.state == "moving" }
    }

    static func stationary(_ samples: [Self], fixed: Bool = false) -> Bool {
      samples.count >= 2 && samples[0].phase == "press" && samples[1].phase == "lift"
        && samples[0].elapsed <= samples[1].elapsed
        && samples.prefix(2).allSatisfy {
          (0..<150).contains($0.elapsed) && $0.state == (fixed ? "fixed" : "reduced")
        }
    }
  }

  enum Miss: String {
    case noDragObserved, dragMissedGrid, unsupportedRepresentation, gridBusy, wrongRoute
    case validOfferBlocked, wellMissing, companionMissing, noDestinationReport
  }

  static func missedPickup(_ events: [Self], dragChanged: Bool) -> Miss {
    if events.contains(.offered) {
      return events.contains(.companion) ? .wellMissing : .companionMissing
    }
    if events.contains(.candidate) { return .validOfferBlocked }
    if events.contains(.gridBusy) { return .gridBusy }
    if events.contains(.appRoute) { return .wrongRoute }
    if events.contains(.concrete) { return .dragMissedGrid }
    if events.contains(.unsupported) || events.contains(.witness) {
      return .unsupportedRepresentation
    }
    if events.contains(.gridEntered) || dragChanged { return .noDestinationReport }
    return .noDragObserved
  }

  static func verifiedDelivery(_ events: [Self], to folder: Self) -> Bool {
    let destinations = events.filter { $0 == .firstFolder || $0 == .secondFolder }
    guard destinations == [folder], events.last == .resetAfterCopy else { return false }
    return verifiedCopy(events.dropLast().filter { $0 != folder })
  }

  static func verifiedRefusal(_ events: [Self]) -> Bool {
    let requests: Set<Self> = [.requestBeforeEnd, .requestAfterEnd]
    let allowed: Set<Self> = [
      .dragOut, .dragEnd, .accepted, .firstFolder, .refused, .failed, .stillAvailable,
    ]
    let target: Set<Self> = [.offTarget, .targetSameFolder]
    let path = events.filter { target.contains($0) }
    let sequence = events.filter { !target.contains($0) && !requests.contains($0) }
    return (path.isEmpty || path == [.targetSameFolder, .offTarget])
      && events.first == .dragOut && events.filter { requests.contains($0) }.count == 1
      && sequence.count == allowed.count && Set(sequence) == allowed
      && sequence.filter { $0 != .firstFolder && $0 != .refused }
        == [.dragOut, .dragEnd, .accepted, .failed, .stillAvailable]
  }

  func send() {
    FileHandle.standardOutput.write(Data("tray \(rawValue)\n".utf8))
  }

  static func read(_ data: Data) -> [Self] {
    String(decoding: data, as: UTF8.self).components(separatedBy: "\n").dropLast().compactMap {
      $0.hasPrefix("tray ") ? Self(rawValue: String($0.dropFirst(5))) : nil
    }
  }

  static func verifiedCopy(_ events: [Self]) -> Bool {
    let requests: Set<Self> = [.requestBeforeEnd, .requestAfterEnd]
    guard let end = events.firstIndex(of: .dragEnd),
      let accepted = events.firstIndex(of: .accepted),
      let request = events.firstIndex(where: { requests.contains($0) }),
      let reply = events.firstIndex(of: .replied)
    else { return false }
    return events.filter { requests.contains($0) }.count == 1
      && events.filter { !requests.contains($0) && $0 != .accepted }
        == [.dragOut, .dragEnd, .replied, .verified]
      && events.first == .dragOut && events.last == .verified
      && events.filter { $0 == .accepted }.count == 1
      && end < accepted && request < reply
  }
}
