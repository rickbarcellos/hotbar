import AppKit
import HotbarCore
import QuartzCore

/// `HOTBAR_FLIP_BENCH=<csv path>`: opens the shelf, then flips it 100 times through the strip's own methods, even flips
/// as a trackpad gesture and odd flips as one wheel notch, ping-ponging between the first and last page, and records
/// every display-link tick. Writes the CSV and quits; `Tools/Bench/analyze_flips.py` checks it for hitches. Pages
/// aren't visited before, so each one's first flip is measured too. The only place Hotbar runs a display link.
/// Outside clicks don't close the shelf during the run. Any other hide, missing icons, a stalled display link or the
/// hard cap (`BenchWatchdog`) ends the run early: the CSV keeps the ticks so far and ends with an `error` row.
final class FlipBench: NSObject {
    static let flips = 100
    /// S3's gesture: 3.5% of the pitch on each of 10 frames, 35% at about 1.6 pt/ms on a 120 Hz display.
    private static let trackTicks = 10
    private static let trackFraction: CGFloat = 0.035
    private static let header = "flip,kind,phase,first_visit,timestamp_us,target_us,handler_us,commit_us,offset,system_reduce_motion"

    private enum Kind: String {
        case trackpad, wheel
    }

    /// `tracking` is any tick the bench drove the strip on: a gesture event, its release, or a notch.
    private enum Phase: String {
        case idle, tracking, settling
    }

    private struct Tick {
        let flip: Int
        let kind: Kind?
        let phase: Phase
        let firstVisit: Bool
        let timestamp: Double
        let target: Double
        let handler: Double
        var commit: Double?
        let offset: CGFloat
    }

    private let shelf: ShelfController
    private let view: ShelfView
    private let url: URL
    private var link: CADisplayLink?
    private var observer: CFRunLoopObserver?
    private var ticks: [Tick] = []
    private var commitWatch: Int?
    private var phase = Phase.idle
    private var flip = -1
    private var kind: Kind?
    private var direction = 1
    private var visited: Set<Int> = [0]
    private var firstVisit = false
    private var tracked = 0
    private var startAt: CFTimeInterval = .infinity
    private var settledAt: CFTimeInterval = 0
    private var watchdog = BenchWatchdog(at: CACurrentMediaTime())
    private var watchTimer: Timer?
    private var screenObserver: (any NSObjectProtocol)?
    private var done = false
    private let systemReducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    init?(shelf: ShelfController) {
        guard let path = ProcessInfo.processInfo.environment["HOTBAR_FLIP_BENCH"], !path.isEmpty,
              let view = shelf.panel.contentView as? ShelfView
        else { return nil }
        self.shelf = shelf
        self.view = view
        url = URL(fileURLWithPath: path)
        super.init()
        guard view.strip.count >= 2 else {
            finish(failure: "fewer than two pages", stage: "setup")
            return
        }
        view.strip.forcesSprings = true
        shelf.ignoresOutsideClicks = true
        shelf.onHide = { [weak self] reason in self?.finish(failure: "shelf hidden by \(reason.rawValue)") }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchdog.screensChanged(at: CACurrentMediaTime()) }
        }
        let watchTimer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watch() }
        }
        RunLoop.main.add(watchTimer, forMode: .common)
        self.watchTimer = watchTimer
        after(1.0) { $0.start() }
    }

    private var strip: PageStrip { view.strip }

    /// Waits for the icons, so none land mid-run; the watchdog gives up on them.
    private func start() {
        guard !done else { return }
        if !view.hasIcons { return after(0.25) { $0.start() } }
        ticks.reserveCapacity(16_384)
        shelf.trigger(.hotkey)
        guard !done else { return }
        let fps = Float(shelf.panel.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 120)
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        link.add(to: .main, forMode: .common)
        self.link = link
        installCommitStamp()
        startAt = CACurrentMediaTime() + 0.5
        watchdog.flipping(at: CACurrentMediaTime())
    }

    private func watch() {
        guard let stall = watchdog.stall(at: CACurrentMediaTime()) else { return }
        let panel = shelf.panel
        finish(failure: "\(stall); panel \(panel.isVisible ? "ordered in" : "ordered out") on display \(panel.screen?.displayID ?? 0)")
    }

    /// Runs after Core Animation's commit, like OpenBench's.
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
        let now = link.timestamp
        let period = link.targetTimestamp - link.timestamp
        var drove = false
        switch phase {
        case .idle:
            if CACurrentMediaTime() >= startAt { drove = nextFlip(at: now, period: period) }
        case .tracking:
            drove = true
            if tracked < Self.trackTicks {
                track(at: now)
            } else {
                strip.ended(at: now)
                settle(after: strip.settlingDuration, period: period)
            }
        case .settling:
            if CACurrentMediaTime() >= settledAt { drove = nextFlip(at: now, period: period) }
        }
        guard flip < Self.flips else { return }
        ticks.append(Tick(flip: flip, kind: kind, phase: drove ? .tracking : phase, firstVisit: firstVisit,
                          timestamp: link.timestamp, target: link.targetTimestamp, handler: MachTime.absoluteNs() - fire,
                          offset: strip.presentedOffset))
        if drove { commitWatch = ticks.count - 1 }
    }

    /// Returns false once every flip ran.
    private func nextFlip(at now: CFTimeInterval, period: CFTimeInterval) -> Bool {
        flip += 1
        guard flip < Self.flips else {
            finish()
            return false
        }
        if !(0..<strip.count).contains(strip.page + direction) { direction = -direction }
        firstVisit = visited.insert(strip.page + direction).inserted
        if flip.isMultiple(of: 2) {
            kind = .trackpad
            phase = .tracking
            tracked = 0
            strip.began(at: now)
            track(at: now)
        } else {
            kind = .wheel
            strip.notch(direction)
            settle(after: strip.settlingDuration, period: period)
        }
        return true
    }

    private func track(at now: CFTimeInterval) {
        strip.changed(dx: 0, dy: -CGFloat(direction) * Self.trackFraction * strip.pitch, at: now)
        tracked += 1
    }

    private func settle(after duration: CFTimeInterval, period: CFTimeInterval) {
        phase = .settling
        settledAt = CACurrentMediaTime() + duration + 2 * period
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
                t.flip >= 0 ? "\(t.flip)" : "", t.kind?.rawValue ?? "", t.phase.rawValue, t.firstVisit ? "1" : "0",
                String(format: "%.3f", t.timestamp * 1e6), String(format: "%.3f", t.target * 1e6),
                String(format: "%.2f", t.handler / 1000), t.commit.map { String(format: "%.3f", $0 / 1000) } ?? "",
                String(format: "%.2f", t.offset), systemReducesMotion ? "1" : "0",
            ].joined(separator: ",")
        }
        let error = failure.map { ["error,\(stage ?? stageName),\($0)"] } ?? []
        try? (([Self.header] + rows + error).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        after(0.3) { _ in NSApp.terminate(nil) }
    }

    private var stageName: String {
        switch watchdog.stage {
        case .icons: "icons"
        case .flipping: flip < 0 ? "opening" : "flip \(flip + 1) of \(Self.flips)"
        }
    }

    private func after(_ seconds: Double, _ action: @escaping @MainActor (FlipBench) -> Void) {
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
