import Foundation

/// The page the real app opens with in a run (`HOTBAR_LIBRARY`): apps that ship with macOS in a fixed order, Calculator
/// in the second row's second cell, so launch cases click a known cell. Apps this Mac lacks are left out.
enum Fixture {
    struct App: Codable, Equatable {
        let bundleID: String
        let path: String
    }

    static let calculator = "/System/Applications/Calculator.app"
    static let calculatorCell = 7

    private static let candidates = [
        "/Applications/Safari.app", "/System/Applications/Notes.app", "/System/Applications/Calendar.app",
        "/System/Applications/Reminders.app", "/System/Applications/Maps.app", "/System/Applications/Weather.app",
        "/System/Applications/Clock.app", "/System/Applications/Preview.app", "/System/Applications/Stickies.app",
        "/System/Applications/Chess.app", "/System/Applications/Dictionary.app", "/System/Applications/Font Book.app",
        "/System/Applications/Freeform.app", "/System/Applications/Contacts.app", "/System/Applications/Photo Booth.app",
        "/System/Applications/Books.app", "/System/Applications/Podcasts.app", "/System/Applications/Stocks.app",
        "/System/Applications/Utilities/Activity Monitor.app", "/System/Applications/Utilities/Console.app",
        "/System/Applications/Utilities/Terminal.app", "/System/Applications/Utilities/Grapher.app",
        "/System/Applications/Utilities/Digital Color Meter.app", "/System/Applications/Utilities/Script Editor.app",
        "/System/Applications/Image Capture.app", "/System/Applications/News.app", "/System/Applications/Home.app",
    ]

    /// A full page where this Mac has the apps: Calculator at `calculatorCell` (earlier on a sparse Mac), the rest in order.
    static func apps() -> [App] {
        var apps = Array(candidates.compactMap(app).prefix(23))
        if let calculator = app(calculator) { apps.insert(calculator, at: min(calculatorCell, apps.count)) }
        return apps
    }

    static func write(to url: URL) throws {
        let page: [String: Any] = ["id": "fixture", "title": "Fixture", "items": apps().map { ["bundleID": $0.bundleID, "path": $0.path] }]
        let data = try JSONSerialization.data(withJSONObject: ["schema": 1, "pages": [page]], options: [.prettyPrinted, .sortedKeys])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    /// The first page of a library file, as the app loaded it.
    static func read(_ url: URL) -> [App] {
        struct File: Decodable {
            struct Page: Decodable { let items: [App] }
            let pages: [Page]
        }
        guard let data = FileManager.default.contents(atPath: url.path), let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.pages.first?.items ?? []
    }

    private static func app(_ path: String) -> App? {
        guard let id = Bundle(path: path)?.bundleIdentifier else { return nil }
        return App(bundleID: id, path: path)
    }
}
