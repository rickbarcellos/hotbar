import Foundation
import Testing
import HotbarCore

struct LaunchBounceTests {
    @Test func aClickOnANotRunningAppBouncesWhenTheShelfStaysOpen() {
        for stayOpen in [StayOpen.whilePointerInside, .untilClicked] {
            #expect(LaunchBounce.plays(reason: "click", stayOpen: stayOpen, reduceMotion: false, alreadyRunning: false))
        }
    }

    @Test(arguments: ["return", "number"])
    func aKeyboardLaunchNeverBounces(_ reason: String) {
        #expect(!LaunchBounce.plays(reason: reason, stayOpen: .whilePointerInside, reduceMotion: false, alreadyRunning: false))
    }

    @Test func clickAwayClosesOnLaunchSoNothingBounces() {
        #expect(!LaunchBounce.plays(reason: "click", stayOpen: .standard, reduceMotion: false, alreadyRunning: false))
    }

    @Test func reduceMotionAndARunningAppNeverBounce() {
        #expect(!LaunchBounce.plays(reason: "click", stayOpen: .whilePointerInside, reduceMotion: true, alreadyRunning: false))
        #expect(!LaunchBounce.plays(reason: "click", stayOpen: .untilClicked, reduceMotion: false, alreadyRunning: true))
    }

    @Test func theDocksNumbers() {
        #expect(LaunchBounce.lift == 18)
        #expect(LaunchBounce.hop == 0.7)
        #expect(LaunchBounce.maxHops == 3)
    }

    @Test func aStopFinishesTheHopInFlight() {
        #expect(LaunchBounce.finishingHop(after: 0) == 0)
        #expect(LaunchBounce.finishingHop(after: 0.1) == 0)
        #expect(LaunchBounce.finishingHop(after: 0.69) == 0)
        #expect(LaunchBounce.finishingHop(after: 0.71) == 1)
        #expect(LaunchBounce.finishingHop(after: 2.05) == 2)
        #expect(LaunchBounce.finishingHop(after: 2.1) == nil)
        #expect(LaunchBounce.finishingHop(after: 5) == nil)
        #expect(LaunchBounce.finishingHop(after: -1) == 0)
    }

    @Test func eachHopIsASymmetricParabola() {
        #expect(LaunchBounce.height(at: 0) == 0)
        #expect(abs(LaunchBounce.height(at: 0.35) - 18) < 1e-9)
        #expect(abs(LaunchBounce.height(at: 0.35 + 0.7) - 18) < 1e-9)
        #expect(abs(LaunchBounce.height(at: 0.175) - LaunchBounce.height(at: 0.525)) < 1e-9)
        #expect(abs(LaunchBounce.height(at: 0.175) - 13.5) < 1e-9)
    }

    @Test func itRestsAfterItsLastHop() {
        #expect(LaunchBounce.height(at: 2.1) == 0)
        #expect(LaunchBounce.height(at: 3) == 0)
        #expect(LaunchBounce.height(at: 1.0, hops: 1) == 0)
        #expect(LaunchBounce.height(at: 1.05, hops: 2) > 17.9)
        #expect(LaunchBounce.height(at: 1.05, hops: 9) > 17.9)
    }
}
