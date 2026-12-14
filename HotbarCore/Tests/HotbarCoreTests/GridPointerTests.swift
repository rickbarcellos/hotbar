import Foundation
import Testing
import HotbarCore

struct GridPointerTests {
    @Test func mouseUpOnThePressedIconLaunchesIt() {
        var pointer = GridPointer()
        pointer.down(on: 3)
        #expect(pointer.darkened == 3)
        #expect(pointer.up(on: 3) == 3)
        #expect(pointer.darkened == nil)
        #expect(pointer.pressed == nil)
    }

    @Test func mouseDownAloneLaunchesNothing() {
        var pointer = GridPointer()
        pointer.down(on: 3)
        pointer.drag(to: 3)
        #expect(pointer.pressed == 3)
        #expect(pointer.darkened == 3)
    }

    @Test func draggingOffRestoresTheIconAndBackDarkensIt() {
        var pointer = GridPointer()
        pointer.down(on: 3)
        pointer.drag(to: 4)
        #expect(pointer.darkened == nil)
        pointer.drag(to: nil)
        #expect(pointer.darkened == nil)
        pointer.drag(to: 3)
        #expect(pointer.darkened == 3)
    }

    @Test(arguments: [4, nil] as [Int?])
    func releasingAnywhereElseLaunchesNothing(_ release: Int?) {
        var pointer = GridPointer()
        pointer.down(on: 3)
        #expect(pointer.up(on: release) == nil)
        #expect(pointer.pressed == nil)
    }

    @Test func pressingAnEmptyCellDarkensAndLaunchesNothing() {
        var pointer = GridPointer()
        pointer.down(on: nil)
        #expect(pointer.darkened == nil)
        #expect(pointer.up(on: nil) == nil)
    }

    @Test func theNameWaitsForTheDelayOnTheSameIcon() {
        var pointer = GridPointer()
        pointer.move(to: 2)
        #expect(pointer.label == .due(2))
        #expect(pointer.named == nil)
        pointer.move(to: 2)
        #expect(pointer.label == .due(2))
        pointer.labelDelayPassed(on: 2)
        #expect(pointer.named == 2)
    }

    @Test func movingOnRestartsTheWaitUntilANameHasShown() {
        var pointer = GridPointer()
        pointer.move(to: 2)
        pointer.move(to: 3)
        pointer.labelDelayPassed(on: 2)
        #expect(pointer.named == nil)
        #expect(pointer.label == .due(3))
        pointer.move(to: nil)
        #expect(pointer.label == .cold)
    }

    @Test func onceANameShowsNeighboursShowAtOnce() {
        var pointer = GridPointer()
        pointer.move(to: 2)
        pointer.labelDelayPassed(on: 2)
        pointer.move(to: 3)
        #expect(pointer.named == 3)
        pointer.move(to: nil)
        #expect(pointer.named == nil)
        #expect(pointer.label == .warm(nil))
        pointer.move(to: 9)
        #expect(pointer.named == 9)
    }

    @Test func pressingBeforeTheDelayKeepsTheNameHidden() {
        var pointer = GridPointer()
        pointer.move(to: 2)
        pointer.down(on: 2)
        pointer.labelDelayPassed(on: 2)
        #expect(pointer.named == nil)
    }

    @Test func aShowingNameFollowsADragAndClearsOffTheGrid() {
        var pointer = GridPointer()
        pointer.move(to: 2)
        pointer.labelDelayPassed(on: 2)
        pointer.down(on: 2)
        #expect(pointer.named == 2)
        pointer.drag(to: 3)
        #expect(pointer.named == 3)
        #expect(pointer.up(on: nil) == nil)
        #expect(pointer.named == nil)
        #expect(pointer.label == .warm(nil))
    }

    @Test func releasingOffTheGridAfterAColdPressShowsNoName() {
        var pointer = GridPointer()
        pointer.down(on: 2)
        pointer.drag(to: nil)
        #expect(pointer.up(on: nil) == nil)
        #expect(pointer.label == .cold)
    }

    @Test func leavingTheGridMakesTheNextNameWait() {
        var pointer = GridPointer()
        pointer.move(to: 2)
        pointer.labelDelayPassed(on: 2)
        pointer.leave()
        #expect(pointer.named == nil)
        pointer.move(to: 3)
        #expect(pointer.label == .due(3))
    }

    @Test func aLaunchedIconsNameHidesUntilThePointerLeavesIt() {
        var pointer = GridPointer()
        pointer.move(to: 3)
        pointer.labelDelayPassed(on: 3)
        #expect(pointer.named == 3)
        pointer.down(on: 3)
        #expect(pointer.up(on: 3) == 3)
        pointer.launched(3)
        #expect(pointer.named == nil)
        pointer.move(to: 3)
        #expect(pointer.named == nil)
        pointer.move(to: 4)
        #expect(pointer.named == 4)
        pointer.move(to: 3)
        #expect(pointer.named == 3)
    }

    @Test func aLaunchedIconsNameStaysHiddenAfterTheDelay() {
        var pointer = GridPointer()
        pointer.move(to: 2)
        pointer.down(on: 2)
        _ = pointer.up(on: 2)
        pointer.launched(2)
        pointer.labelDelayPassed(on: 2)
        #expect(pointer.named == nil)
        pointer.leave()
        pointer.move(to: 2)
        pointer.labelDelayPassed(on: 2)
        #expect(pointer.named == 2)
    }
}
