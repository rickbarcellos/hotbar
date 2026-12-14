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
