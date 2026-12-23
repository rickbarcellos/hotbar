import Testing
@testable import HotbarCore

struct KnownAppsTests {
    @Test func everyIDIsLowercaseAndOnOnePage() {
        let ids = KnownApps.lists.flatMap { $0.1.split(whereSeparator: \.isWhitespace) }
        #expect(ids.allSatisfy { $0 == $0.lowercased() && $0.contains(".") })
        #expect(KnownApps.themes.count == ids.count)
    }

    @Test(arguments: [
        ("com.apple.Safari", .everyday), ("com.microsoft.edgemac", .everyday), ("com.apple.dt.Xcode", .code),
        ("com.jetbrains.intellij.ce", .code), ("com.adobe.Photoshop", .create), ("com.apple.helpviewer", .utilities),
    ] as [(String, PageTheme)])
    func knowsAnAppHoweverItsIDIsSpelled(_ id: String, _ theme: PageTheme) {
        #expect(KnownApps.theme(id) == theme)
    }

    @Test func doesNotKnowTheRest() {
        #expect(KnownApps.theme("com.example.unheard-of") == nil)
    }
}
