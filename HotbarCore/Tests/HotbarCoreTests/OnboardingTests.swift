import Foundation
import Testing
import HotbarCore

private let safari = AppRef(bundleID: "com.apple.Safari", path: "/Applications/Safari.app")
private let notes = AppRef(bundleID: "com.apple.Notes", path: "/System/Applications/Notes.app")
private let mail = AppRef(bundleID: "com.apple.mail", path: "/System/Applications/Mail.app")

private func applied(_ answer: Onboarding.Answer, to library: Library) throws -> Library {
    var next = library
    for edit in Onboarding.edits(for: answer, in: library) { try next.apply(edit) }
    #expect(invariantViolation(next) == nil)
    return next
}

private func apps(_ n: Int) -> [AppRef] {
    (0..<n).map { AppRef(bundleID: "app.\($0)", path: "/Applications/App \($0).app") }
}

struct OnboardingLaunchTests {
    @Test func aFreshLibraryStartsAtWelcome() {
        #expect(Onboarding.launchStep(record: nil, freshLibrary: true, writable: true) == .welcome)
    }

    @Test func anExistingLibraryWithNoRecordIsAUserFromBeforeOnboarding() {
        #expect(Onboarding.launchStep(record: nil, freshLibrary: false, writable: true) == nil)
    }

    @Test func aRunInterruptedPartwayResumesAtItsStep() {
        for step in OnboardingStep.allCases {
            #expect(Onboarding.launchStep(record: .at(step), freshLibrary: false, writable: true) == step)
            #expect(Onboarding.launchStep(record: .at(step), freshLibrary: true, writable: true) == step)
        }
    }

    @Test func aFinishedRunNeverShowsAgainWhileTheLibraryIsThere() {
        #expect(Onboarding.launchStep(record: .finished, freshLibrary: false, writable: true) == nil)
    }

    @Test func aLibraryThatWentMissingAfterFinishingStartsOver() {
        #expect(Onboarding.launchStep(record: .finished, freshLibrary: true, writable: true) == .welcome)
    }

    @Test func aRunThatCantWriteNeverShowsIt() {
        #expect(Onboarding.launchStep(record: nil, freshLibrary: true, writable: false) == nil)
        #expect(Onboarding.launchStep(record: .at(.look), freshLibrary: false, writable: false) == nil)
    }

    @Test func theRecordRoundTripsThroughItsStoredString() {
        let records = OnboardingStep.allCases.map(OnboardingRecord.at) + [.finished]
        for record in records { #expect(OnboardingRecord(stored: record.stored) == record) }
        #expect(OnboardingRecord(stored: nil) == nil)
        #expect(OnboardingRecord(stored: "dockScroll") == nil)
    }

    @Test func theStartingLibraryAssumesNothing() {
        let library = Onboarding.startingLibrary()
        #expect(library.pages.count == 1)
        #expect(library.pages[0].title == "Untitled")
        #expect(library.pages[0].items.isEmpty)
        #expect(library.pages[0].shortcut == Shortcut(keyCode: 0x12, modifiers: [.option, .command]))
        #expect(library.toggleShortcut == nil)
        #expect(library.settings == Settings())
    }
}

struct OnboardingStepTests {
    @Test func theStepsRunInTheBoardsOrderWithoutDockScroll() {
        #expect(OnboardingStep.allCases == [.welcome, .shortcut, .firstPage, .icon, .look, .placement, .login, .done])
    }

    @Test func continueWalksForwardAndEndsAfterDone() {
        var step: OnboardingStep? = .welcome
        var seen: [OnboardingStep] = []
        while let current = step {
            seen.append(current)
            step = current.next
        }
        #expect(seen == OnboardingStep.allCases)
    }

    @Test func backGoesOneStepAndWelcomeHasNone() {
        #expect(!OnboardingStep.welcome.hasBack)
        #expect(OnboardingStep.welcome.previous == .welcome)
        for step in OnboardingStep.allCases.dropFirst() {
            #expect(step.hasBack)
            #expect(step.previous.next == step)
        }
    }

    @Test func onlyShortcutAndFirstPageSkip() {
        #expect(OnboardingStep.allCases.filter(\.skippable) == [.shortcut, .firstPage])
    }

    @Test func theDotsCountTheStepsShown() {
        #expect(OnboardingStep.welcome.dot == (0, 8))
        #expect(OnboardingStep.done.dot == (7, 8))
    }

