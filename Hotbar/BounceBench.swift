import AppKit
import HotbarCore
import QuartzCore

/// `HOTBAR_BOUNCE_BENCH=<csv path>`: opens the shelf and runs the launch bounce through `LaunchBounces`, the production
/// path minus the launch itself, on the first page's tiles: four full three-hop bounces, six that land early (at 15, 35,
/// 50, 70 and 85% of the first hop and 30% into the second), and three icons at once, 120 ms apart. Every display-link
/// tick records the first icon's height from its presentation layer next to `LaunchBounce.height` at that moment, and
/// each sequence ends with a rest row per icon. Writes the CSV and quits; `Tools/Bench/analyze_bounces.py` checks it.
/// Like the flip bench it forces the motion whatever Reduce Motion says, ignores outside clicks, and ends early with an
/// `error` row on any hide, missing icons or a stalled display link (`BenchWatchdog`).
final class BounceBench: NSObject {
    private static let header = "seq,scenario,phase,timestamp_us,target_us,handler_us,commit_us,presented_dy,expected_dy,system_reduce_motion"
    private static let rest: CFTimeInterval = 0.3

    private struct Sequence {
        let scenario: String
        let tiles: [Int]
        /// Seconds after the first icon starts when every icon is told its app finished launching; nil runs all hops.
        let landAfter: CFTimeInterval?
        let stagger: CFTimeInterval
    }

    private enum Phase: String {
        case idle, start, land, bouncing, rest
    }

    private struct Tick {
        let seq: Int
        let scenario: String
        let phase: Phase
        let timestamp: Double
        let target: Double
        let handler: Double
        var commit: Double?
        let presented: Double
        let expected: Double
    }

    private static let sequences: [Sequence] = [
        Sequence(scenario: "full", tiles: [1], landAfter: nil, stagger: 0),
        Sequence(scenario: "full", tiles: [7], landAfter: nil, stagger: 0),
        Sequence(scenario: "full", tiles: [2], landAfter: nil, stagger: 0),
        Sequence(scenario: "full", tiles: [8], landAfter: nil, stagger: 0),
        Sequence(scenario: "land_p15", tiles: [1], landAfter: 0.105, stagger: 0),
        Sequence(scenario: "land_p35", tiles: [2], landAfter: 0.245, stagger: 0),
        Sequence(scenario: "land_p50", tiles: [3], landAfter: 0.350, stagger: 0),
        Sequence(scenario: "land_p70", tiles: [7], landAfter: 0.490, stagger: 0),
        Sequence(scenario: "land_p85", tiles: [8], landAfter: 0.595, stagger: 0),
        Sequence(scenario: "land_hop2", tiles: [9], landAfter: 0.910, stagger: 0),
        Sequence(scenario: "concurrent", tiles: [1, 2, 7], landAfter: 0.85, stagger: 0.12),
        Sequence(scenario: "concurrent", tiles: [0, 4, 9], landAfter: nil, stagger: 0.12),
    ]

