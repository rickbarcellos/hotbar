import Foundation

extension Library {
    /// What a library started over after an unreadable one holds: one page of the apps in the user's Dock, in Dock order.
    /// A first run starts from `Onboarding.startingLibrary()` instead.
    /// Each app goes in through `apply`, so a repeat or a 25th app is refused like any other edit and skipped.
    /// Nothing is written until the user changes something.
    public static func firstLaunch(dockApps: [AppRef]) -> Library {
        var library = Library(emptyPage: "Everyday")
        let page = library.pages[0].id
        try? library.apply(.setToggleShortcut(.legacyToggle))
        try? library.apply(.setPageShortcut(page, library.nextFreePageShortcut))
        for app in dockApps {
            try? library.apply(.addApp(app, page: page))
        }
        return library
    }
}

public enum DockApps {
    /// The apps in the Dock's `persistent-apps` preference. Each entry's `tile-data` holds the app's bundle ID and its
    /// `file-data`, a file URL or a plain path. Spacers, folders and entries that don't parse are skipped.
    public static func parse(_ persistentApps: [Any]) -> [AppRef] {
        persistentApps.compactMap { entry in
            guard let tile = (entry as? [String: Any])?["tile-data"] as? [String: Any],
                  let bundleID = tile["bundle-identifier"] as? String, !bundleID.isEmpty,
                  let location = (tile["file-data"] as? [String: Any])?["_CFURLString"] as? String,
                  let path = path(location), path.hasSuffix(".app")
            else { return nil }
            return AppRef(bundleID: bundleID, path: path)
        }
    }

    private static func path(_ location: String) -> String? {
        if location.hasPrefix("/") { return URL(fileURLWithPath: location).standardizedFileURL.path }
        guard let url = URL(string: location), url.isFileURL else { return nil }
        return url.standardizedFileURL.path
    }
}
