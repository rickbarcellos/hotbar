import Foundation

/// A spring with Apple's perceptual duration and bounce, stepped exactly. A new target keeps the speed it has, so a move
/// can change its mind halfway.
struct Spring: Hashable, Sendable {
    struct Curve: Hashable, Sendable {
        let duration: Double
        let bounce: Double
    }

    private(set) var value: Double
    private(set) var velocity = 0.0
    private(set) var target: Double
    private var curve = Curve(duration: 0.3, bounce: 0)
    /// How close to the target counts as there.
    private let tolerance: Double

    init(_ value: Double, tolerance: Double = 0.02) {
        self.value = value
        target = value
        self.tolerance = tolerance
    }

    var isAtRest: Bool { value == target && velocity == 0 }

    mutating func set(_ value: Double) {
        self.value = value
        target = value
        velocity = 0
    }

    mutating func aim(at target: Double, _ curve: Curve, velocity: Double? = nil) {
        self.target = target
        self.curve = curve
        if let velocity { self.velocity = velocity }
    }

    mutating func step(_ dt: Double) {
        guard !isAtRest else { return }
        let frequency = 2 * Double.pi / curve.duration, damping = 1 - curve.bounce
        let offset = value - target, decay = exp(-damping * frequency * dt)
        if damping >= 1 {
            let c = velocity + frequency * offset
            value = target + (offset + c * dt) * decay
            velocity = (c - frequency * (offset + c * dt)) * decay
        } else {
            let damped = frequency * (1 - damping * damping).squareRoot()
            let b = (velocity + damping * frequency * offset) / damped
            let cosine = cos(damped * dt), sine = sin(damped * dt)
            value = target + decay * (offset * cosine + b * sine)
            velocity = decay * ((b * damped - damping * frequency * offset) * cosine - (offset * damped + damping * frequency * b) * sine)
        }
        if abs(value - target) < tolerance, abs(velocity) < tolerance * 20 { set(target) }
    }
}

/// How the rows of Settings › Pages move while one is dragged: the held row lifts and its far end trails, the others make
/// room with a small bounce, and a drop or Esc lands it. With Reduce Motion the held row only follows the pointer and
/// everything else changes place at once. Points are the list's, y down, before scrolling unless they say otherwise.
public struct PageListMotion: Sendable {
    public static let rowHeight = 42.0
    public static let width = 564.0
    /// More pages than this scroll.
    public static let shownRows = 8

    /// Where a row is drawn. `y` is in the scrolled content, and `pivot` is the point across the row it turns about.
    public struct Pose: Hashable, Sendable {
        public var x = 0.0
        public var y = 0.0
        public var scale = 1.0
        public var degrees = 0.0
        public var pivot = 0.5
        /// 0 in the list, 1 in the hand.
        public var lift = 0.0
        /// 0 where the row belongs, 1 once it's far enough from there to cover another.
        public var cover = 0.0
    }

    private struct Row: Sendable {
        var y: Spring
        var x = Spring(0)
        var lift = Spring(0, tolerance: 0.002)
        var scale = Spring(1, tolerance: 0.0002)
        /// The far end's height, which trails the row's own.
        var end: Spring
        /// A push from a row that landed beside this one.
        var give = Spring(0)
        /// Where the pointer took hold, in points across the row.
        var grip = 0.0
        /// Drawn over the list, from the lift until it's home again.
        var raised = false
        /// Which side of its place the row is landing from, until it gets there.
        var landingFrom: Double?
        var due: [Due] = []

        init(y: Double) {
            self.y = Spring(y)
            end = Spring(y)
        }

        var isAtRest: Bool {
            y.isAtRest && x.isAtRest && lift.isAtRest && scale.isAtRest && give.isAtRest && abs(end.value - y.value) < 0.05 && due.isEmpty
        }
    }

    private struct Due: Sendable {
        enum Change: Sendable {
            case slot(Double), settle, give(Double), giveBack
        }

        var wait: Double
        let change: Change
    }

    private struct Press: Sendable {
        let page: PageID
        let start: CGPoint
        /// From the row's top left corner to the pointer.
        let grab: CGPoint
        var pointer: CGPoint
    }

