import Foundation
import HotbarCore
import Testing

struct TrayTransferTests {
    @Test(arguments: StayOpen.allCases)
    func dismissal(_ mode: StayOpen) {
        #expect(Dismissal.outsideClick(inDockBand: false, at: 0).keepsFileCard(in: mode) == (mode != .untilClicked))
        #expect(Dismissal.pointerLeft.keepsFileCard(in: mode) == (mode == .whilePointerInside))
        #expect(Dismissal.launch.keepsFileCard(in: mode) == (mode == .standard))
        for reason in [Dismissal.sameTrigger, .esc, .outsideClick(inDockBand: true, at: 0)] {
            #expect(!reason.keepsFileCard(in: mode))
        }
    }

    @Test(arguments: [true, false])
    func requestDuringDrag(_ copy: Bool) async {
        let transfer = TrayTransfer()
        let reply = AsyncStream<Bool>.makeStream()
        let queue = OperationQueue()
        await withCheckedContinuation { start in
            queue.addOperation {
                start.resume()
                reply.continuation.yield(transfer.fulfill { #expect(copy) })
                reply.continuation.finish()
            }
        }
        transfer.finish(copy: copy)
        let result = await reply.stream.first { _ in true }
        #expect(result == copy)
        #expect(transfer.state == (copy ? .written : .cancelled))
    }

    @Test(arguments: [true, false])
    func onlyVerifiedCopySucceeds(_ verified: Bool) {
        let transfer = TrayTransfer()
        transfer.finish(copy: true)
        transfer.confirm(verified: true)
        #expect(transfer.state == .accepted)
        #expect(transfer.fulfill {})
        transfer.expire()
        #expect(transfer.state == .written)
        #expect(!transfer.fulfill { Issue.record("duplicate write") })
        transfer.confirm(verified: verified)
        transfer.confirm(verified: !verified)
        #expect(transfer.state == (verified ? .copied : .unconfirmed))
    }

    @Test func missingRequestNeverWrites() {
        let transfer = TrayTransfer()
        transfer.finish(copy: true)
        transfer.expire()
        #expect(!transfer.fulfill { Issue.record("late write") })
        #expect(transfer.state == .unconfirmed)
    }

    @Test(arguments: [TrayFile.Failure.refused, .unverified])
    func ambiguousWriteBlocksRetry(_ failure: TrayFile.Failure) {
        let transfer = TrayTransfer()
        transfer.finish(copy: true)
        #expect(!transfer.fulfill { throw failure })
        #expect(transfer.state == (failure == .refused ? .failed : .unconfirmed))
    }
}
