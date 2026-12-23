import Foundation
import Testing
import HotbarCore

private let work = PageID(rawValue: "work")
private let fun = PageID(rawValue: "fun")

private func opened(onEmptyPage empty: Bool) -> ShelfState {
    var state = ShelfState.hidden(lastDismissal: nil)
    _ = state.trigger(.hotkey, page: work, at: 10)
    state.turned(toEmptyPage: empty)
    return state
}

struct OutsidePressTests {
    private let press = OutsidePress(inDockBand: false, at: 20, dragCount: 7)

    @Test func lettingGoWithNothingDraggedIsAClick() {
        #expect(press.isClick(dragCount: 7))
    }

    @Test func aDragThatStartedDuringThePressIsNotAClick() {
        #expect(!press.isClick(dragCount: 8))
    }

    @Test func aPasteboardServerThatStartedOverIsNotAClick() {
        #expect(!press.isClick(dragCount: 0))
    }

    @Test func aDockClickLetGoLateIsStillSwallowed() {
        var state = opened(onEmptyPage: false)
        let press = OutsidePress(inDockBand: true, at: 20, dragCount: 7)
        _ = state.dismiss(.outsideClick(inDockBand: press.inDockBand, at: press.at))
        state.mouseUp(at: 23)
        let reopen = state.trigger(.dock, page: work, at: 23.125)
        #expect(reopen == .swallow)
    }
}

struct AddingTests {
    @Test func anEmptyPageStartsAddingAndAFilledOneDoesNot() {
        #expect(opened(onEmptyPage: true).adding == .emptyPage)
        #expect(opened(onEmptyPage: false).adding == nil)
    }

    @Test(arguments: StayOpen.allCases)
    func whileAddingNothingElsewhereClosesTheShelf(_ closesOn: StayOpen) {
        let held = closesOn.during(.started)
        #expect(!held.closesOnOutsideClick)
        #expect(!held.closesWhenPointerLeaves)
        #expect(held.floats)
    }

    @Test(arguments: StayOpen.allCases)
    func theChoiceHoldsWhenNotAdding(_ closesOn: StayOpen) {
        #expect(closesOn.during(nil) == closesOn)
    }

    @Test func turningAwayFromAnEmptyPageEndsAdding() {
        var state = opened(onEmptyPage: true)
        state.turned(toEmptyPage: false)
        #expect(state.adding == nil)
        #expect(state.isShown)
    }

    @Test func turningToAnEmptyPageStartsAdding() {
        var state = opened(onEmptyPage: false)
        state.turned(toEmptyPage: true)
        #expect(state.adding == .emptyPage)
    }

    @Test func addingAskedForLastsAcrossPages() {
        var state = opened(onEmptyPage: false)
        state.startAdding()
        for empty in [false, true, false] {
            state.turned(toEmptyPage: empty)
            #expect(state.adding == .started)
        }
    }

    @Test func anAppOnAnEmptyPageKeepsAddingAcrossPages() {
        var state = opened(onEmptyPage: true)
        state.appLanded()
        state.turned(toEmptyPage: false)
        #expect(state.adding == .started)
    }

    @Test func anAppAddedWithoutADropStartsNothingOnAFilledPage() {
        var state = opened(onEmptyPage: false)
        state.appLanded()
        #expect(state.adding == nil)
    }

    @Test func doneLeavesTheShelfOpen() {
        var state = opened(onEmptyPage: true)
        state.endAdding()
        #expect(state.adding == nil)
        #expect(state.isShown)
    }

    @Test func aPageShortcutKeepsAddingAndTheShortcutClosesIt() {
        var state = opened(onEmptyPage: false)
        state.startAdding()
        let turn = state.trigger(.pageShortcut, page: fun, at: 11)
        #expect(turn == .switchPage)
        #expect(state.adding == .started)
        let close = state.trigger(.hotkey, page: fun, at: 12)
        #expect(close == .hide)
        #expect(state.adding == nil)
    }

    @Test(arguments: [Dismissal.esc, .sameTrigger, .launch])
    func closingEndsAddingAndTheNextOpenStartsWithout(_ dismissal: Dismissal) {
        var state = opened(onEmptyPage: false)
        state.startAdding()
        let dismissed = state.dismiss(dismissal)
        #expect(dismissed)
        #expect(state.adding == nil)
        _ = state.trigger(.dock, page: work, at: 30)
        #expect(state.adding == nil)
    }

    @Test(arguments: [(true, Adding.emptyPage), (false, nil)])
    func settingsOpenedWhileAddingEndsItAndOnlyAnEmptyPageStartsItAgain(_ empty: Bool, _ after: Adding?) {
        var state = opened(onEmptyPage: empty)
        state.startAdding()
        let closed = state.dismiss(.esc)
        #expect(closed)
        _ = state.trigger(.dock, page: work, at: 40)
        state.turned(toEmptyPage: empty)
        #expect(state.adding == after)
        state.turned(toEmptyPage: false)
        #expect(state.adding == nil)
    }

    @Test func aHiddenShelfNeverAdds() {
        var state = ShelfState.hidden(lastDismissal: .esc)
        state.startAdding()
        state.turned(toEmptyPage: true)
        #expect(state == .hidden(lastDismissal: .esc))
    }
}