    private struct Hold: Sendable {
        var press: Press
        var target: Int
        /// The pointer's last 60 ms, for the speed a drop starts at.
        var trail: [(time: Double, y: Double)] = []
    }

    private enum Grip: Sendable {
        case none
        case pressed(Press)
        case holding(Hold)
        /// Esc put the page back with the button still down: nothing moves until the next press.
        case spent
    }

    /// What the mouse button is doing to the list.
    public enum Hand: Hashable, Sendable {
        case empty
        case pressing(PageID)
        case dragging(PageID)
    }

    private static let lift = Spring.Curve(duration: 0.3, bounce: 0.3)
    private static let shadowIn = Spring.Curve(duration: 0.2, bounce: 0)
    private static let shadowOut = Spring.Curve(duration: 0.25, bounce: 0)
    private static let others = Spring.Curve(duration: 0.35, bounce: 0.35)
    private static let trail = Spring.Curve(duration: 0.3, bounce: 0.3)
    private static let drop = Spring.Curve(duration: 0.4, bounce: 0.35)
    private static let giveOut = Spring.Curve(duration: 0.12, bounce: 0)
    private static let giveBack = Spring.Curve(duration: 0.4, bounce: 0.35)
    /// Rows that move at once start one after another, nearest first.
    private static let waits = [0, 0.025, 0.045, 0.06, 0.07]
    private static let liftedScale = 1.025
    private static let maxTrail = 14.0
    private static let maxSideways = 28.0
    private static let maxDropSpeed = 700.0
    private static let push = 3.0
    private static let slop = 3.0
    private static let edge = 30.0
    private static let scrollSpeed = 420.0

    public private(set) var order: [PageID]
    /// How far the list is scrolled. Holding a page at an edge moves it.
    public private(set) var scroll = 0.0
    public var reduceMotion = false
    private var rows: [PageID: Row] = [:]
    private var grip = Grip.none

    public init(_ pages: [PageID]) {
        order = pages
        settle()
    }

    public static func viewport(_ count: Int) -> Double { Double(min(count, shownRows)) * (rowHeight + 1) }

    private var viewport: Double { Self.viewport(order.count) }
    private var maxScroll: Double { max(0, Double(order.count) * Self.rowHeight - viewport) }

    public var hand: Hand {
        switch grip {
        case let .pressed(press): .pressing(press.page)
        case let .holding(hold): .dragging(hold.press.page)
        case .none, .spent: .empty
        }
    }

    private var held: PageID? {
        if case let .holding(hold) = grip { hold.press.page } else { nil }
    }

    /// The rows drawn over the list, in list order.
    public var raised: [PageID] { order.filter { rows[$0]?.raised == true } }

    public var isAtRest: Bool { held == nil && rows.values.allSatisfy(\.isAtRest) }

    public func pose(of page: PageID) -> Pose {
        guard let row = rows[page] else { return Pose() }
        let lift = min(1, max(0, row.lift.value))
        var pose = Pose(x: row.x.value, y: row.y.value + row.give.value, scale: row.scale.value, pivot: row.grip / Self.width, lift: lift)
        if row.raised {
            let lag = Self.maxTrail * tanh((row.end.value - row.y.value) / Self.maxTrail)
            pose.degrees = (1 - 2 * pose.pivot) * atan(lag / Self.width) * 180 / .pi
            let home = held == page ? .infinity : abs(row.y.value - row.y.target)
            pose.cover = min(1, max(lift * 4, home / 8))
        }
        return pose
    }

    // MARK: The library

    /// The pages as the library has them. A change that didn't come from a drop here puts every row in place at once and
    /// takes the page out of the hand.
    public mutating func show(_ pages: [PageID]) {
        guard pages != order else { return }
        order = pages
        if hand != .empty { grip = .spent }
        settle()
    }

    // MARK: The hand

    /// The page under a point of the visible list. Raised rows are on top.
    public func page(at point: CGPoint) -> PageID? {
        let y = Double(point.y) + scroll
        let under = order.filter { id in rows[id].map { $0.y.value <= y && y < $0.y.value + Self.rowHeight } ?? false }
        return under.last { rows[$0]?.raised == true } ?? under.first
    }

