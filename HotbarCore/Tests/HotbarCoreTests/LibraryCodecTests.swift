import Foundation
import Testing
import HotbarCore

struct LibraryCodecTests {
    let library = try! Library(
        pages: [
            Page(
                id: PageID(rawValue: "everyday"), title: "Everyday",
                items: [AppRef(bundleID: "com.apple.Safari", path: "/Applications/Safari.app")],
                shortcut: Shortcut(keyCode: 18, modifiers: [.option, .command]), colorway: .tide),
            Page(id: PageID(rawValue: "dev"), title: "Dev"),
        ],
        toggleShortcut: Shortcut(keyCode: 4, modifiers: [.control, .option, .command]))

    @Test func roundTrips() throws {
        let decoded = try LibraryCodec.decode(LibraryCodec.encode(library))
        #expect(decoded.library == library)
        #expect(decoded.schema == LibraryCodec.schema)
        #expect(!decoded.isReadOnly)
    }

    @Test func writesTheSchemaWithSortedKeys() throws {
        let json = try #require(String(data: LibraryCodec.encode(library), encoding: .utf8))
        let keys = json.split(separator: "\n").filter { $0.hasPrefix("  \"") }.map { $0.split(separator: "\"")[1] }
        #expect(keys == ["pages", "schema", "settings", "toggleShortcut"])
        #expect(json.contains("\"schema\" : 2"))
    }

    @Test func readsAHandWrittenFileAndIgnoresUnknownKeys() throws {
        let json = """
            {"schema": 1, "future": true, "pages": [{"id": "p", "title": "Work", "items": [], "extra": 3}]}
            """
        let decoded = try LibraryCodec.decode(Data(json.utf8))
        #expect(decoded.library.pages.map(\.title) == ["Work"])
        #expect(decoded.library.toggleShortcut == .legacyToggle)
    }

    @Test func aSchemaOneFileKeepsTheShortcutsItsPagesHadByPosition() throws {
        let json = #"{"schema": 1, "pages": [{"id": "a", "title": "A", "items": []}, {"id": "b", "title": "B", "items": []}]}"#
        let library = try LibraryCodec.decode(Data(json.utf8)).library
        #expect(library.pageShortcuts == [Shortcut(keyCode: 0x12, modifiers: [.option, .command]),
                                          Shortcut(keyCode: 0x13, modifiers: [.option, .command])])
        let again = try LibraryCodec.decode(LibraryCodec.encode(library)).library
        #expect(again == library)
    }

    @Test func aSchemaTwoPageWithoutAShortcutKeepsNone() throws {
        let json = #"{"schema": 2, "pages": [{"id": "a", "title": "A", "items": []}]}"#
        #expect(try LibraryCodec.decode(Data(json.utf8)).library.pageShortcuts == [nil])
    }

    @Test func pinnedRoundTrips() throws {
        var library = Library(emptyPage: "A")
        try library.apply(.setSettings(Settings(stayOpen: .untilClicked)))
        #expect(try LibraryCodec.decode(LibraryCodec.encode(library)).library.settings.pinned)
    }

    @Test func opensANewerSchemaReadOnly() throws {
        let json = #"{"schema": 3, "pages": [{"id": "p", "title": "Work", "items": []}]}"#
        let decoded = try LibraryCodec.decode(Data(json.utf8))
        #expect(decoded.isReadOnly)
    }

    @Test func refusesANewerSchemaItCannotRead() {
        let json = #"{"schema": 3, "pages": {"p": "moved"}}"#
        #expect(throws: LibraryCodec.DecodeError.newerSchema(3)) { try LibraryCodec.decode(Data(json.utf8)) }
    }

    @Test(arguments: [
        "", "not json", #"{"pages": []}"#, #"{"schema": "1", "pages": []}"#,
        #"{"schema": 1}"#, #"{"schema": 1, "pages": [{"id": "p"}]}"#,
    ])
    func refusesAMalformedFile(_ json: String) {
        #expect(throws: LibraryCodec.DecodeError.malformed) { try LibraryCodec.decode(Data(json.utf8)) }
    }

    @Test func refusesASchemaBelowOne() {
        #expect(throws: LibraryCodec.DecodeError.unsupportedSchema(0)) {
            try LibraryCodec.decode(Data(#"{"schema": 0, "pages": []}"#.utf8))
        }
    }

    @Test func refusesAFileThatBreaksAnInvariant() {
        let json = #"{"schema": 1, "pages": [{"id": "p", "title": "A", "items": []}, {"id": "p", "title": "B", "items": []}]}"#
        #expect(throws: LibraryCodec.DecodeError.invalid(.duplicatePage(PageID(rawValue: "p")))) {
            try LibraryCodec.decode(Data(json.utf8))
        }
        #expect(throws: LibraryCodec.DecodeError.invalid(.noPages)) {
            try LibraryCodec.decode(Data(#"{"schema": 1, "pages": []}"#.utf8))
        }
    }
}
