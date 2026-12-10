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

#if DEBUG
/// Throwaway Part B spike bench gated on HOTBAR_BOUNCE_BENCH=<csv> (and optional HOTBAR_BOUNCE_STILL=<pt> for peak
/// geometry screenshots). Mirrors FlipBench's CADisplayLink + beforeWaiting commit observer verbatim.
final class BounceBench: NSObject {
    private struct Spec {
        let scenario: String
        let tiles: [Int]
        let lift: CGFloat
        let duration: CFTimeInterval
        let upFraction: Double
        let maxBounces: Int
        let stopAfter: CFTimeInterval?
        let stagger: CFTimeInterval
    }

    private struct Tick {
        let seq: Int
        let scenario: String
        let phase: String
        let timestamp: Double
        let target: Double
        let handler: Double
        var commit: Double?
        let presentedDY: Double
        let expectedDY: Double
        let startUs: Double?
        let stopUs: Double?
        let retargetJumpPt: Double?
    }

    private static let header = "seq,scenario,phase,timestamp_us,target_us,handler_us,commit_us,presented_dy,expected_dy,start_us,stop_us,retarget_jump_pt,system_reduce_motion"
    private static let key = "bounce.launch"

    private let shelf: ShelfController
    private let view: ShelfView
    private let url: URL?
    private let stillLift: CGFloat?
    private var link: CADisplayLink?
    private var observer: CFRunLoopObserver?
    private var ticks: [Tick] = []
    private var commitWatch: Int?
    private var done = false
    private let systemReducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private let specs: [Spec] = [
        Spec(scenario: "dock_3x_cap", tiles: [1], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: nil, stagger: 0),
        Spec(scenario: "dock_3x_cap", tiles: [7], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: nil, stagger: 0),
        Spec(scenario: "dock_3x_cap", tiles: [2], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: nil, stagger: 0),
        Spec(scenario: "dock_3x_cap", tiles: [8], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: nil, stagger: 0),
        Spec(scenario: "dock_retarget_p15", tiles: [1], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: 0.105, stagger: 0),
        Spec(scenario: "dock_retarget_p35", tiles: [2], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: 0.245, stagger: 0),
        Spec(scenario: "dock_retarget_p50", tiles: [3], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: 0.350, stagger: 0),
        Spec(scenario: "dock_retarget_p70", tiles: [7], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: 0.490, stagger: 0),
        Spec(scenario: "dock_retarget_p85", tiles: [8], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: 0.595, stagger: 0),
        Spec(scenario: "dock_retarget_hop2", tiles: [9], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: 0.910, stagger: 0),
        Spec(scenario: "dock_concurrent_3", tiles: [1, 2, 7], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: 0.85, stagger: 0.12),
        Spec(scenario: "dock_concurrent_3", tiles: [0, 4, 9], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: 0.52, stagger: 0.12),
        Spec(scenario: "dock_concurrent_3", tiles: [1, 3, 8], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: nil, stagger: 0.12),
        Spec(scenario: "dock_concurrent_3", tiles: [2, 5, 10], lift: 18, duration: 0.70, upFraction: 0.5, maxBounces: 3, stopAfter: 1.05, stagger: 0.12),
        Spec(scenario: "paper_3x_cap", tiles: [1], lift: 32, duration: 0.60, upFraction: 260.0 / 600.0, maxBounces: 3, stopAfter: nil, stagger: 0),
        Spec(scenario: "paper_3x_cap", tiles: [7], lift: 32, duration: 0.60, upFraction: 260.0 / 600.0, maxBounces: 3, stopAfter: nil, stagger: 0),
        Spec(scenario: "paper_retarget_p40", tiles: [2], lift: 32, duration: 0.60, upFraction: 260.0 / 600.0, maxBounces: 3, stopAfter: 0.240, stagger: 0),
        Spec(scenario: "paper_retarget_p75", tiles: [8], lift: 32, duration: 0.60, upFraction: 260.0 / 600.0, maxBounces: 3, stopAfter: 0.450, stagger: 0),
    ]

    private var seq = -1
    private var seqStartTime: CFTimeInterval = 0
    private var seqEndTime: CFTimeInterval = 0
    private var nextStartAt: CFTimeInterval = .infinity
    private var startedTiles: [Int: CFTimeInterval] = [:]
    private var stoppedTiles: Set<Int> = []
    private var activeLayers: [Int: NoActionLayer] = [:]

