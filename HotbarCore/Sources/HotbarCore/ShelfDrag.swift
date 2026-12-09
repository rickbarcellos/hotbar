import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What a drag over the shelf carries: an icon picked up on the shelf, or apps dragged in from Finder, the Dock or
/// anywhere that offers .app file URLs.
public enum DragSource: Hashable, Sendable {
    case shelf(AppRef, page: PageID)
    case outside([AppRef])
}

/// Where a drag is over the shelf.
public enum DragZone: Hashable, Sendable {
    /// A cell of the shown page, empty or not.
    case cell(Int)
    /// The band at an edge of the viewport, or a page dot, that turns to this page after a hold.
    case flip(Int)
    /// Inside the shelf where nothing drops: the header, a margin, the shown page's own dot.
    case shelf
    case outside
}

public enum DropRefusal: Hashable, Sendable {
    case full, duplicate, readOnly
}

public enum DropOutcome: Hashable, Sendable {
    case apply([Edit])
    case refused(DropRefusal)
    case nothing
}

extension ShelfLayout {
    /// The height of the bands under the header and along the bottom edge where a held drag turns the page.
    public static let flipBand: CGFloat = 24

    /// `point` is in the shelf view, origin bottom-left, and `bounds` is the whole view, a notice strip above the
    /// header included. Dots win over the bands, and the bands over cells, so a drag can always reach another page.
    public func dragZone(at point: CGPoint, bounds: CGRect, page: Int, pageCount: Int) -> DragZone {
        guard bounds.contains(point) else { return .outside }
        let height = size.height
        if pageCount >= 2, point.x >= grid.maxX {
            let frames = PageDots.frames(count: pageCount, position: Double(page), in: self)
            if let dot = frames.firstIndex(where: { $0.minY - PageDots.gap / 2 <= point.y && point.y < $0.maxY + PageDots.gap / 2 }) {
                return dot == page ? .shelf : .flip(dot)
            }
        }
        let top = height - Self.header
        if page > 0, point.y <= top, point.y > top - Self.flipBand { return .flip(page - 1) }
        if page < pageCount - 1, point.y >= 0, point.y < Self.flipBand { return .flip(page + 1) }
        if let cell = index(at: point) { return .cell(cell) }
        return .shelf
    }
}

extension Library {
    /// The index the drag lands at on `page` when it is released over `cell`: the cell itself, or the end of the page
    /// for an empty cell. An icon moving within its own page leaves first, so the page is one shorter.
    public func dropIndex(of source: DragSource, cell: Int, on page: Page) -> Int {
        if case let .shelf(app, from) = source, from == page.id, page.items.contains(app) {
            return min(cell, page.items.count - 1)
        }
        return min(cell, page.items.count)
    }

    /// What releasing the drag in `zone` over `page` does. `apply` decides on a copy, so a drop is refused exactly
    /// when the edit would be: a full page, the same path already on the page, or a library this version can't save.
    public func dropOutcome(of source: DragSource, at zone: DragZone, on pageID: PageID, writable: Bool) -> DropOutcome {
        let edits: [Edit]
        switch (source, zone) {
        case let (.shelf(app, from), .cell(cell)):
            guard let page = page(pageID), let source = self.page(from), let current = source.items.firstIndex(of: app) else { return .nothing }
            let index = dropIndex(of: .shelf(app, page: from), cell: cell, on: page)
            if from == pageID, index == current { return .nothing }
            edits = [.moveApp(app, from: from, to: pageID, at: index)]
        case let (.outside(apps), .cell(cell)):
            guard let page = page(pageID), !apps.isEmpty else { return .nothing }
            let index = dropIndex(of: source, cell: cell, on: page)
            edits = apps.enumerated().map { .addApp($1, page: pageID, at: index + $0) }
        case let (.shelf(app, from), .outside):
            edits = [.removeApp(app, page: from)]
        default:
            return .nothing
        }
        guard writable else { return .refused(.readOnly) }
        switch trial(edits) {
        case nil: return .apply(edits)
        case .pageFull?:
            guard case .cell = zone, let overflow = overflow(of: source, from: pageID) else { return .refused(.full) }
            return .apply(overflow)
        case .duplicateApp?: return .refused(.duplicate)
        case _?: return .nothing
        }
    }

    /// A drop on a full page lands at the end of the next page with room, after it and then from the first page
    /// (Paper 7b, architecture.md Page capacity). An icon from the shelf never lands back on its own page. Nil when no
    /// page has room for the whole drop.
    private func overflow(of source: DragSource, from full: PageID) -> [Edit]? {
        guard let start = pages.firstIndex(where: { $0.id == full }) else { return nil }
        let order = pages[(start + 1)...] + pages[..<start]
        for page in order {
            let edits: [Edit]
            switch source {
            case let .shelf(app, from):
                guard page.id != from else { continue }
                edits = [.moveApp(app, from: from, to: page.id, at: page.items.count)]
            case let .outside(apps):
                edits = apps.enumerated().map { .addApp($1, page: page.id, at: page.items.count + $0) }
            }
            if trial(edits) == nil { return edits }
        }
        return nil
    }

    /// The error applying the edits to a copy would throw, or nil when they all apply.
    private func trial(_ edits: [Edit]) -> EditError? {
        var copy = self
        do {
            for edit in edits { try copy.apply(edit) }
        } catch {
            return error
        }
        return nil
    }

    /// The shown page's cells during the drag, nil marking each gap where the drop lands. An icon picked up from this
    /// page leaves its cell at once; a refused drop, or one that lands on another page, opens no gap.
    public func dropPreview(of source: DragSource, at zone: DragZone, on page: Page, outcome: DropOutcome) -> [AppRef?] {
        var cells: [AppRef?] = page.items
        if case let .shelf(app, from) = source, from == page.id { cells.removeAll { $0 == app } }
        guard case let .cell(cell) = zone else { return cells }
        switch outcome {
        case .refused: return cells
        case let .apply(edits) where edits.first?.destination != page.id: return cells
        default: break
        }
        let gaps = if case let .outside(apps) = source { apps.count } else { 1 }
        let index = min(dropIndex(of: source, cell: cell, on: page), cells.count)
        cells.insert(contentsOf: [AppRef?](repeating: nil, count: gaps), at: index)
        return cells
    }
}

/// Holding a drag on a flip zone turns the page after `flipDelay`. A band keeps turning every `flipDelay`, because once
/// the page turns the same band leads to the next page and the wait starts again.
public struct DragDwell: Hashable, Sendable {
    public static let flipDelay: TimeInterval = 0.5

    private var zone: DragZone?
    private var since: TimeInterval = 0

    public init() {}

    /// Returns the page to turn to once the drag has held on the same flip zone for `flipDelay`.
    public mutating func update(_ zone: DragZone, at time: TimeInterval) -> Int? {
        guard case let .flip(page) = zone else {
            self.zone = nil
            return nil
        }
        guard self.zone == zone else {
            self.zone = zone
            since = time
            return nil
        }
        guard time - since >= Self.flipDelay else { return nil }
        self.zone = nil
        return page
    }
}

extension Edit {
    /// The page an app edit adds to or moves into; nil for every other edit.
    public var destination: PageID? {
        switch self {
        case let .addApp(_, page, _): page
        case let .moveApp(_, _, to, _): to
        default: nil
        }
    }
}