    @Test func continueWaitsForEachPick() {
        let library = Onboarding.startingLibrary()
        let empty = Onboarding.Draft()
        #expect(Onboarding.canContinue(.welcome, library: library, draft: empty))
        #expect(!Onboarding.canContinue(.shortcut, library: library, draft: empty))
        #expect(!Onboarding.canContinue(.firstPage, library: library, draft: empty))
        #expect(!Onboarding.canContinue(.firstPage, library: library, draft: .init(title: "   ")))
        #expect(Onboarding.canContinue(.firstPage, library: library, draft: .init(title: "Work")))
        #expect(!Onboarding.canContinue(.icon, library: library, draft: empty))
        #expect(Onboarding.canContinue(.icon, library: library, draft: .init(icon: .tide)))
        #expect(!Onboarding.canContinue(.look, library: library, draft: empty))
        #expect(Onboarding.canContinue(.look, library: library, draft: .init(opacity: 0.6)))
        #expect(!Onboarding.canContinue(.placement, library: library, draft: empty))
        #expect(!Onboarding.canContinue(.placement, library: library, draft: .init(placement: .free)))
        #expect(!Onboarding.canContinue(.placement, library: library, draft: .init(stayOpen: .standard)))
        #expect(Onboarding.canContinue(.placement, library: library, draft: .init(placement: .free, stayOpen: .whilePointerInside)))
        #expect(Onboarding.canContinue(.login, library: library, draft: empty))
        #expect(Onboarding.canContinue(.done, library: library, draft: empty))
    }

    @Test func continueOnShortcutsWaitsForTheToggleAndOneToNine() throws {
        let start = Onboarding.startingLibrary()
        let library = try applied(.shortcut(Onboarding.recommendedShortcut), to: start)
        #expect(!Onboarding.canContinue(.shortcut, library: library, draft: .init()))
        #expect(Onboarding.canContinue(.shortcut, library: library, draft: .init(numberKeys: false)))
        #expect(!Onboarding.canContinue(.shortcut, library: start, draft: .init(numberKeys: true)))
    }

    @Test func numberKeysOffAndClickAwayAreRecommended() {
        #expect(!Onboarding.recommendedNumberKeys)
        #expect(Onboarding.recommendedStayOpen == .standard)
    }
}

struct OnboardingAnswerTests {
    @Test func aShortcutBecomesTheToggleAndSkipLeavesNone() throws {
        let start = Onboarding.startingLibrary()
        let set = try applied(.shortcut(Onboarding.recommendedShortcut), to: start)
        #expect(set.toggleShortcut == Onboarding.recommendedShortcut)
        let skipped = try applied(.shortcut(nil), to: set)
        #expect(skipped.toggleShortcut == nil)
        #expect(skipped.pages == start.pages)
    }

    @Test func theFirstPageTakesItsNameAndApps() throws {
        let start = Onboarding.startingLibrary()
        let page = try applied(.firstPage(title: "  Work ", apps: [safari, notes]), to: start)
        #expect(page.pages[0].id == start.pages[0].id)
        #expect(page.pages[0].title == "Work")
        #expect(page.pages[0].items == [safari, notes])
        #expect(page.pages[0].shortcut == start.pages[0].shortcut)
    }

    @Test func answeringAgainReplacesThePicks() throws {
        let first = try applied(.firstPage(title: "Work", apps: [safari, notes]), to: Onboarding.startingLibrary())
        let second = try applied(.firstPage(title: "Work", apps: [mail, safari]), to: first)
        #expect(second.pages[0].items == [mail, safari])
        #expect(Onboarding.edits(for: .firstPage(title: "Work", apps: [mail, safari]), in: second).isEmpty)
    }

    @Test func anEmptyNameIsUntitled() throws {
        let page = try applied(.firstPage(title: " ", apps: [safari]), to: Onboarding.startingLibrary())
        #expect(page.pages[0].title == "Untitled")
    }

    @Test func pastTwentyFourAndRepeatsAreDropped() throws {
        let many = apps(30) + [apps(1)[0]]
        let page = try applied(.firstPage(title: "Lots", apps: many), to: Onboarding.startingLibrary())
        #expect(page.pages[0].items == Array(apps(24)))
    }

