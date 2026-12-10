import Foundation
import Testing
import HotbarCore

struct SettingsCodingTests {
    private func decode(_ json: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    }

    @Test func absentFieldsTakeTheirDefaults() throws {
        let settings = try decode("{}")
        #expect(settings == Settings())
        #expect(settings.opacity == 0.6)
        #expect(settings.placement == .dock(.centre))
        #expect(settings.globalShortcuts)
        #expect(!settings.numberKeys)
        #expect(!settings.pinned)
        #expect(settings.icon == .original)
    }

    @Test func eachFieldDecodesOnItsOwn() throws {
        let settings = try decode(#"{"opacity": 0.8, "placement": {"kind": "free"}, "globalShortcuts": false, "numberKeys": false, "icon": "tide"}"#)
        #expect(settings == Settings(opacity: 0.8, placement: .free, globalShortcuts: false, numberKeys: false, icon: .tide))
        #expect(try decode(#"{"numberKeys": false}"#) == Settings(numberKeys: false))
    }

    @Test(arguments: [(0.0, 0.4), (0.39, 0.4), (-3, 0.4), (0.4, 0.4), (0.75, 0.75), (1, 1), (1.01, 1), (40, 1)])
    func opacityClampsIntoItsRange(_ stored: Double, _ expected: Double) throws {
        #expect(try decode(#"{"opacity": \#(stored)}"#).opacity == expected)
    }

    @Test(arguments: [#"{"icon": "chalk"}"#, #"{"icon": 3}"#, #"{"placement": {"kind": "corner"}}"#, #"{"placement": "dock"}"#,
                      #"{"placement": {}}"#])
    func anUnknownIconOrPlacementFallsBackToItsDefault(_ json: String) throws {
        #expect(try decode(json) == Settings())
    }

    @Test func roundTripsEveryValue() throws {
        let placements: [Placement] = [.dock(.start), .dock(.centre), .dock(.end), .screenCentre, .free]
        for placement in placements {
            for icon in Colorway.allCases {
                let settings = Settings(opacity: 0.45, placement: placement, globalShortcuts: false, numberKeys: true, icon: icon)
                #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings)) == settings)
            }
        }
    }
}

struct StayOpenMigrationTests {
    private func decode(_ json: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    }

    @Test func aFileFromBeforeTheChoiceKeepsPinOpen() throws {
        #expect(try decode(#"{"pinned": true}"#).stayOpen == .untilClicked)
        #expect(try decode(#"{"pinned": false}"#).stayOpen == .standard)
        #expect(try decode("{}").stayOpen == .standard)
    }

    @Test func theNewChoiceWinsOverPinned() throws {
        #expect(try decode(#"{"stayOpen": "whilePointerInside", "pinned": true}"#).stayOpen == .whilePointerInside)
        #expect(try decode(#"{"stayOpen": "standard", "pinned": true}"#).stayOpen == .standard)
    }

    @Test func anUnknownChoiceFallsBackToPinned() throws {
        #expect(try decode(#"{"stayOpen": "forever", "pinned": true}"#).stayOpen == .untilClicked)
        #expect(try decode(#"{"stayOpen": 2}"#).stayOpen == .standard)
    }

    @Test(arguments: StayOpen.allCases)
    func everyChoiceRoundTripsAndWritesPinnedForOlderBuilds(_ stayOpen: StayOpen) throws {
        let data = try JSONEncoder().encode(Settings(stayOpen: stayOpen))
        #expect(try JSONDecoder().decode(Settings.self, from: data).stayOpen == stayOpen)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["stayOpen"] as? String == stayOpen.rawValue)
        #expect(object["pinned"] as? Bool == (stayOpen == .untilClicked))
    }

    @Test func pinOpenReadsAndWritesTheChoice() {
        var settings = Settings(stayOpen: .whilePointerInside)
        #expect(!settings.pinned)
        settings.pinned = true
        #expect(settings.stayOpen == .untilClicked)
        settings.pinned = false
        #expect(settings.stayOpen == .standard)
    }
}

struct StayOpenPolicyTests {
    @Test func eachChoiceClosesOnItsOwnEvents() {
        #expect(StayOpen.standard.closesOnOutsideClick && StayOpen.standard.closesOnLaunch && !StayOpen.standard.closesWhenPointerLeaves)
        #expect(StayOpen.whilePointerInside.closesOnOutsideClick && !StayOpen.whilePointerInside.closesOnLaunch)
        #expect(StayOpen.whilePointerInside.closesWhenPointerLeaves)
        #expect(!StayOpen.untilClicked.closesOnOutsideClick && !StayOpen.untilClicked.closesOnLaunch && !StayOpen.untilClicked.closesWhenPointerLeaves)
        #expect(StayOpen.allCases.filter(\.floats) == [.untilClicked])
    }

    @Test func pointerModeLogsItsOwnHide() {
        #expect(Dismissal.pointerLeft.reason == .pointerLeft)
        #expect(HideReason.pointerLeft.rawValue == "pointer_left")
    }
}

struct PointerStayTests {
    @Test func aShelfOpenedAwayFromThePointerWaitsForAVisit() {
        var stay = PointerStay()
        stay.pointer(inside: false, at: 0)
        #expect(!stay.armed)
        #expect(stay.deadline == nil)
        #expect(!stay.closes(at: 60))
    }

    @Test func leavingClosesAfterTheGrace() {
        var stay = PointerStay()
        stay.pointer(inside: true, at: 0)
        stay.pointer(inside: false, at: 1)
        #expect(stay.deadline == 1 + stay.wait)
        #expect(!stay.closes(at: 1 + stay.wait / 2))
        #expect(stay.closes(at: 1 + stay.wait))
    }

    @Test func brushingPastTheEdgeKeepsItOpen() {
        var stay = PointerStay()
        stay.pointer(inside: true, at: 0)
        stay.pointer(inside: false, at: 1)
        stay.pointer(inside: true, at: 1.1)
        #expect(stay.deadline == nil)
        #expect(!stay.closes(at: 5))
    }

    @Test func moreMovesOutsideDontPushTheDeadline() {
        var stay = PointerStay()
        stay.pointer(inside: true, at: 0)
        stay.pointer(inside: false, at: 1)
        stay.pointer(inside: false, at: 1.2)
        #expect(stay.deadline == 1 + stay.wait)
    }
}

struct DockAutohideTimingTests {
    @Test func unsetValuesTakeMacOSDefaults() {
        let timing = DockAutohideTiming(autohideDelay: nil, autohideTimeModifier: nil)
        #expect(timing == .standard)
        #expect(timing.leaveWait == 0.7)
    }

    @Test func theWaitFollowsTheDock() {
        #expect(DockAutohideTiming(autohideDelay: NSNumber(value: 0.1), autohideTimeModifier: NSNumber(value: 0.25)).leaveWait == 0.35)
        #expect(DockAutohideTiming(autohideDelay: NSNumber(value: 1), autohideTimeModifier: NSNumber(value: 1.5)).leaveWait == 2.5)
        #expect(DockAutohideTiming(autohideDelay: "0.3", autohideTimeModifier: " 0.2 ").leaveWait == 0.5)
    }

    @Test func eachValueFallsBackOnItsOwn() {
        let timing = DockAutohideTiming(autohideDelay: NSNumber(value: 0), autohideTimeModifier: "fast")
        #expect(timing.delay == 0)
        #expect(timing.duration == DockAutohideTiming.standard.duration)
    }

    @Test func anInstantDockStillLeavesAMomentAndASlowOneIsCapped() {
        #expect(DockAutohideTiming(autohideDelay: NSNumber(value: 0), autohideTimeModifier: NSNumber(value: 0)).leaveWait == DockAutohideTiming.shortest)
        #expect(DockAutohideTiming(autohideDelay: NSNumber(value: -1), autohideTimeModifier: NSNumber(value: -1)).leaveWait == DockAutohideTiming.shortest)
        #expect(DockAutohideTiming(autohideDelay: NSNumber(value: 30), autohideTimeModifier: NSNumber(value: 2)).leaveWait == DockAutohideTiming.longest)
        #expect(DockAutohideTiming(autohideDelay: NSNumber(value: Double.nan), autohideTimeModifier: nil) == .standard)
    }

    @Test func pointerModeWaitsForTheDocksTiming() {
        var stay = PointerStay(dock: DockAutohideTiming(delay: 0, duration: 1))
        stay.pointer(inside: true, at: 0)
        stay.pointer(inside: false, at: 2)
        #expect(!stay.closes(at: 2.9))
        #expect(stay.closes(at: 3))
    }
}

struct PlacementCodingTests {
    private func json<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try #require(String(data: encoder.encode(value), encoding: .utf8))
    }

    @Test func writesTheDocumentedShapes() throws {
        #expect(try json(Placement.dock(.centre)) == #"{"alignment":"centre","kind":"dock"}"#)
        #expect(try json(Placement.dock(.start)) == #"{"alignment":"start","kind":"dock"}"#)
        #expect(try json(Placement.dock(.end)) == #"{"alignment":"end","kind":"dock"}"#)
        #expect(try json(Placement.screenCentre) == #"{"kind":"screenCentre"}"#)
        #expect(try json(Placement.free) == #"{"kind":"free"}"#)
    }

    @Test(arguments: [
        (#"{"kind": "dock", "alignment": "start"}"#, Placement.dock(.start)),
        (#"{"kind": "dock", "alignment": "end"}"#, .dock(.end)),
        (#"{"kind": "dock"}"#, .dock(.centre)),
        (#"{"kind": "dock", "alignment": "middle"}"#, .dock(.centre)),
        (#"{"kind": "screenCentre", "alignment": "end"}"#, .screenCentre),
        (#"{"kind": "free"}"#, .free),
    ])
    func reads(_ json: String, _ expected: Placement) throws {
        #expect(try JSONDecoder().decode(Placement.self, from: Data(json.utf8)) == expected)
    }

    @Test func refusesAnUnknownKind() {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Placement.self, from: Data(#"{"kind": "corner"}"#.utf8)) }
    }
}

struct SetSettingsTests {
    @Test func replacesTheSettingsAndNothingElse() throws {
        var library = Library(emptyPage: "Work")
        try library.apply(.setToggleShortcut(.legacyToggle))
        let before = library
        let settings = Settings(opacity: 1, placement: .screenCentre, globalShortcuts: false, numberKeys: false, icon: .ember)
        try library.apply(.setSettings(settings))
        #expect(library.settings == settings)
        #expect(library.pages == before.pages)
        #expect(library.toggleShortcut == before.toggleShortcut)
    }

    @Test(arguments: [0.4, 0.5, 1])
    func takesAnyOpacityInRange(_ opacity: Double) throws {
        var library = Library(emptyPage: "Work")
        try library.apply(.setSettings(Settings(opacity: opacity)))
        #expect(library.settings.opacity == opacity)
    }

    @Test(arguments: [0.39, 0, -1, 1.0001, 2, .infinity, -.infinity])
    func refusesAnOpacityOutOfRangeAndChangesNothing(_ opacity: Double) {
        var library = Library(emptyPage: "Work")
        let before = library
        #expect(throws: EditError.opacityOutOfRange(opacity)) { try library.apply(.setSettings(Settings(opacity: opacity))) }
        #expect(library == before)
    }

    @Test func refusesNaN() {
        var library = Library(emptyPage: "Work")
        #expect(throws: EditError.self) { try library.apply(.setSettings(Settings(opacity: .nan))) }
        #expect(library.settings == Settings())
    }

    @Test func aLibraryCannotBeBuiltWithAnOpacityOutOfRange() {
        #expect(throws: EditError.opacityOutOfRange(0.1)) {
            try Library(pages: [Page(title: "Work")], settings: Settings(opacity: 0.1))
        }
    }
}

struct SchemaMigrationTests {
    private func decode(_ json: String) throws -> LibraryCodec.Decoded {
        try LibraryCodec.decode(Data(json.utf8))
    }

    @Test func aSchemaOneFileGetsTheLegacyToggleAndDefaultSettings() throws {
        let decoded = try decode(#"{"schema": 1, "pages": [{"id": "p", "title": "Work", "items": []}]}"#)
        #expect(decoded.schema == 1)
        #expect(!decoded.isReadOnly)
        #expect(decoded.library.toggleShortcut == .legacyToggle)
        #expect(decoded.library.toggleShortcut?.display == "⌃⌥⌘H")
        #expect(decoded.library.settings == Settings())
    }

    @Test func aSchemaOneFileWhosePageOwnsTheLegacyComboLoadsWithoutAToggle() throws {
        let json = #"{"schema": 1, "pages": [{"id": "p", "title": "Work", "items": [], "shortcut": {"keyCode": 4, "modifiers": 13}}]}"#
        let decoded = try decode(json)
        #expect(decoded.library.pages[0].shortcut == .legacyToggle)
        #expect(decoded.library.toggleShortcut == nil)
        #expect(decoded.library.owner(of: .legacyToggle) == .page(PageID(rawValue: "p")))
    }

    @Test func aSchemaOneFileKeepsAToggleItAlreadyNames() throws {
        let json = #"{"schema": 1, "pages": [{"id": "p", "title": "Work", "items": []}], "toggleShortcut": {"keyCode": 49, "modifiers": 4}}"#
        #expect(try decode(json).library.toggleShortcut == Shortcut(keyCode: 0x31, modifiers: [.option]))
    }

    @Test func aSchemaTwoFileWithoutAToggleStaysWithoutOne() throws {
        let decoded = try decode(#"{"schema": 2, "pages": [{"id": "p", "title": "Work", "items": []}]}"#)
        #expect(decoded.library.toggleShortcut == nil)
        #expect(decoded.library.settings == Settings())
    }

    @Test func aSchemaTwoFileReadsItsSettings() throws {
        let json = #"""
            {"schema": 2, "pages": [{"id": "p", "title": "Work", "items": []}],
             "settings": {"opacity": 0.9, "placement": {"kind": "dock", "alignment": "end"}, "globalShortcuts": false, "icon": "frost"}}
            """#
        let settings = try decode(json).library.settings
        #expect(settings == Settings(opacity: 0.9, placement: .dock(.end), globalShortcuts: false, numberKeys: false, icon: .frost))
    }

    @Test func aSavedMigrationIsSchemaTwoAndStable() throws {
        let migrated = try decode(#"{"schema": 1, "pages": [{"id": "p", "title": "Work", "items": []}]}"#).library
        let data = try LibraryCodec.encode(migrated)
        let reread = try LibraryCodec.decode(data)
        #expect(reread.schema == 2)
        #expect(reread.library == migrated)
        #expect(try LibraryCodec.encode(reread.library) == data)
    }

    @Test func roundTripsNonDefaultSettings() throws {
        let settings = Settings(opacity: 0.4, placement: .free, globalShortcuts: false, numberKeys: false, icon: .ivory)
        let library = try Library(pages: [Page(title: "Work")], toggleShortcut: nil, settings: settings)
        let decoded = try LibraryCodec.decode(LibraryCodec.encode(library))
        #expect(decoded.library == library)
        #expect(decoded.library.settings == settings)
    }

    @Test func firstLaunchHasTheLegacyToggleAndDefaultSettings() {
        let library = Library.firstLaunch(dockApps: [])
        #expect(library.toggleShortcut == .legacyToggle)
        #expect(library.settings == Settings())
    }
}
