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
        #expect(Trigger.pageShortcut.rawValue == "page_shortcut")
    }
}

private let work = PageID(rawValue: "work")
private let design = PageID(rawValue: "design")

struct PageTriggerTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let name: String
        let before: ShelfState
        let trigger: Trigger
        let page: PageID
        let outcome: TriggerOutcome
        let after: ShelfState
        var testDescription: String { name }
    }

    static let opened = ShelfState.shown(Shown(page: work, query: "sa", trigger: .dock))

    static let rows: [Row] = [
        Row(name: "hidden, hotkey", before: .hidden(lastDismissal: nil), trigger: .hotkey, page: design,
            outcome: .show, after: .shown(Shown(page: design, trigger: .hotkey))),
        Row(name: "hidden, Dock", before: .hidden(lastDismissal: .esc), trigger: .dock, page: design,
            outcome: .show, after: .shown(Shown(page: design, trigger: .dock))),
        Row(name: "hidden, other reopen", before: .hidden(lastDismissal: .launch), trigger: .reopenOther, page: design,
            outcome: .show, after: .shown(Shown(page: design, trigger: .reopenOther))),
        Row(name: "hidden, page shortcut", before: .hidden(lastDismissal: .sameTrigger), trigger: .pageShortcut, page: design,
            outcome: .show, after: .shown(Shown(page: design, trigger: .pageShortcut))),
        Row(name: "shown, page shortcut for another page", before: opened, trigger: .pageShortcut, page: design,
            outcome: .switchPage, after: .shown(Shown(page: design, query: "sa", trigger: .dock))),
        Row(name: "shown, page shortcut for its page", before: opened, trigger: .pageShortcut, page: work,
            outcome: .hide, after: .hidden(lastDismissal: .sameTrigger)),
        Row(name: "shown, hotkey", before: opened, trigger: .hotkey, page: design,
            outcome: .hide, after: .hidden(lastDismissal: .sameTrigger)),
        Row(name: "shown, Dock", before: opened, trigger: .dock, page: design,
            outcome: .hide, after: .hidden(lastDismissal: .sameTrigger)),
        Row(name: "shown, other reopen", before: opened, trigger: .reopenOther, page: work,
            outcome: .hide, after: .hidden(lastDismissal: .sameTrigger)),
    ]

    @Test(arguments: rows)
    func eachTriggerInEachState(_ row: Row) {
        var state = row.before
        let outcome = state.trigger(row.trigger, page: row.page, at: 10)
        #expect(outcome == row.outcome)
        #expect(state == row.after)
    }

    @Test func aPageShortcutIsNeverSwallowed() {
        var state = ShelfState.hidden(lastDismissal: .outsideClick(inDockBand: true, at: 20))
        let press = state.trigger(.pageShortcut, page: design, at: 20.125)
        #expect(press == .show)
        #expect(state == .shown(Shown(page: design, trigger: .pageShortcut)))
    }

    @Test func aDockReopenAfterAPageShortcutCloseIsNotSwallowed() {
        var state = ShelfState.hidden(lastDismissal: nil)
        _ = state.trigger(.pageShortcut, page: work, at: 10)
        _ = state.trigger(.pageShortcut, page: work, at: 11)
        let reopen = state.trigger(.dock, page: work, at: 11.125)
        #expect(reopen == .show)
    }

    @Test func selectingAnotherPageKeepsTheTriggerAndQuery() {
        var state = Self.opened
        let selected = state.select(design)
        #expect(selected)
        #expect(state == .shown(Shown(page: design, query: "sa", trigger: .dock)))
    }

    @Test func selectingTheShownPageChangesNothing() {
        var state = Self.opened
        let selected = state.select(work)
        #expect(!selected)
        #expect(state == Self.opened)
    }

    @Test func selectingWhileHiddenChangesNothing() {
        var state = ShelfState.hidden(lastDismissal: .esc)
        let selected = state.select(design)
        #expect(!selected)
        #expect(state == .hidden(lastDismissal: .esc))
    }
}
