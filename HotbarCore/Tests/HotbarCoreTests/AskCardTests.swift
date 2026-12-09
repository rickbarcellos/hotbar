import Foundation
import Testing
import HotbarCore

private func day(_ n: Int) -> UseDay { UseDay(ordinal: n) }

struct UseDayTests {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func date(_ text: String) -> Date {
        try! Date(text, strategy: .iso8601)
    }

    @Test func aDayRunsFromMidnightToMidnightInTheCalendarsZone() {
        let utc = calendar("UTC")
        #expect(UseDay(date("2026-12-09T00:00:00Z"), calendar: utc) == UseDay(date("2026-12-09T23:59:59Z"), calendar: utc))
        #expect(UseDay(date("2026-12-10T00:00:00Z"), calendar: utc).ordinal
            == UseDay(date("2026-12-09T23:59:59Z"), calendar: utc).ordinal + 1)
    }

    @Test func theSameInstantCanBeDifferentDaysInDifferentZones() {
        let instant = date("2026-12-10T02:00:00Z")
        let newYork = UseDay(instant, calendar: calendar("America/New_York"))
        let utc = UseDay(instant, calendar: calendar("UTC"))
        #expect(utc.ordinal == newYork.ordinal + 1)
    }

    @Test func anEveningInNewYorkIsOneDay() {
        let newYork = calendar("America/New_York")
        let six = UseDay(date("2026-12-09T23:00:00Z"), calendar: newYork)
        let eight = UseDay(date("2026-12-10T01:00:00Z"), calendar: newYork)
        let midnight = UseDay(date("2026-12-10T05:00:00Z"), calendar: newYork)
        #expect(six == eight)
        #expect(midnight.ordinal == six.ordinal + 1)
        #expect(!AskCard.pending(firstDay: six).shows(on: eight))
    }

    @Test func countsAcrossMonthsAndYears() {
        let utc = calendar("UTC")
        #expect(UseDay(date("2027-01-01T12:00:00Z"), calendar: utc).ordinal - UseDay(date("2026-12-31T12:00:00Z"), calendar: utc).ordinal == 1)
        #expect(UseDay(date("2028-03-01T12:00:00Z"), calendar: utc).ordinal - UseDay(date("2028-02-28T12:00:00Z"), calendar: utc).ordinal == 2)
    }

    @Test func ordersByDay() {
        #expect(day(3) < day(4))
        #expect(!(day(4) < day(4)))
        #expect(max(day(9), day(2)) == day(9))
    }
}

struct AskCardTests {
    @Test func theFirstDayNeverShowsIt() {
        var card = AskCard.pending(firstDay: nil)
        #expect(!card.shows(on: day(10)))
        card = card.opened(on: day(10))
        #expect(card == .pending(firstDay: day(10)))
        #expect(!card.shows(on: day(10)))
        #expect(card.opened(on: day(10)) == .pending(firstDay: day(10)))
    }

    @Test func theSecondDayOfUseShowsItOnEveryOpen() {
        let card = AskCard.pending(firstDay: day(10))
        #expect(card.shows(on: day(11)))
        let shown = card.opened(on: day(11))
        #expect(shown == .showing(day(11)))
        #expect(shown.shows(on: day(11)))
        #expect(shown.opened(on: day(11)) == .showing(day(11)))
    }

    @Test func theSecondDayOfUseNeedNotBeTheNextCalendarDay() {
        #expect(AskCard.pending(firstDay: day(10)).shows(on: day(40)))
        #expect(AskCard.pending(firstDay: day(10)).opened(on: day(40)) == .showing(day(40)))
    }

    @Test func theNextDayOfUseEndsIt() {
        let shown = AskCard.showing(day(11))
        #expect(!shown.shows(on: day(12)))
        #expect(shown.opened(on: day(12)) == .done)
        #expect(shown.opened(on: day(90)) == .done)
    }

    @Test func doneNeverChanges() {
        for n in [0, 10, 11, 12, 1000] {
            #expect(!AskCard.done.shows(on: day(n)))
            #expect(AskCard.done.opened(on: day(n)) == .done)
        }
    }

    @Test func aClockSetBackNeitherShowsNorRestartsIt() {
        let pending = AskCard.pending(firstDay: day(10))
        #expect(!pending.shows(on: day(9)))
        #expect(pending.opened(on: day(9)) == pending)
        #expect(!AskCard.showing(day(11)).shows(on: day(10)))
        #expect(AskCard.showing(day(11)).opened(on: day(10)) == .done)
    }

    @Test func savesAndRestoresEveryState() throws {
        for card in [AskCard.pending(firstDay: nil), .pending(firstDay: day(739_000)), .showing(day(739_001)), .done] {
            #expect(try JSONDecoder().decode(AskCard.self, from: JSONEncoder().encode(card)) == card)
        }
    }

    @Test(arguments: Array(UInt64(1)...60))
    func showsOnAtMostOneDayAndDoneIsAbsorbing(seed: UInt64) {
        var g = SeededGenerator(seed: seed &+ 900)
        var card = AskCard.pending(firstDay: nil)
        var today = Int.random(in: 700_000...740_000, using: &g)
        var daysUsed: [Int] = []
        var shownOn: Set<Int> = []
        for _ in 0..<Int.random(in: 1...40, using: &g) {
            today += [0, 0, 0, 1, 1, 2, 30].randomElement(using: &g)!
            if daysUsed.last != today { daysUsed.append(today) }
            let shows = card.shows(on: day(today))
            if shows { shownOn.insert(today) }
            let next = card.opened(on: day(today))
            #expect(shows == (next == .showing(day(today))), "seed \(seed): shows(on:) and opened(on:) disagree")
            if card == .done { #expect(next == .done, "seed \(seed): done changed") }
            card = next
        }
        #expect(shownOn.count <= 1, "seed \(seed): shown on \(shownOn.sorted())")
        #expect(shownOn == (daysUsed.count >= 2 ? [daysUsed[1]] : []), "seed \(seed): days \(daysUsed), shown on \(shownOn.sorted())")
    }

    @Test(arguments: Array(UInt64(1)...30))
    func doneStaysDoneOnAnyDays(seed: UInt64) {
        var g = SeededGenerator(seed: seed &+ 1200)
        var card = AskCard.done
        for _ in 0..<50 {
            let today = day(Int.random(in: 0...1_000_000, using: &g))
            #expect(!card.shows(on: today))
            card = card.opened(on: today)
        }
        #expect(card == .done)
    }
}
