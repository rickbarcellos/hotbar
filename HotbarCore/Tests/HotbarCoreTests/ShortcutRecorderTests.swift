import Foundation
import Testing
import HotbarCore

private func combo(_ keyCode: UInt16, _ modifiers: Shortcut.Modifiers) -> Shortcut {
    Shortcut(keyCode: keyCode, modifiers: modifiers)
}

private let optionCommand1 = combo(0x12, [.option, .command])
private let optionCommand2 = combo(0x13, [.option, .command])
private let optionSpace = combo(0x31, [.option])
private let commandSpace = combo(0x31, [.command])
private let f5: UInt16 = 0x60

struct ShortcutDisplayTests {
    @Test(arguments: [
        (combo(0x12, [.option, .command]), "⌥⌘1"),
        (Shortcut.legacyToggle, "⌃⌥⌘H"),
        (combo(0x31, [.option]), "⌥ Space"),
        (combo(0x31, [.option, .shift]), "⌥⇧ Space"),
        (combo(0x28, [.command, .shift, .option, .control]), "⌃⌥⇧⌘K"),
        (combo(0x60, []), "F5"),
        (combo(0x60, [.command]), "⌘ F5"),
        (combo(0x74, [.control]), "⌃ Page Up"),
        (combo(0x24, [.command]), "⌘ Return"),
        (combo(0x7B, [.option, .command]), "⌥⌘←"),
        (combo(0x2B, [.command]), "⌘,"),
        (combo(0x75, [.command]), "⌘⌦"),
        (combo(0x00, [.command]), "⌘A"),
        (combo(0x7F, [.command]), "⌘?"),
    ])
    func printsLikeAMacMenu(_ shortcut: Shortcut, _ text: String) {
        #expect(shortcut.display == text)
    }

    @Test func namesEveryLetterAndDigitOnce() {
        let letters: [UInt16] = [0x00, 0x0B, 0x08, 0x02, 0x0E, 0x03, 0x05, 0x04, 0x22, 0x26, 0x28, 0x25, 0x2E, 0x2D, 0x1F, 0x23,
                                 0x0C, 0x0F, 0x01, 0x11, 0x20, 0x09, 0x0D, 0x07, 0x10, 0x06]
        #expect(letters.map { combo($0, []).keyName ?? "" }.joined() == "ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let digits: [UInt16] = [0x1D, 0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19]
        #expect(digits.map { combo($0, []).keyName ?? "" }.joined() == "0123456789")
    }

    @Test func namesTheFunctionKeys() {
        let codes: [UInt16] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A,
                               0x40, 0x4F, 0x50, 0x5A]
        #expect(codes.map { combo($0, []).keyName } == (1...20).map { "F\($0)" })
    }

    @Test(arguments: [0x35, 0x39, 0x38, 0x37, 0x3A, 0x3B, 0x52, 0x4C, 0x7F, 0xFFFF] as [UInt16])
    func takesNoNameForKeysItCannotRecord(_ keyCode: UInt16) {
        #expect(combo(keyCode, [.command]).keyName == nil)
    }
}

struct LibraryShortcutOwnerTests {
    let work = Page(id: PageID(rawValue: "work"), title: "Work")
    let dev = Page(id: PageID(rawValue: "dev"), title: "Dev")

    @Test func findsTheToggleAndEachPagesOwn() throws {
        let own = combo(0x28, [.control, .option])
        let library = try Library(pages: [Page(id: work.id, title: "Work", shortcut: optionCommand1), Page(id: dev.id, title: "Dev", shortcut: own)],
                                  toggleShortcut: optionSpace)
        #expect(library.owner(of: optionSpace) == .toggle)
        #expect(library.owner(of: own) == .page(dev.id))
        #expect(library.owner(of: optionCommand1) == .page(work.id))
        #expect(library.owner(of: optionCommand2) == nil)
        #expect(library.owner(of: commandSpace) == nil)
    }

    @Test func aPageWithoutAShortcutOwnsNoPositionalDefault() throws {
        let library = try Library(pages: [work, dev])
        #expect(library.owner(of: optionCommand1) == nil)
        #expect(library.owner(of: optionCommand2) == nil)
    }

    @Test func aSchemaOneFilesPositionalDefaultsBelongToTheirPagesAfterMigration() throws {
        let pages = (0..<11).map { Page(id: PageID(rawValue: "p\($0)"), title: "P\($0)") }
        var migrated = pages
        for (index, shortcut) in Library.positionalShortcuts(pages, toggle: nil).enumerated() { migrated[index].shortcut = shortcut }
        let library = try Library(pages: migrated)
        #expect(library.owner(of: combo(0x19, [.option, .command])) == .page(PageID(rawValue: "p8")))
        #expect(library.pageShortcuts.suffix(2) == [nil, nil])
        #expect(library.owner(of: combo(0x1D, [.option, .command])) == nil)
    }