    init?(shelf: ShelfController) {
        let env = ProcessInfo.processInfo.environment
        let csvPath = env["HOTBAR_BOUNCE_BENCH"]
        let stillStr = env["HOTBAR_BOUNCE_STILL"]
        let hasCSV = csvPath.map { !$0.isEmpty } ?? false
        let liftVal = stillStr.flatMap { Double($0) }.map { CGFloat($0) }
        guard (hasCSV || liftVal != nil), let view = shelf.panel.contentView as? ShelfView else { return nil }
        self.shelf = shelf
        self.view = view
        self.url = hasCSV ? URL(fileURLWithPath: csvPath!) : nil
        self.stillLift = liftVal
        super.init()
        shelf.ignoresOutsideClicks = true
        after(0.8) { $0.start() }
    }

    private func start() {
        guard !done else { return }
        if !view.hasIcons { return after(0.2) { $0.start() } }
        shelf.trigger(.hotkey)
        if let lift = stillLift {
            applyStillPreview(lift: lift)
            return
        }
        ticks.reserveCapacity(8_192)
        let fps = Float(shelf.panel.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 120)
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        link.add(to: .main, forMode: .common)
        self.link = link
        installCommitStamp()
        nextStartAt = CACurrentMediaTime() + 0.3
    }

    private func applyStillPreview(lift: CGFloat) {
        let tiles = view.strip.tiles.first ?? []
        for idx in [1, 7] where idx < tiles.count {
            tiles[idx].transform = CATransform3DMakeTranslation(0, lift, 0)
        }
        if tiles.count > 1 {
            view.showMessage("Notes", above: 1)
        }
    }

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

    private static func makeBounceAnimation(lift: CGFloat, duration: CFTimeInterval, upFraction: Double,
                                            repeatCount: Float, beginTime: CFTimeInterval?, fps: Float) -> CAKeyframeAnimation {
        let anim = CAKeyframeAnimation(keyPath: "transform.translation.y")
        anim.values = [0.0, Double(lift), 0.0]
        anim.keyTimes = [0.0, NSNumber(value: upFraction), 1.0]
        anim.timingFunctions = [
            CAMediaTimingFunction(controlPoints: 1.0 / 3.0, 2.0 / 3.0, 2.0 / 3.0, 1.0),
            CAMediaTimingFunction(controlPoints: 1.0 / 3.0, 0.0, 2.0 / 3.0, 1.0 / 3.0),
        ]
        anim.duration = duration
        anim.repeatCount = repeatCount
        if let beginTime { anim.beginTime = beginTime }
        anim.isRemovedOnCompletion = true
        anim.preferredFrameRateRange = CAFrameRateRange(minimum: min(80, fps), maximum: fps, preferred: fps)
        return anim
    }

    private static func expectedDY(elapsed: CFTimeInterval, lift: CGFloat, duration: CFTimeInterval,
                                   upFraction: Double, hops: Int) -> Double {
        guard elapsed >= 0 else { return 0 }
        let total = Double(hops) * duration
        guard elapsed < total else { return 0 }
        let u = elapsed.truncatingRemainder(dividingBy: duration) / duration
        if u <= upFraction {
            let s = u / upFraction
            return Double(lift) * (1.0 - (1.0 - s) * (1.0 - s))
        } else {
            let s = (u - upFraction) / (1.0 - upFraction)
            return Double(lift) * (1.0 - s * s)
        }
    }

    private func presentedDY(of layer: CALayer) -> Double {
        if let p = layer.presentation(), let v = p.value(forKeyPath: "transform.translation.y") as? NSNumber {
            return v.doubleValue
        }
        return (layer.value(forKeyPath: "transform.translation.y") as? NSNumber)?.doubleValue ?? 0
    }

