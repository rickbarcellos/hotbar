public enum Edit: Hashable, Sendable {
    /// Inserts the page at the index, or appends it when the index is nil.
    case addPage(Page, at: Int? = nil)
    case removePage(PageID)
    case renamePage(PageID, title: String)
    /// Moves the page so it ends up at the index.
    case movePage(PageID, to: Int)
    /// Inserts the app at the index on the page, or appends it when the index is nil.
    case addApp(AppRef, page: PageID, at: Int? = nil)
    case removeApp(AppRef, page: PageID)
    /// Moves the app to the index on the destination page, counted after it leaves the source page.
    case moveApp(AppRef, from: PageID, to: PageID, at: Int)
    /// Points every page that holds the app at another copy, in place. A page that already holds the new path drops the
    /// old entry instead, so the edit converges however often it runs.
    case relinkApp(AppRef, to: AppRef)
    case setPageShortcut(PageID, Shortcut?)
    case setColorway(PageID, Colorway?)
    case setToggleShortcut(Shortcut?)
    case setSettings(Settings)
}

public enum EditError: Error, Hashable, Sendable {
    case noPages
    case duplicatePage(PageID)
    case duplicateApp(String, page: PageID)
    case pageFull(PageID)
    case shortcutTaken(Shortcut)
    case pageNotFound(PageID)
    case appNotFound(AppRef)
    case indexOutOfRange(Int)
    case opacityOutOfRange(Double)
}