    @Test func assignBuildsTheEditForTheTarget() throws {
        #expect(Library.assign(optionSpace, to: .toggle) == .setToggleShortcut(optionSpace))
        #expect(Library.assign(nil, to: .toggle) == .setToggleShortcut(nil))
        #expect(Library.assign(optionCommand2, to: .page(work.id)) == .setPageShortcut(work.id, optionCommand2))
        #expect(Library.assign(nil, to: .page(work.id)) == .setPageShortcut(work.id, nil))

        var library = try Library(pages: [work, dev])
        try library.apply(Library.assign(optionSpace, to: .toggle))
        try library.apply(Library.assign(optionCommand1, to: .page(dev.id)))
        #expect(library.owner(of: optionSpace) == .toggle)
        #expect(library.owner(of: optionCommand1) == .page(dev.id))
    }
}

struct ShortcutVerdictTests {
    let work = Page(id: PageID(rawValue: "work"), title: "Work", shortcut: optionCommand1)
    let dev = Page(id: PageID(rawValue: "dev"), title: "Dev", shortcut: optionCommand2)
    var library: Library { try! Library(pages: [work, dev], toggleShortcut: optionSpace) }
    let system: [Shortcut: String] = [commandSpace: "Spotlight", combo(0x14, [.shift, .command]): "Screenshots"]

    private func verdict(_ shortcut: Shortcut, for target: ShortcutTarget = .toggle, system: [Shortcut: String]? = nil,
                         carbonTaken: Bool = false) -> ShortcutVerdict {
        ShortcutVerdict.of(shortcut, for: target, in: library, system: system ?? self.system, carbonTaken: carbonTaken)
    }

    @Test func aFreeCombinationIsAvailable() {
        #expect(verdict(combo(0x28, [.control, .option])) == .available)
        #expect(verdict(combo(0x28, [.control, .option]), for: .page(dev.id)) == .available)
    }

    @Test(arguments: [combo(0x28, []), combo(0x28, [.shift]), combo(0x31, []), combo(0x24, [.shift])])
    func aKeyWithoutCommandOptionOrControlIsInvalid(_ shortcut: Shortcut) {
        #expect(verdict(shortcut) == .invalid)
    }

    @Test func aFunctionKeyMayGoBare() {
        #expect(verdict(combo(f5, [])) == .available)
        #expect(verdict(combo(f5, [.shift])) == .available)
        #expect(verdict(combo(0x5A, [])) == .available)
    }

    @Test func aKeyItCannotNameIsInvalidBeforeAnythingElse() {
        let escape = combo(0x35, [.command])
        let library = try! Library(pages: [work], toggleShortcut: escape)
        #expect(ShortcutVerdict.of(escape, for: .page(work.id), in: library, system: [escape: "Spotlight"], carbonTaken: true) == .invalid)
    }

    @Test func hotbarsOwnShortcutsComeBeforeMacOSAndCarbon() {
        #expect(verdict(optionSpace, for: .page(work.id), system: [optionSpace: "Spotlight"], carbonTaken: true) == .hotbar(.toggle))
        #expect(verdict(optionCommand2, system: [optionCommand2: "Spotlight"], carbonTaken: true) == .hotbar(.page(dev.id)))
        #expect(verdict(optionCommand1, for: .page(dev.id)) == .hotbar(.page(work.id)))
    }

    @Test func macOSComesBeforeCarbon() {
        #expect(verdict(commandSpace, carbonTaken: true) == .system("Spotlight"))
        #expect(verdict(commandSpace, carbonTaken: false) == .system("Spotlight"))
    }

    @Test func carbonsRefusalIsAnotherApp() {
        #expect(verdict(combo(0x28, [.control, .option]), carbonTaken: true) == .otherApp)
    }

    @Test func reRecordingATargetsOwnCombinationIsAvailableEvenThoughCarbonSaysTaken() {
        #expect(verdict(optionSpace, for: .toggle, carbonTaken: true) == .available)
        #expect(verdict(optionCommand1, for: .page(work.id), carbonTaken: true) == .available)
        #expect(verdict(optionCommand2, for: .page(dev.id), carbonTaken: true) == .available)
    }

    @Test func macOSStillNamesItselfOnATargetsOwnCombination() {
        #expect(verdict(optionSpace, for: .toggle, system: [optionSpace: "Input Sources"], carbonTaken: true) == .system("Input Sources"))
    }