    private let shelf: ShelfController
    private let view: ShelfView
    private let bounces: LaunchBounces
    private let url: URL
    private var link: CADisplayLink?
    private var observer: CFRunLoopObserver?
    private var ticks: [Tick] = []
    private var commitWatch: Int?
    private var seq = -1
    private var seqStart: CFTimeInterval = 0
    private var started: [Int: CFTimeInterval] = [:]
    private var landed = false
    private var restAt: CFTimeInterval = .infinity
    private var nextAt: CFTimeInterval = .infinity
    private var watchdog = BenchWatchdog(at: CACurrentMediaTime())
    private var watchTimer: Timer?
    private var done = false
    private let systemReducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    init?(shelf: ShelfController) {
        guard let path = ProcessInfo.processInfo.environment["HOTBAR_BOUNCE_BENCH"], !path.isEmpty,
              let view = shelf.panel.contentView as? ShelfView
        else { return nil }
        self.shelf = shelf
        self.view = view
        bounces = shelf.launchBounces
        url = URL(fileURLWithPath: path)
        super.init()
        let needed = (Self.sequences.flatMap(\.tiles).max() ?? 0) + 1
        guard view.strip.tiles.first?.count ?? 0 >= needed else {
            finish(failure: "the first page has fewer than \(needed) apps", stage: "setup")
            return
        }
        bounces.forcesMotion = true
        shelf.ignoresOutsideClicks = true
        shelf.onHide = { [weak self] reason in self?.finish(failure: "shelf hidden by \(reason.rawValue)") }
        let watchTimer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watch() }
        }
        RunLoop.main.add(watchTimer, forMode: .common)
        self.watchTimer = watchTimer
        after(1.0) { $0.start() }
    }

    private var tiles: [NoActionLayer] { view.strip.tiles[view.strip.page] }

    /// Waits for the icons, so none land mid-run; the watchdog gives up on them.
    private func start() {
        guard !done else { return }
        if !view.hasIcons { return after(0.25) { $0.start() } }
        ticks.reserveCapacity(8_192)
        shelf.trigger(.hotkey)
        guard !done else { return }
        let fps = Float(shelf.panel.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 120)
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        link.add(to: .main, forMode: .common)
        self.link = link
        installCommitStamp()
        nextAt = CACurrentMediaTime() + 0.5
        watchdog.flipping(at: CACurrentMediaTime())
    }

    private func watch() {
        guard let stall = watchdog.stall(at: CACurrentMediaTime()) else { return }
        finish(failure: "\(stall); panel \(shelf.panel.isVisible ? "ordered in" : "ordered out")")
    }

    /// Runs after Core Animation's commit, like the flip bench's.
    private func installCommitStamp() {
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max - 1) {
            [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let index = self.commitWatch else { return }
                self.ticks[index].commit = MachTime.absoluteNs()
                self.commitWatch = nil
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    @objc private func tick(_ link: CADisplayLink) {
        let fire = MachTime.absoluteNs()
        watchdog.ticked(at: CACurrentMediaTime())
        let now = CACurrentMediaTime()
        var phase = Phase.idle
        if seq >= 0, seq < Self.sequences.count {
            let sequence = Self.sequences[seq]
            phase = started.isEmpty && restAt == .infinity ? .idle : .bouncing
            for (i, index) in sequence.tiles.enumerated() where started[index] == nil && now >= seqStart + Double(i) * sequence.stagger {
                bounces.start(view.app(index), on: tiles[index])
                started[index] = tiles[index].convertTime(now, from: nil)
                phase = .start
            }
            if let landAfter = sequence.landAfter, !landed, now >= seqStart + landAfter, started.count == sequence.tiles.count {
                for index in sequence.tiles { bounces.land(view.app(index).path, reason: "launched") }
                landed = true
                phase = .land
            }
            if restAt == .infinity, started.count == sequence.tiles.count, bounces.isEmpty {
                restAt = now + Self.rest
            }
        }
        if now >= restAt {
            recordRest(link, fire: fire)
            restAt = .infinity
            nextAt = now + 0.1
        }
        if now >= nextAt, nextSequence(at: now) == false { return }
        guard seq >= 0, seq < Self.sequences.count else { return }
        let sequence = Self.sequences[seq]
        let first = sequence.tiles[0]
        let (presented, expected) = heights(first, sequence)
        ticks.append(Tick(seq: seq, scenario: sequence.scenario, phase: phase, timestamp: link.timestamp, target: link.targetTimestamp,
                          handler: MachTime.absoluteNs() - fire, presented: presented, expected: expected))
        if phase == .start || phase == .land { commitWatch = ticks.count - 1 }
    }

    /// The icon's height now, from its presentation layer, and the curve's at the same moment.
    private func heights(_ index: Int, _ sequence: Sequence) -> (Double, Double) {
        let layer = tiles[index]
        let presented = ((layer.presentation() ?? layer).value(forKeyPath: "transform.translation.y") as? Double ?? 0) * LaunchBounces.upward(layer)
        guard let start = started[index] else { return (presented, 0) }
        let elapsed = layer.convertTime(CACurrentMediaTime(), from: nil) - start
        let hops = landed ? sequence.landAfter.flatMap(LaunchBounce.finishingHop(after:)).map { $0 + 1 } : nil
        return (presented, LaunchBounce.height(at: elapsed, hops: hops ?? LaunchBounce.maxHops))
    }

    private func recordRest(_ link: CADisplayLink, fire: Double) {
        let sequence = Self.sequences[seq]
        for index in sequence.tiles {
            let layer = tiles[index]
            let presented = ((layer.presentation() ?? layer).value(forKeyPath: "transform.translation.y") as? Double ?? 0) * LaunchBounces.upward(layer)
            ticks.append(Tick(seq: seq, scenario: sequence.scenario, phase: .rest, timestamp: link.timestamp, target: link.targetTimestamp,
                              handler: MachTime.absoluteNs() - fire, presented: presented, expected: 0))
        }
    }

    /// Returns false once every sequence ran.
    private func nextSequence(at now: CFTimeInterval) -> Bool {
        nextAt = .infinity
        seq += 1
        guard seq < Self.sequences.count else {
            finish()
            return false
        }
        seqStart = now
        started = [:]
        landed = false
        return true
    }

    /// A failure adds an `error,<stage>,<reason>` row after the ticks so far.
    private func finish(failure: String? = nil, stage: String? = nil) {
        guard !done else { return }
        done = true
        link?.invalidate()
        link = nil
        watchTimer?.invalidate()
        if let observer { CFRunLoopObserverInvalidate(observer) }
        let rows = ticks.map { t in
            [
                "\(t.seq)", t.scenario, t.phase.rawValue,
                String(format: "%.3f", t.timestamp * 1e6), String(format: "%.3f", t.target * 1e6),
                String(format: "%.2f", t.handler / 1000), t.commit.map { String(format: "%.3f", $0 / 1000) } ?? "",
                String(format: "%.4f", t.presented), String(format: "%.4f", t.expected), systemReducesMotion ? "1" : "0",
            ].joined(separator: ",")
        }
        let stageName = seq < 0 ? "opening" : "sequence \(seq + 1) of \(Self.sequences.count)"
        let error = failure.map { ["error,\(stage ?? stageName),\($0)"] } ?? []
        try? (([Self.header] + rows + error).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        after(0.3) { _ in NSApp.terminate(nil) }
    }

    private func after(_ seconds: Double, _ action: @escaping @MainActor (BounceBench) -> Void) {
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        }
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
    }
}