    @Test func skippingTheFirstPageLeavesAnEmptyUntitledPage() throws {
        let named = try applied(.firstPage(title: "Work", apps: [safari, notes]), to: Onboarding.startingLibrary())
        let skipped = try applied(.skipFirstPage, to: named)
        #expect(skipped.pages[0].title == "Untitled")
        #expect(skipped.pages[0].items.isEmpty)
        #expect(skipped.pages[0].id == named.pages[0].id)
    }

    @Test func eachPickWritesOnlyItsSetting() throws {
        let start = Onboarding.startingLibrary()
        let icon = try applied(.icon(.tide), to: start)
        #expect(icon.settings == Settings(icon: .tide))
        let look = try applied(.opacity(0.734), to: icon)
        #expect(look.settings == Settings(opacity: 0.73, icon: .tide))
        let placed = try applied(.placement(.dock(.start)), to: look)
        #expect(placed.settings == Settings(opacity: 0.73, placement: .dock(.start), icon: .tide))
        #expect(placed.pages == start.pages)
        #expect(placed.toggleShortcut == nil)
    }

    @Test func numberKeysAndClosesOnWriteOnlyTheirSettings() throws {
        let start = Onboarding.startingLibrary()
        let keys = try applied(.numberKeys(true), to: start)
        #expect(keys.settings == Settings(numberKeys: true))
        let closes = try applied(.stayOpen(.untilClicked), to: keys)
        #expect(closes.settings == Settings(numberKeys: true, stayOpen: .untilClicked))
        #expect(closes.pages == start.pages)
    }

    @Test func skippingShortcutsLeavesNoToggleAndOneToNineOff() throws {
        var library = try applied(.shortcut(Onboarding.recommendedShortcut), to: Onboarding.startingLibrary())
        library = try applied(.numberKeys(true), to: library)
        let skipped = try applied(.skipShortcuts, to: library)
        #expect(skipped.toggleShortcut == nil)
        #expect(!skipped.settings.numberKeys)
        #expect(skipped.pages == library.pages)
    }

    @Test func opacityStaysInRange() throws {
        let start = Onboarding.startingLibrary()
        #expect(try applied(.opacity(0.1), to: start).settings.opacity == 0.4)
        #expect(try applied(.opacity(1.4), to: start).settings.opacity == 1)
    }

    @Test func aWholeRunWritesEveryAnswerAndNothingElse() throws {
        var library = Onboarding.startingLibrary()
        let answers: [Onboarding.Answer] = [.shortcut(Onboarding.recommendedShortcut), .firstPage(title: "Work", apps: [safari]),
                                            .icon(.ember), .opacity(0.8), .placement(.screenCentre)]
        for answer in answers { library = try applied(answer, to: library) }
        #expect(library.toggleShortcut == Onboarding.recommendedShortcut)
        #expect(library.pages.map(\.title) == ["Work"])
        #expect(library.pages[0].items == [safari])
        #expect(library.settings == Settings(opacity: 0.8, placement: .screenCentre, icon: .ember))
    }
}

struct OnboardingDraftTests {
    @Test func aPickedAppMovesToTheCellItsDroppedOn() {
        var draft = Onboarding.Draft(apps: [safari, notes, mail])
        let first = draft.move(mail, to: 0)
        #expect(first)
        #expect(draft.apps == [mail, safari, notes])
        let second = draft.move(mail, to: 2)
        #expect(second)
        #expect(draft.apps == [safari, notes, mail])
    }

    @Test func aDropPastTheLastAppGoesToTheEnd() {
        var draft = Onboarding.Draft(apps: [safari, notes, mail])
        let moved = draft.move(safari, to: 20)
        #expect(moved)
        #expect(draft.apps == [notes, mail, safari])
    }

    @Test func aDropOnItsOwnCellOrOfAnUnpickedAppChangesNothing() {
        var draft = Onboarding.Draft(apps: [safari, notes])
        let own = draft.move(notes, to: 1)
        let unpicked = draft.move(mail, to: 0)
        #expect(!own)
        #expect(!unpicked)
        #expect(draft.apps == [safari, notes])
    }

    @Test func thePreviewOpensAGapWhereTheAppWouldLand() {
        let draft = Onboarding.Draft(apps: [safari, notes, mail])
        #expect(draft.preview(moving: mail, over: 0) == [nil, safari, notes])
        #expect(draft.preview(moving: safari, over: 2) == [notes, mail, nil])
    }

