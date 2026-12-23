import Foundation

/// The library the real app opens with in a run (`HOTBAR_LIBRARY`). Page 1 holds apps that ship with macOS in a fixed
/// order, Calculator in the second row's second cell, so launch cases click a known cell. Pages 2 and 3 hold other
/// system apps, so a press on cell 0 names its page. Apps this Mac lacks are left out.
enum Fixture {
    struct App: Codable, Equatable {
        let bundleID: String
        let path: String
    }

    struct Page: Decodable, Equatable {
        let id: String
        let title: String
        let items: [App]
        /// The page's own color by its library name, "tide". Nil leaves the page on the color from General.
        var colorway: String?
    }

    static let calculator = "/System/Applications/Calculator.app"
    static let calculatorCell = 7
    static let defaultPages = 3
    private static let capacity = 24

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

    /// Cell 0 of pages 2 and 3 opens a plain window if a press ever launches it.
    private static let second = [
        "/System/Applications/Utilities/System Information.app", "/System/Applications/Mail.app",
        "/System/Applications/Messages.app", "/System/Applications/FaceTime.app", "/System/Applications/Music.app",
        "/System/Applications/TV.app", "/System/Applications/Photos.app", "/System/Applications/App Store.app",
        "/System/Applications/System Settings.app", "/System/Applications/Shortcuts.app",
        "/System/Applications/Passwords.app", "/System/Applications/Journal.app",
    ]

    private static let third = [
        "/System/Applications/Utilities/Audio MIDI Setup.app", "/System/Applications/Utilities/Disk Utility.app",
        "/System/Applications/Utilities/ColorSync Utility.app", "/System/Applications/Utilities/VoiceOver Utility.app",
        "/System/Applications/Utilities/Screenshot.app", "/System/Applications/Automator.app",
        "/System/Applications/Mission Control.app", "/System/Applications/QuickTime Player.app",
        "/System/Applications/Tips.app",
    ]

    private static let titles = ["Fixture", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth"]

    /// A full page where this Mac has the apps: Calculator at `calculatorCell` (earlier on a sparse Mac), the rest in order.
    static func apps() -> [App] {
        var apps = Array(candidates.compactMap(app).prefix(23))
        if let calculator = app(calculator) { apps.insert(calculator, at: min(calculatorCell, apps.count)) }
        return apps
    }

    /// Page 1 is `apps()`, pages 2 and 3 come from their own lists, and every later page holds 24 apps (fewer on a sparse
    /// Mac) taken in turn from all of them, so a bench library can be as long as it needs.
    static func pages(_ count: Int = defaultPages) -> [Page] {
        let pool = (candidates + [calculator] + second + third).compactMap(app)
        return (0..<max(1, count)).map { n in
            let items: [App] = switch n {
            case 0: apps()
            case 1: second.compactMap(app)
            case 2: third.compactMap(app)
            default: (0..<min(capacity, pool.count)).map { pool[((n - 3) * capacity + $0) % pool.count] }
            }
            return Page(id: n == 0 ? "fixture" : "fixture-\(n + 1)", title: n < titles.count ? titles[n] : "Page \(n + 1)", items: items)
        }
    }

    /// The pages with these colors in order, so moving between them changes the Dock icon.
    static func colored(_ pages: [Page], _ colors: [String?]) -> [Page] {
        pages.enumerated().map { n, page in Page(id: page.id, title: page.title, items: page.items, colorway: colors[n % colors.count]) }
    }

    static func write(to url: URL, pages count: Int = defaultPages) throws {
        try write(pages(count), to: url)
    }

    /// Any pages as a library file, for a case that relaunches the app on its own library. A schema above 1 is a newer
    /// Hotbar's file, which holds its toggle (\u{2303}\u{2325}\u{2318}H here): from schema 2 on, a file without one has
    /// no toggle, as when the user cleared it.
    static func write(_ pages: [Page], to url: URL, schema: Int = 1) throws {
        var file: [String: Any] = ["schema": schema, "pages": pages.map(json)]
        if schema > 1 { file["toggleShortcut"] = ["keyCode": 4, "modifiers": 13] }
        try write(file, to: url)
    }

    /// Pages as a schema 2 file with settings (HotbarCore's Settings keys, the rest defaulted), holding what a schema 1
    /// file migrates to: \u{2303}\u{2325}\u{2318}H as the toggle and \u{2325}\u{2318}N on each of the first nine pages.
    static func write(_ pages: [Page], to url: URL, settings: [String: Any]) throws {
        let digits = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        let pages = pages.enumerated().map { n, page in
            var p = json(page)
            if n < digits.count { p["shortcut"] = ["keyCode": digits[n], "modifiers": 5] }
            return p
        }
        try write(["schema": 2, "pages": pages, "toggleShortcut": ["keyCode": 4, "modifiers": 13], "settings": settings], to: url)
    }

    private static func json(_ page: Page) -> [String: Any] {
        var file: [String: Any] = ["id": page.id, "title": page.title, "items": page.items.map { ["bundleID": $0.bundleID, "path": $0.path] }]
        file["colorway"] = page.colorway
        return file
    }

    private static func write(_ file: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    /// Every page of a library file, in order, as the app loaded it.
    static func read(_ url: URL) -> [Page] {
        struct File: Decodable { let pages: [Page] }
        guard let data = FileManager.default.contents(atPath: url.path), let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.pages
    }

    /// The app at path with its bundle ID, or nil when this Mac lacks it.
    static func app(_ path: String) -> App? {
        guard let id = Bundle(path: path)?.bundleIdentifier else { return nil }
        return App(bundleID: id, path: path)
    }
}
