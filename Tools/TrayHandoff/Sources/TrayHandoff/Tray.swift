import Dispatch
import Foundation
import HotbarCore
import Synchronization

nonisolated enum Tray {
  enum Presentation { case hidden, compact, row }

  static func dismiss(_ reason: HideReason, mode: StayOpen, dock: Bool) -> Presentation {
    switch reason {
    case .outsideClick where !dock && mode.closesOnOutsideClick: .compact
    case .pointerLeft where mode.closesWhenPointerLeaves: .compact
    default: .hidden
    }
  }

  case empty
  case held
  case exporting(Transfer)
  case checkDestination

  var occupied: Bool {
    if case .empty = self { return false }
    return true
  }

  mutating func park() -> Bool {
    guard case .empty = self else { return false }
    self = .held
    return true
  }

  mutating func begin() -> Transfer? {
    guard case .held = self else { return nil }
    let transfer = Transfer()
    self = .exporting(transfer)
    return transfer
  }

  mutating func update(_ transfer: Transfer) {
    guard case .exporting(let current) = self, transfer === current else { return }
    switch transfer.state {
    case .copied: self = .empty
    case .cancelled, .failed: self = .held
    case .unconfirmed: self = .checkDestination
    case .dragging, .accepted, .writing, .written: break
    }
  }

  mutating func clear() {
    if case .exporting = self { return }
    self = .empty
  }
}

nonisolated final class Transfer: Sendable {
  enum State { case dragging, accepted, writing, written, copied, failed, cancelled, unconfirmed }

  private let phase = Mutex(State.dragging)
  private let ended = DispatchSemaphore(value: 0)
  var state: State { phase.withLock { $0 } }

  func finish(copy: Bool) {
    phase.withLock { state in
      guard state == .dragging else { return }
      state = copy ? .accepted : .cancelled
      ended.signal()
    }
  }

  func expire() {
    phase.withLock { state in
      if state == .accepted || state == .dragging { state = .unconfirmed }
    }
  }

  func confirm(verified: Bool) {
    phase.withLock { state in
      if state == .written { state = verified ? .copied : .unconfirmed }
    }
  }

  func fulfill(_ writeAndCheck: () throws -> Void) -> Bool {
    if state == .dragging, ended.wait(timeout: .now() + 3) == .timedOut {
      expire()
      return false
    }
    let claimed = phase.withLock { state in
      guard state == .accepted else { return false }
      state = .writing
      return true
    }
    guard claimed else { return false }
    do {
      try writeAndCheck()
      phase.withLock { $0 = .written }
      return true
    } catch {
      let uncertain = error as? Fixture.Failure == .unverified
      phase.withLock { $0 = uncertain ? .unconfirmed : .failed }
      return false
    }
  }
}