    @Test func theDraftSurvivesAQuit() {
        let draft = Onboarding.Draft(title: "Work", apps: [safari], icon: .tide, opacity: 0.8, placement: .dock(.end), numberKeys: false, stayOpen: .whilePointerInside)
        #expect(Onboarding.Draft(stored: draft.stored) == draft)
        #expect(Onboarding.Draft(stored: nil) == Onboarding.Draft())
        #expect(Onboarding.Draft(stored: Data("not json".utf8)) == Onboarding.Draft())
    }

    @Test func aDockAppTogglesOnAndOff() {
        var draft = Onboarding.Draft()
        draft.toggle(safari)
        draft.toggle(notes)
        #expect(draft.apps == [safari, notes])
        draft.toggle(safari)
        #expect(draft.apps == [notes])
    }

    @Test func theTwentyFifthAppIsRefused() {
        var draft = Onboarding.Draft(apps: apps(24))
        let added = draft.add(safari)
        #expect(!added)
        draft.toggle(safari)
        #expect(draft.apps.count == 24)
        #expect(!draft.apps.contains(safari))
    }

    @Test func theSamePathGoesInOnce() {
        var draft = Onboarding.Draft(apps: [safari])
        let added = draft.add(AppRef(bundleID: "other", path: safari.path))
        #expect(!added)
        #expect(draft.apps == [safari])
    }

    @Test func aRevisitedFirstPageShowsTheLibrary() throws {
        let start = Onboarding.startingLibrary()
        #expect(Onboarding.Draft.firstPage(of: start) == .init())
        let named = try applied(.firstPage(title: "Work", apps: [safari]), to: start)
        #expect(Onboarding.Draft.firstPage(of: named) == .init(title: "Work", apps: [safari]))
    }
}

struct OnboardingShortcutTests {
    @Test func theRecommendedRowNeedsAFreeCombination() throws {
        let start = Onboarding.startingLibrary()
        #expect(Onboarding.offersRecommendedShortcut(in: start, system: [:], carbonTaken: false))
        #expect(!Onboarding.offersRecommendedShortcut(in: start, system: [:], carbonTaken: true))
        #expect(!Onboarding.offersRecommendedShortcut(in: start, system: [Onboarding.recommendedShortcut: "Spotlight"], carbonTaken: false))
        var paged = start
        try paged.apply(.setPageShortcut(start.pages[0].id, Onboarding.recommendedShortcut))
        #expect(!Onboarding.offersRecommendedShortcut(in: paged, system: [:], carbonTaken: false))
    }

    @Test func itsStillOfferedOnceItIsTheToggle() throws {
        let set = try applied(.shortcut(Onboarding.recommendedShortcut), to: Onboarding.startingLibrary())
        #expect(Onboarding.offersRecommendedShortcut(in: set, system: [:], carbonTaken: true))
    }

    @Test func capsSplitModifiersFromTheKey() {
        #expect(Onboarding.recommendedShortcut.caps == ["⌥", "⇧", "Space"])
        #expect(Shortcut.legacyToggle.caps == ["⌃", "⌥", "⌘", "H"])
    }
}

struct ShortcutTrialTests {
    @Test func aPressThatArrivesWorks() {
        #expect(ShortcutTrial.waiting.modifiersDown(at: 10).pressed() == .works)
        #expect(ShortcutTrial.waiting.pressed() == .works)
    }

    @Test func waitingAloneNeverFails() {
        #expect(ShortcutTrial.waiting.tick(at: 1000) == .waiting)
    }

    @Test func threeSecondsAfterTheModifiersWithoutAPressFails() {
        let pressing = ShortcutTrial.waiting.modifiersDown(at: 10)
        #expect(pressing.tick(at: 12.9) == pressing)
        #expect(pressing.tick(at: 13) == .failed)
    }

    @Test func modifiersAgainDontRestartTheClock() {
        let pressing = ShortcutTrial.waiting.modifiersDown(at: 10).modifiersDown(at: 12)
        #expect(pressing.tick(at: 13) == .failed)
    }

    @Test func afterAFailureTheNextTryStartsOver() {
        #expect(ShortcutTrial.failed.modifiersDown(at: 20) == .pressing(since: 20))
        #expect(ShortcutTrial.works.modifiersDown(at: 20) == .works)
    }
}