    @objc private func tick(_ link: CADisplayLink) {
        let fire = MachTime.absoluteNs()
        let now = CACurrentMediaTime()
        let fps = Float(shelf.panel.screen?.maximumFramesPerSecond ?? 120)
        let tiles = view.strip.tiles.first ?? []

        var phase = "idle"
        var startUs: Double?
        var stopUs: Double?
        var retargetJump: Double?
        var drove = false

        if seq < 0 || now >= seqEndTime {
            if seq >= 0 {
                for (_, layer) in activeLayers { layer.removeAnimation(forKey: Self.key) }
                activeLayers.removeAll()
                startedTiles.removeAll()
                stoppedTiles.removeAll()
            }
            if now >= nextStartAt {
                seq += 1
                if seq >= specs.count {
                    finish()
                    return
                }
                let spec = specs[seq]
                seqStartTime = now
                let maxStagger = Double(max(0, spec.tiles.count - 1)) * spec.stagger
                let lastStop: CFTimeInterval
                if let stopAfter = spec.stopAfter {
                    let hops = min(spec.maxBounces, Int(floor(stopAfter / spec.duration)) + 1)
                    lastStop = maxStagger + Double(hops) * spec.duration + 0.12
                } else {
                    lastStop = maxStagger + Double(spec.maxBounces) * spec.duration + 0.12
                }
                seqEndTime = now + lastStop
                nextStartAt = seqEndTime + 0.08
            }
        }

        var pDY = 0.0
        var eDY = 0.0
        if seq >= 0 && seq < specs.count && now < seqEndTime {
            let spec = specs[seq]
            phase = "bouncing"
            for (i, tileIdx) in spec.tiles.enumerated() where tileIdx < tiles.count {
                let layer = tiles[tileIdx]
                let due = seqStartTime + Double(i) * spec.stagger
                if startedTiles[tileIdx] == nil && now >= due {
                    let t0 = MachTime.absoluteNs()
                    let layerNow = layer.convertTime(now, from: nil)
                    let anim = Self.makeBounceAnimation(
                        lift: spec.lift, duration: spec.duration, upFraction: spec.upFraction,
                        repeatCount: Float(spec.maxBounces), beginTime: layerNow, fps: fps
                    )
                    layer.add(anim, forKey: Self.key)
                    let dtUs = (MachTime.absoluteNs() - t0) / 1000.0
                    startedTiles[tileIdx] = layerNow
                    activeLayers[tileIdx] = layer
                    if i == 0 { startUs = dtUs }
                    phase = "start"
                    drove = true
                }
                if let stopAfter = spec.stopAfter, let tStart = startedTiles[tileIdx], !stoppedTiles.contains(tileIdx) {
                    let layerNow = layer.convertTime(now, from: nil)
                    let elapsed = layerNow - tStart
                    if elapsed >= stopAfter {
                        let beforeDY = presentedDY(of: layer)
                        let t0 = MachTime.absoluteNs()
                        let hop = Int(floor(elapsed / spec.duration))
                        if hop < spec.maxBounces {
                            let finishAnim = Self.makeBounceAnimation(
                                lift: spec.lift, duration: spec.duration, upFraction: spec.upFraction,
                                repeatCount: 1, beginTime: tStart + Double(hop) * spec.duration, fps: fps
                            )
                            layer.add(finishAnim, forKey: Self.key)
                        } else {
                            layer.removeAnimation(forKey: Self.key)
                        }
                        let dtUs = (MachTime.absoluteNs() - t0) / 1000.0
                        let afterDY = presentedDY(of: layer)
                        stoppedTiles.insert(tileIdx)
                        if i == 0 {
                            stopUs = dtUs
                            retargetJump = abs(afterDY - beforeDY)
                        }
                        phase = "retarget"
                        drove = true
                    }
                }
            }

            if let primaryIdx = spec.tiles.first, let layer = activeLayers[primaryIdx], let tStart = startedTiles[primaryIdx] {
                let layerNow = layer.convertTime(now, from: nil)
                let elapsed = layerNow - tStart
                let hops: Int
                if let stopAfter = spec.stopAfter, stoppedTiles.contains(primaryIdx) {
                    hops = min(spec.maxBounces, Int(floor(stopAfter / spec.duration)) + 1)
                } else {
                    hops = spec.maxBounces
                }
                pDY = presentedDY(of: layer)
                eDY = Self.expectedDY(elapsed: elapsed, lift: spec.lift, duration: spec.duration, upFraction: spec.upFraction, hops: hops)
            }
        }

        let scenario = (seq >= 0 && seq < specs.count) ? specs[seq].scenario : "warmup"
        ticks.append(Tick(
            seq: seq, scenario: scenario, phase: phase,
            timestamp: link.timestamp, target: link.targetTimestamp,
            handler: MachTime.absoluteNs() - fire,
            presentedDY: pDY, expectedDY: eDY,
            startUs: startUs, stopUs: stopUs, retargetJumpPt: retargetJump
        ))
        if drove { commitWatch = ticks.count - 1 }
    }

    private func finish() {
        guard !done else { return }
        done = true
        link?.invalidate()
        link = nil
        if let observer { CFRunLoopObserverInvalidate(observer) }
        if let url {
            let rows = ticks.map { t in
                [
                    t.seq >= 0 ? "\(t.seq)" : "",
                    t.scenario,
                    t.phase,
                    String(format: "%.3f", t.timestamp * 1e6),
                    String(format: "%.3f", t.target * 1e6),
                    String(format: "%.2f", t.handler / 1000),
                    t.commit.map { String(format: "%.3f", $0 / 1000) } ?? "",
                    String(format: "%.3f", t.presentedDY),
                    String(format: "%.3f", t.expectedDY),
                    t.startUs.map { String(format: "%.2f", $0) } ?? "",
                    t.stopUs.map { String(format: "%.2f", $0) } ?? "",
                    t.retargetJumpPt.map { String(format: "%.4f", $0) } ?? "",
                    systemReducesMotion ? "1" : "0",
                ].joined(separator: ",")
            }
            try? (([Self.header] + rows).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        after(0.25) { _ in NSApp.terminate(nil) }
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
#endif
