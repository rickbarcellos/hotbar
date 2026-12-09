import Foundation
import Testing
import HotbarCore

/// decode(encode(x)) == x for random libraries, and decode is total: random and mutated bytes either decode to a library
/// that keeps every invariant or throw a DecodeError. Nothing crashes.
struct LibraryCodecFuzzTests {
    private static let titles = ["Everyday", "", "Work \"quoted\"", "Ünïcødé 🚀", "line\nbreak", "tab\there", "\\back", "</script>", String(repeating: "x", count: 300)]

    private static let placements: [Placement] = [.dock(.start), .dock(.centre), .dock(.end), .screenCentre, .free]

    private static func randomLibrary(_ g: inout SeededGenerator) -> Library {
        var library = Library(emptyPage: titles.randomElement(using: &g)!)
        for _ in 0..<Int.random(in: 0...60, using: &g) {
            let n = Int.random(in: 0..<50, using: &g)
            let app = AppRef(bundleID: "com.example.\(n % 17)", path: n % 5 == 0 ? "/Applications/Ä \(n).app" : "/Applications/App \(n).app")
            let page = library.pages.randomElement(using: &g)!.id
            let shortcut = Shortcut(keyCode: UInt16.random(in: 0...0x7F, using: &g), modifiers: .init(rawValue: UInt8.random(in: 0...15, using: &g)))
            let edit: Edit = switch Int.random(in: 0..<10, using: &g) {
            case 0: .addPage(Page(id: PageID(rawValue: UUID().uuidString), title: titles.randomElement(using: &g)!))
            case 1: .setPageShortcut(page, shortcut)
            case 2: .setToggleShortcut(Bool.random(using: &g) ? shortcut : nil)
            case 3: .setColorway(page, Colorway.allCases.randomElement(using: &g))
            case 4: .setSettings(Settings(opacity: Double.random(in: 0.4...1, using: &g), placement: placements.randomElement(using: &g)!,
                                          globalShortcuts: Bool.random(using: &g), numberKeys: Bool.random(using: &g),
                                          icon: Colorway.allCases.randomElement(using: &g)!))
            default: .addApp(app, page: page)
            }
            try? library.apply(edit)
        }
        return library
    }

    @Test(arguments: Array(UInt64(1)...60))
    func roundTrips(seed: UInt64) throws {
        var g = SeededGenerator(seed: seed)
        let library = Self.randomLibrary(&g)
        let data = try LibraryCodec.encode(library)
        let decoded = try LibraryCodec.decode(data)
        #expect(decoded.library == library, "seed \(seed)")
        #expect(decoded.schema == LibraryCodec.schema)
        #expect(try LibraryCodec.encode(decoded.library) == data, "seed \(seed): encoding is not stable")
    }

    @Test(arguments: Array(UInt64(1)...40))
    func mutatedFilesNeverCrashAndNeverBreakAnInvariant(seed: UInt64) throws {
        var g = SeededGenerator(seed: seed &+ 1000)
        let valid = try LibraryCodec.encode(Self.randomLibrary(&g))
        let tokens: [[UInt8]] = ["{", "}", "[", "]", ",", ":", "\"", "null", "true", "-1", "1e999", "\"schema\"", "\"items\"", "\\u0000", "\u{FF}"].map { Array($0.utf8) }
        for _ in 0..<150 {
            var bytes = [UInt8](valid)
            for _ in 0..<Int.random(in: 1...6, using: &g) {
                guard !bytes.isEmpty else { break }
                let i = Int.random(in: 0..<bytes.count, using: &g)
                switch Int.random(in: 0..<5, using: &g) {
                case 0: bytes[i] = UInt8.random(in: 0...255, using: &g)
                case 1: bytes.remove(at: i)
                case 2: bytes.insert(contentsOf: tokens.randomElement(using: &g)!, at: i)
                case 3: bytes.removeSubrange(i..<min(bytes.count, i + Int.random(in: 1...40, using: &g)))
                default: bytes = Array(bytes.prefix(i))
                }
            }
            assertTotal(Data(bytes), seed: seed)
        }
    }

    @Test(arguments: Array(UInt64(1)...20))
    func randomBytesNeverCrash(seed: UInt64) {
        var g = SeededGenerator(seed: seed &+ 5000)
        for _ in 0..<100 {
            assertTotal(Data((0..<Int.random(in: 0...512, using: &g)).map { _ in UInt8.random(in: 0...255, using: &g) }), seed: seed)
        }
    }

    @Test func deepNestingAndOddValuesAreRefused() {
        assertTotal(Data((String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000)).utf8), seed: 0)
        assertTotal(Data(#"{"schema": 1e400, "pages": []}"#.utf8), seed: 0)
        assertTotal(Data(#"{"schema": 9223372036854775808, "pages": []}"#.utf8), seed: 0)
        assertTotal(Data(#"{"schema": 1, "pages": [{"id": "p", "title": "A", "items": [{"bundleID": "x", "path": "/A.app"}], "shortcut": {"keyCode": 70000, "modifiers": 1}}]}"#.utf8), seed: 0)
        assertTotal(Data(#"{"schema": 1, "pages": [{"id": "p", "title": "A", "items": [], "colorway": "chalk"}]}"#.utf8), seed: 0)
        for settings in [#"{"opacity": -5}"#, #"{"opacity": 1e400}"#, #"{"opacity": "high"}"#, #"{"placement": {"kind": 3}}"#,
                         #"{"globalShortcuts": "yes"}"#, #"[]"#, #"null"#] {
            assertTotal(Data(#"{"schema": 2, "pages": [{"id": "p", "title": "A", "items": []}], "settings": \#(settings)}"#.utf8), seed: 0)
        }
    }

    private func assertTotal(_ data: Data, seed: UInt64) {
        do {
            let decoded = try LibraryCodec.decode(data)
            #expect(invariantViolation(decoded.library) == nil, "seed \(seed)")
        } catch {
            _ = error as LibraryCodec.DecodeError
        }
    }
}
