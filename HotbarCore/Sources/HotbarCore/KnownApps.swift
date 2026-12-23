/// Apps whose page Hotbar knows, by bundle ID. An app that isn't here goes by the category it declares.
enum KnownApps {
    static func theme(_ bundleID: String) -> PageTheme? { themes[bundleID] }

    private static let themes: [String: PageTheme] = [
        "com.apple.Safari": .everyday,
        "com.tinyspeck.slackmacgap": .work,
        "com.figma.Desktop": .create,
        "com.apple.dt.Xcode": .code,
        "com.spotify.client": .media,
    ]
}
