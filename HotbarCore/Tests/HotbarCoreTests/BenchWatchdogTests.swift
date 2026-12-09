import Foundation
import Testing
import HotbarCore

struct BenchWatchdogTests {
    @Test func waitsElevenSecondsForIcons() {
        let watchdog = BenchWatchdog(at: 100)
        #expect(watchdog.stall(at: 110.9) == nil)
        #expect(watchdog.stall(at: 111) == "icons never ready in 11 s")
    }

    @Test func aLinkThatNeverTicksStopsTheRunAfterFiveSeconds() {
        var watchdog = BenchWatchdog(at: 100)
        watchdog.flipping(at: 102)
        #expect(watchdog.stall(at: 106.9) == nil)
        #expect(watchdog.stall(at: 107) == "the display link never ticked in 5 s")
    }

    @Test func ticksKeepTheRunAliveUntilTheyStop() {
        var watchdog = BenchWatchdog(at: 100)
        watchdog.flipping(at: 102)
        for frame in 0..<1200 { watchdog.ticked(at: 102 + Double(frame) / 120) }
        #expect(watchdog.stall(at: 116) == nil)
        #expect(watchdog.stall(at: 117) == "no display-link tick for 5 s")
    }

    @Test func aStallNamesARecentScreenChange() {
        var watchdog = BenchWatchdog(at: 100)
        watchdog.flipping(at: 102)
        watchdog.ticked(at: 120)
        watchdog.screensChanged(at: 121)
        #expect(watchdog.stall(at: 125) == "no display-link tick for 5 s; screens changed 4.0 s before")
    }

    @Test func theHardCapStopsEvenATickingRun() {
        var watchdog = BenchWatchdog(at: 100)
        watchdog.flipping(at: 102)
        watchdog.ticked(at: 279.99)
        #expect(watchdog.stall(at: 279.99) == nil)
        #expect(watchdog.stall(at: 280) == "hard cap: still running after 180 s")
    }
}