    /// The button went down. A row still landing is caught at once; one in the list lifts when the pointer moves.
    public mutating func press(at point: CGPoint) {
        grip = .none
        guard let page = page(at: point), let row = rows[page] else { return }
        let grab = CGPoint(x: Double(point.x) - row.x.value, y: Double(point.y) + scroll - row.y.value - row.give.value)
        let press = Press(page: page, start: point, grab: grab, pointer: point)
        grip = .pressed(press)
        if row.raised { raise(press) }
    }

    public mutating func drag(to point: CGPoint, at time: Double) {
        switch grip {
        case var .pressed(press):
            press.pointer = point
            grip = .pressed(press)
            guard hypot(point.x - press.start.x, point.y - press.start.y) > Self.slop else { return }
            raise(press)
        case .holding: break
        case .none, .spent: return
        }
        guard case var .holding(hold) = grip else { return }
        hold.press.pointer = point
        hold.trail.append((time, Double(point.y)))
        while hold.trail.count > 2, time - hold.trail[0].time > 0.06 { hold.trail.removeFirst() }
        grip = .holding(hold)
    }

    /// The button came up: the edit that keeps a dragged page where it landed, if it moved.
    public mutating func release(at time: Double) -> Edit? {
        guard case let .holding(hold) = grip else {
            grip = .none
            return nil
        }
        grip = .none
        let page = hold.press.page, moved = order.firstIndex(of: page) != hold.target
        order.removeAll { $0 == page }
        order.insert(page, at: hold.target)
        land(page, speed: Self.speed(hold.trail, at: time))
        return moved ? .movePage(page, to: hold.target) : nil
    }

    /// Esc: the page goes back where it was, and the rest of this drag does nothing.
    public mutating func cancel() {
        guard hand != .empty else { return }
        let page = held
        grip = .spent
        if let page { land(page, speed: 0) }
    }

    private static func speed(_ trail: [(time: Double, y: Double)], at time: Double) -> Double {
        guard let first = trail.first, let last = trail.last, last.time > first.time, time - last.time <= 0.08 else { return 0 }
        return min(maxDropSpeed, max(-maxDropSpeed, (last.y - first.y) / (last.time - first.time)))
    }

    private mutating func raise(_ press: Press) {
        guard var row = rows[press.page], let index = order.firstIndex(of: press.page) else { return }
        grip = .holding(Hold(press: press, target: index))
        row.due = []
        row.landingFrom = nil
        row.y.set(row.y.value + row.give.value)
        row.give.set(0)
        row.grip = min(Self.width, max(0, Double(press.grab.x)))
        if !row.raised { row.end.set(row.y.value) }
        row.raised = true
        if reduceMotion {
            row.lift.set(1)
        } else {
            row.lift.aim(at: 1, Self.shadowIn)
            row.scale.aim(at: Self.liftedScale, Self.lift)
        }
        rows[press.page] = row
    }

    private mutating func land(_ page: PageID, speed: Double) {
        guard !reduceMotion else { return settle() }
        guard var row = rows[page], let index = order.firstIndex(of: page) else { return }
        makeRoom(around: row.y.value / Self.rowHeight, except: page)
        let home = Double(index) * Self.rowHeight, distance = row.y.value - home
        row.y.aim(at: home, Self.drop, velocity: speed)
        row.x.aim(at: 0, Self.drop)
        row.due.append(Due(wait: min(0.15, abs(distance) / 1000), change: .settle))
        row.landingFrom = distance < 0 ? -1 : 1
        rows[page] = row
    }