    @Test func messagesAreOneShortLine() {
        let title = { (id: PageID) in id == PageID(rawValue: "work") ? "Work" : nil }
        #expect(ShortcutVerdict.available.message(pageTitle: title) == nil)
        #expect(ShortcutVerdict.invalid.message(pageTitle: title) == "Add ⌘, ⌥ or ⌃")
        #expect(ShortcutVerdict.hotbar(.toggle).message(pageTitle: title) == "Used by Show shelf")
        #expect(ShortcutVerdict.hotbar(.page(PageID(rawValue: "work"))).message(pageTitle: title) == "Used by Work")
        #expect(ShortcutVerdict.hotbar(.page(PageID(rawValue: "gone"))).message(pageTitle: title) == "Used by another page")
        #expect(ShortcutVerdict.system("Spotlight").message(pageTitle: title) == "Used by Spotlight")
        #expect(ShortcutVerdict.otherApp.message(pageTitle: title) == "Used by another app")
    }
}

struct SystemShortcutsTests {
    private func entry(_ id: Int, enabled: String = "<true/>", _ parameters: [Int]) -> String {
        """
        <key>\(id)</key>
        <dict>
            <key>enabled</key>\(enabled)
            <key>value</key>
            <dict>
                <key>parameters</key>
                <array>\(parameters.map { "<integer>\($0)</integer>" }.joined())</array>
                <key>type</key>
                <string>standard</string>
            </dict>
        </dict>
        """
    }

    private func parse(_ entries: [String]) throws -> [Shortcut: String] {
        let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>AppleSymbolicHotKeys</key>
                <dict>
                \(entries.joined(separator: "\n"))
                </dict>
            </dict>
            </plist>
            """
        let root = try PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? [String: Any]
        let hotKeys = try #require(root?["AppleSymbolicHotKeys"] as? [String: Any])
        return SystemShortcuts.parse(hotKeys)
    }

    @Test func readsTurnedOnEntriesWithTheirFeaturesName() throws {
        let shortcuts = try parse([
            entry(64, [32, 49, 1_048_576]),
            entry(28, [51, 20, 1_179_648]),
            entry(61, [32, 49, 786_432]),
            entry(32, [65535, 126, 8_650_752]),
            entry(36, [65535, 103, 8_388_608]),
        ])
        #expect(shortcuts == [
            commandSpace: "Spotlight",
            combo(0x14, [.shift, .command]): "Screenshots",
            combo(0x31, [.control, .option]): "Input Sources",
            combo(0x7E, [.control]): "Mission Control",
            combo(0x67, []): "Show Desktop",
        ])
    }

    @Test func skipsTurnedOffEntriesAndThoseWithoutAKey() throws {
        let shortcuts = try parse([
            entry(60, enabled: "<false/>", [32, 49, 262_144]),
            entry(79, [65535, 65535, 0]),
            entry(80, [65535, 65535, 131_072]),
            entry(81, [65535, -1, 262_144]),
            entry(82, [65535, 123]),
            "<key>83</key><dict><key>enabled</key><true/></dict>",
            "<key>84</key><dict><key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>49</integer><integer>262144</integer></array></dict></dict>",
            "<key>notanid</key><dict><key>enabled</key><true/><key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>40</integer><integer>262144</integer></array></dict></dict>",
            "<key>85</key><string>garbage</string>",
        ])
        #expect(shortcuts == [:])
    }

    @Test func readsAnEnabledFlagSavedAsANumber() throws {
        #expect(try parse([entry(64, enabled: "<integer>1</integer>", [32, 49, 1_048_576])]) == [commandSpace: "Spotlight"])
        #expect(try parse([entry(64, enabled: "<integer>0</integer>", [32, 49, 1_048_576])]) == [:])
    }

    @Test func anUnknownEntryIsMacOSAndANamedOneWinsTheSameCombination() throws {
        let unknown = combo(0x28, [.control, .option, .command])
        #expect(try parse([entry(999, [107, 40, 1_835_008])]) == [unknown: "macOS"])
        #expect(try parse([entry(5, [32, 49, 1_048_576]), entry(64, [32, 49, 1_048_576])]) == [commandSpace: "Spotlight"])
        #expect(try parse([entry(64, [32, 49, 1_048_576]), entry(999, [32, 49, 1_048_576])]) == [commandSpace: "Spotlight"])
    }

    @Test func mapsEachModifierFlag() throws {
        let shortcuts = try parse([
            entry(1001, [97, 0, 131_072]), entry(1002, [97, 1, 262_144]), entry(1003, [97, 2, 524_288]),
            entry(1004, [97, 3, 1_048_576]), entry(1005, [97, 4, 1_966_080]), entry(1006, [97, 5, 0]),
        ])
        #expect(shortcuts[combo(0, [.shift])] != nil)
        #expect(shortcuts[combo(1, [.control])] != nil)
        #expect(shortcuts[combo(2, [.option])] != nil)
        #expect(shortcuts[combo(3, [.command])] != nil)
        #expect(shortcuts[combo(4, [.shift, .control, .option, .command])] != nil)
        #expect(shortcuts[combo(5, [])] != nil)
        #expect(shortcuts.count == 6)
    }
}
