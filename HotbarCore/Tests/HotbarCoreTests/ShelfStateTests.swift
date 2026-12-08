import Foundation
import Testing
import HotbarCore

private let page = PageID(rawValue: "everyday")

struct ShelfStateTests {
    @Test(arguments: [Trigger.hotkey, .dock, .reopenOther])
    func anyTriggerOpensAndTheNextOneCloses(_ trigger: Trigger) {
        var state = ShelfState.hidden(lastDismissal: nil)
        let open = state.trigger(trigger, page: page, at: 10)
        #expect(open == .show)
        #expect(state == .shown(Shown(page: page, trigger: trigger)))
        let close = state.trigger(trigger, page: page, at: 11)
        #expect(close == .hide)
        #expect(state == .hidden(lastDismissal: .sameTrigger))
    }

    @Test func dismissingAHiddenShelfDoesNothing() {
        var state = ShelfState.hidden(lastDismissal: nil)
        let dismissed = state.dismiss(.esc)
        #expect(!dismissed)
        #expect(state == .hidden(lastDismissal: nil))
    }

    @Test func escClosesTheShelf() {
        var state = ShelfState.hidden(lastDismissal: nil)
        _ = state.trigger(.hotkey, page: page, at: 10)
        let dismissed = state.dismiss(.esc)
        #expect(dismissed)
        #expect(state == .hidden(lastDismissal: .esc))
    }

    @Test func aDockClickThatClosedTheShelfDoesNotReopenIt() {
        var state = ShelfState.hidden(lastDismissal: nil)
        _ = state.trigger(.dock, page: page, at: 10)
        _ = state.dismiss(.outsideClick(inDockBand: true, at: 20))
        state.mouseUp(at: 20.125)
        let reopen = state.trigger(.dock, page: page, at: 20.140)
        #expect(reopen == .swallow)
        #expect(state == .hidden(lastDismissal: nil))
        let next = state.trigger(.dock, page: page, at: 20.3)
        #expect(next == .show)
    }

    @Test func theSwallowWindowRunsFromTheMouseUp() {
        var state = ShelfState.hidden(lastDismissal: nil)
        _ = state.trigger(.dock, page: page, at: 10)
        _ = state.dismiss(.outsideClick(inDockBand: true, at: 20))
        state.mouseUp(at: 20.375)
        let reopen = state.trigger(.dock, page: page, at: 20.75)
        #expect(reopen == .swallow)
    }

    @Test func aReopenHalfASecondAfterTheMouseUpOpens() {
        var state = ShelfState.hidden(lastDismissal: nil)
        _ = state.trigger(.dock, page: page, at: 10)
        _ = state.dismiss(.outsideClick(inDockBand: true, at: 20))
        state.mouseUp(at: 20.25)
        let reopen = state.trigger(.dock, page: page, at: 20.75)
        #expect(reopen == .show)
    }

    @Test func aClickOutsideTheDockBandThenAQuickDockClickOpens() {
        var state = ShelfState.hidden(lastDismissal: nil)
        _ = state.trigger(.hotkey, page: page, at: 10)
        _ = state.dismiss(.outsideClick(inDockBand: false, at: 20))
        state.mouseUp(at: 20.0625)
        let reopen = state.trigger(.dock, page: page, at: 20.25)
        #expect(reopen == .show)
    }

    @Test func theShortcutIsNeverSwallowed() {
        var state = ShelfState.hidden(lastDismissal: nil)
        _ = state.trigger(.dock, page: page, at: 10)
        _ = state.dismiss(.outsideClick(inDockBand: true, at: 20))
        let press = state.trigger(.hotkey, page: page, at: 20.125)
        #expect(press == .show)
    }

    @Test func aMouseUpAfterAnotherDismissalChangesNothing() {
        var state = ShelfState.hidden(lastDismissal: nil)
        _ = state.trigger(.hotkey, page: page, at: 10)
        _ = state.dismiss(.esc)
        state.mouseUp(at: 20)
        #expect(state == .hidden(lastDismissal: .esc))
    }

    @Test func triggersAndDismissalsUseTheStateLogNames() {
        #expect(Dismissal.outsideClick(inDockBand: true, at: 0).reason.rawValue == "outside_click")
        #expect(Dismissal.sameTrigger.reason.rawValue == "same_trigger")
        #expect(Trigger.reopenOther.rawValue == "reopen_other")
    }
}
