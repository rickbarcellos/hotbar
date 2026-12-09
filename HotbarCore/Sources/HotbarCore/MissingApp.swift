import Foundation

/// What the missing-app popover offers besides Remove (DESIGN.md, Missing app; Paper 16): exactly one other copy with
/// the same bundle ID is offered by path, and none or several leave the choice to the user. Hotbar never picks a copy
/// on its own.
public enum Relink: Hashable, Sendable {
    case use(AppRef)
    case locate

    /// `copies` are the paths LaunchServices lists for the app's bundle ID that exist on disk.
    public init(missing app: AppRef, copies: [String]) {
        let missing = URL(fileURLWithPath: app.path).standardizedFileURL.path
        let others = Set(copies.map { URL(fileURLWithPath: $0).standardizedFileURL.path }).subtracting([missing])
        if others.count == 1, let path = others.first {
            self = .use(AppRef(bundleID: app.bundleID, path: path))
        } else {
            self = .locate
        }
    }
}
