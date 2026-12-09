import Foundation

/// One line of the HOTBAR_STATE_LOG contract. Unknown fields are ignored; frame is Cocoa [x, y, w, h].
struct StateEvent: Decodable, Equatable {
    let tNs: UInt64
    let event: String
    let trigger: String?
    let reason: String?
    let panelVisible: Bool
    let panelKey: Bool
    let appActive: Bool
    let frontmost: String
    let onActiveSpace: Bool
    let screen: UInt32
    let frame: [Double]
    /// The icon's bundle ID on press, label and launch lines; on hand_back, the app Hotbar activated.
    let app: String?
    /// The page id on show, hide, trigger and page lines; the destination page on move lines.
    let page: String?
    /// A cell index on a page: drag_began, add, move, remove and missing lines.
    let index: Int?
    /// The source page id of a move.
    let from: String?
    /// An app path on add and relink lines.
    let path: String?

    var cg: CGRect { World.cg(frame) }

    var summary: String {
        var s = event
        if let trigger { s += " trigger=\(trigger)" }
        if let reason { s += " reason=\(reason)" }
        if let app { s += " app=\(app)" }
        if let page { s += " page=\(page)" }
        if let from { s += " from=\(from)" }
        if let index { s += " index=\(index)" }
        if let path { s += " path=\(path)" }
        return s + " visible=\(panelVisible) key=\(panelKey) active=\(appActive) front=\(frontmost) onActiveSpace=\(onActiveSpace) screen=\(screen) frame=\(frame.map { Int($0) })"
    }
}

struct StateLog {
    let path: String

    func events() -> [StateEvent] {
        guard let data = FileManager.default.contents(atPath: path) else { return [] }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(StateEvent.self, from: Data($0)) }
    }
}