    /// Everything in its place at once.
    private mutating func settle() {
        rows = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, Row(y: Double($0) * Self.rowHeight)) })
        scroll = min(scroll, maxScroll)
    }

    /// Sends every other row to its slot, leaving the held page's open.
    private mutating func makeRoom(around pivot: Double, except page: PageID) {
        let gap: Int? = if case let .holding(hold) = grip { hold.target } else { nil }
        for (index, id) in (gap == nil ? order : order.filter { $0 != page }).enumerated() where id != page {
            guard var row = rows[id] else { continue }
            let slot = Double(gap.map { index < $0 ? index : index + 1 } ?? index) * Self.rowHeight
            row.due.removeAll { if case .slot = $0.change { true } else { false } }
            if reduceMotion {
                row.y.set(slot)
                row.end.set(slot)
            } else if row.y.target != slot {
                let near = max(0, Int(abs(row.y.value / Self.rowHeight - pivot).rounded()) - 1)
                let wait = Self.waits[min(near, Self.waits.count - 1)]
                if wait > 0 { row.due.append(Due(wait: wait, change: .slot(slot))) } else { row.y.aim(at: slot, Self.others) }
            }
            rows[id] = row
        }
    }

    // MARK: Time

    /// The list was scrolled by hand.
    public mutating func scrolled(to offset: Double) { scroll = min(maxScroll, max(0, offset)) }

    public mutating func step(_ dt: Double) {
        follow(dt)
        let held = held
        for page in order {
            guard var row = rows[page] else { continue }
            row.due = row.due.map { Due(wait: $0.wait - dt, change: $0.change) }
            for due in row.due where due.wait <= 0 { Self.apply(due.change, to: &row) }
            row.due.removeAll { $0.wait <= 0 }
            if page != held {
                row.y.step(dt)
                if row.raised { row.end.aim(at: row.y.value, Self.trail) } else { row.end.set(row.y.value) }
            }
            row.lift.step(dt)
            row.scale.step(dt)
            row.x.step(dt)
            row.end.step(dt)
            row.give.step(dt)
            if row.raised, page != held, row.isAtRest {
                row.raised = false
                row.end.set(row.y.value)
            }
            rows[page] = row
        }
        for (index, page) in order.enumerated() {
            guard let row = rows[page], let side = row.landingFrom, page != held else { continue }
            let distance = row.y.value - row.y.target
            guard distance * side <= 0 || abs(distance) < 1 else { continue }
            rows[page]?.landingFrom = nil
            pushNeighbors(of: index)
        }
    }

    private static func apply(_ change: Due.Change, to row: inout Row) {
        switch change {
        case let .slot(y): row.y.aim(at: y, others)
        case .settle:
            row.scale.aim(at: 1, drop)
            row.lift.aim(at: 0, shadowOut)
        case let .give(distance): row.give.aim(at: distance, giveOut)
        case .giveBack: row.give.aim(at: 0, giveBack)
        }
    }

    /// The three rows on each side of a landed one move away from it and spring back, the nearest first and furthest.
    private mutating func pushNeighbors(of index: Int) {
        for (other, page) in order.enumerated() where other != index && abs(other - index) <= 3 && page != held {
            let steps = Double(abs(other - index) - 1)
            let distance = (other < index ? -Self.push : Self.push) / pow(2, steps)
            rows[page]?.due.append(Due(wait: steps * 0.02, change: .give(distance)))
            rows[page]?.due.append(Due(wait: steps * 0.02 + 0.08, change: .giveBack))
        }
    }

    /// Keeps the held row under the pointer, scrolls near an edge and opens the gap it's over.
    private mutating func follow(_ dt: Double) {
        guard case var .holding(hold) = grip, var row = rows[hold.press.page] else { return }
        let last = min(viewport, Double(order.count) * Self.rowHeight) - Self.rowHeight
        let top = Double(hold.press.pointer.y - hold.press.grab.y)
        let middle = top + Self.rowHeight / 2
        let past = middle < Self.edge ? middle - Self.edge : max(0, middle - viewport + Self.edge)
        scroll = min(maxScroll, max(0, scroll + min(1, max(-1, past / Self.edge)) * Self.scrollSpeed * dt))
        let y = (top < 0 ? top / 5 : top > last ? last + (top - last) / 5 : top) + scroll
        row.y.set(y)
        if reduceMotion {
            row.end.set(y)
        } else {
            row.x.set(Self.maxSideways * tanh(Double(hold.press.pointer.x - hold.press.grab.x) / (2 * Self.maxSideways)))
            row.end.aim(at: y, Self.trail)
        }
        rows[hold.press.page] = row
        guard abs(y / Self.rowHeight - Double(hold.target)) > 0.5 + 3 / Self.rowHeight else { return }
        hold.target = min(order.count - 1, max(0, Int((y / Self.rowHeight).rounded())))
        grip = .holding(hold)
        makeRoom(around: Double(hold.target), except: hold.press.page)
    }
}
