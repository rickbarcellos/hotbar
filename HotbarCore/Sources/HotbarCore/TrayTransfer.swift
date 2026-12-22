import Dispatch
import Foundation
import Synchronization

extension Dismissal {
    public func keepsFileCard(in mode: StayOpen) -> Bool {
        switch self {
        case .outsideClick(inDockBand: false, _): mode.closesOnOutsideClick
        case .pointerLeft: mode.closesWhenPointerLeaves
        case .launch: mode.closesOnLaunch
        default: false
        }
    }
}

public final class TrayTransfer: Sendable {
    public enum State: Sendable {
        case dragging, accepted, writing, written, copied, failed, cancelled, unconfirmed
    }

    private let phase = Mutex(State.dragging)
    private let ended = DispatchSemaphore(value: 0)
    public var state: State { phase.withLock { $0 } }

    public init() {}

    public func finish(copy: Bool) {
        phase.withLock { state in
            guard state == .dragging else { return }
            state = copy ? .accepted : .cancelled
            ended.signal()
        }
    }

    public func expire() {
        phase.withLock { state in
            if state == .accepted || state == .dragging { state = .unconfirmed }
        }
    }

    public func fulfill(_ write: () throws -> Void) -> Bool {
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
            try write()
            phase.withLock { $0 = .written }
            return true
        } catch {
            phase.withLock { $0 = error as? TrayFile.Failure == .refused ? .failed : .unconfirmed }
            return false
        }
    }

    public func confirm(verified: Bool) {
        phase.withLock { state in
            if state == .written { state = verified ? .copied : .unconfirmed }
        }
    }
}
