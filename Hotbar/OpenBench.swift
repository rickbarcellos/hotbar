import AppKit
import HotbarCore
import QuartzCore

/// `HOTBAR_BENCH=<csv path>`: shows and hides the shelf on 101 timer ticks (the first is a warm-up),
/// writes one CSV row per show, then quits. `Tools/Bench/analyze.py` checks the rows against the open target.
/// Times are mach absolute nanoseconds, the clock `CADisplayLink` timestamps use.
final class OpenBench: NSObject {
    static let samples = 100
    private static let header = "index,kind,display,link_display,refresh_hz,show_us,commit_us,phase,frames,view_tick_us"

    private struct Tick {
        let timestamp: Double
        let target: Double
    }

    private struct Sample {
        let index: Int
        let event: Double
        let exit: Double
        let display: CGDirectDisplayID
        var commit: Double?
        var viewTick: Double?
    }

    private let shelf: ShelfController
    private let url: URL
    private var screen: NSScreen?
    private var screenLink: CADisplayLink?
    private var viewLink: CADisplayLink?
    private var observer: CFRunLoopObserver?
    private var ticks: [Tick] = []
    private var pending: Sample?
    private var rows: [String] = []
    private var index = 0

    init?(shelf: ShelfController) {
#if HOTBAR_ICON_BENCH
        if let path = ProcessInfo.processInfo.environment["HOTBAR_ICON_BENCH"] {
            Self.measureIcons(shelf, output: URL(fileURLWithPath: path))
            return nil
        }
#endif
        guard let path = ProcessInfo.processInfo.environment["HOTBAR_BENCH"], !path.isEmpty else { return nil }
        self.shelf = shelf
        url = URL(fileURLWithPath: path)
        super.init()
        after(1.0) { $0.start() }
    }

    private func start() {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main,
              let content = shelf.panel.contentView
        else { return finish() }
        self.screen = screen
        let fps = Float(screen.maximumFramesPerSecond)
        let range = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        let screenLink = screen.displayLink(target: self, selector: #selector(screenTick(_:)))
        screenLink.preferredFrameRateRange = range
        screenLink.add(to: .main, forMode: .common)
        self.screenLink = screenLink
        let viewLink = content.displayLink(target: self, selector: #selector(viewTick(_:)))
        viewLink.preferredFrameRateRange = range
        viewLink.add(to: .main, forMode: .common)
        self.viewLink = viewLink
        installCommitStamp()
        after(0.6) { $0.scheduleNext() }
    }

    /// Runs after Core Animation's commit and just before the controller's `finishShow` observer at `CFIndex.max`.
    private func installCommitStamp() {
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max - 1) {
            [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.pending != nil, self.pending?.commit == nil else { return }
                self.pending?.commit = MachTime.absoluteNs()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    private func scheduleNext() {
        after(Double.random(in: 0.045...0.110)) { $0.fire() }
    }

    private func fire() {
        guard pending == nil else { return }
        let event = MachTime.absoluteNs()
        shelf.trigger(.hotkey)
        let exit = MachTime.absoluteNs()
        pending = Sample(index: index, event: event, exit: exit, display: shelf.panel.screen?.displayID ?? 0)
    }

    @objc private func screenTick(_ link: CADisplayLink) {
        let now = MachTime.absoluteNs()
        ticks.append(Tick(timestamp: link.timestamp * 1e9, target: link.targetTimestamp * 1e9))
        if ticks.count > 512 { ticks.removeFirst(ticks.count - 512) }
        guard let sample = pending, let commit = sample.commit, ticks.contains(where: { $0.timestamp > commit }) else { return }
        if sample.viewTick == nil, now - sample.event < 100e6 { return }
        pending = nil
        rows.append(row(sample))
        shelf.dismiss(.esc)
        index += 1
        if index > Self.samples { finish() } else { scheduleNext() }
    }

    @objc private func viewTick(_ link: CADisplayLink) {
        let now = MachTime.absoluteNs()
        guard let sample = pending, sample.viewTick == nil, now > sample.event else { return }
        pending?.viewTick = now
    }

    private func row(_ s: Sample) -> String {
        let period = period()
        let commit = s.commit ?? s.exit
        let eligible = vsync(after: s.event, period: period)
        let visible = vsync(after: commit, period: period)
        let phase = ticks.last(where: { $0.timestamp <= s.event }).map { (s.event - $0.timestamp) / period }
        func us(_ ns: Double) -> String { String(format: "%.2f", ns / 1000) }
        return [
            "\(s.index)", s.index == 0 ? "warm" : "sample", "\(s.display)", "\(screen?.displayID ?? 0)",
            String(format: "%.1f", 1e9 / period), us(s.exit - s.event), us(commit - s.event),
            phase.map { String(format: "%.3f", $0) } ?? "", String(format: "%.0f", ((visible - eligible) / period).rounded()),
            s.viewTick.map { us($0 - s.event) } ?? "",
        ].joined(separator: ",")
    }

    private func period() -> Double {
        let recent = ticks.suffix(16).map { $0.target - $0.timestamp }.filter { $0 > 0 }.sorted()
        return recent.isEmpty ? 1e9 / 120 : recent[recent.count / 2]
    }

    /// The first vsync after `t` on the display link's grid. A commit before that vsync is in the frame it starts.
    private func vsync(after t: Double, period: Double) -> Double {
        guard let anchor = ticks.last(where: { $0.timestamp <= t }) ?? ticks.first else { return t }
        var next = anchor.timestamp + ceil((t - anchor.timestamp) / period) * period
        if next <= t { next += period }
        return next
    }

    private func finish() {
        screenLink?.invalidate()
        viewLink?.invalidate()
        if let observer { CFRunLoopObserverInvalidate(observer) }
        let csv = ([Self.header] + rows).joined(separator: "\n") + "\n"
        try? csv.write(to: url, atomically: true, encoding: .utf8)
        after(0.3) { _ in NSApp.terminate(nil) }
    }

    private func after(_ seconds: Double, _ action: @escaping @MainActor (OpenBench) -> Void) {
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

#if HOTBAR_ICON_BENCH
extension OpenBench {
    private static func measureIcons(_ shelf: ShelfController, output: URL) {
        let trigger = MachTime.absoluteNs()
        shelf.trigger(.hotkey)
        var firstCommit: Double?
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max - 1) {
            observer, _ in
            MainActor.assumeIsolated {
                let stamp = MachTime.absoluteNs()
                let view = shelf.view
                guard shelf.state.isShown, shelf.panel.isVisible, let screen = shelf.panel.screen,
                      screen.frame.intersects(shelf.panel.frame), view.strip.page == 0 else { return }
                if firstCommit == nil { firstCommit = stamp }
                let apps = shelf.pages[0].items
                let tiles = view.strip.tiles[0]
                guard !apps.isEmpty, tiles.count >= apps.count else { return }
                for (index, app) in apps.enumerated() {
                    guard let icon = view.icons[app.path], view.missing[app.path] == nil,
                          tiles[index].contents as AnyObject? === icon.plain else { return }
                }
                CFRunLoopObserverInvalidate(observer)
                let row: [String: Double] = [
                    "trigger": trigger, "first": firstCommit ?? stamp, "ready": stamp,
                    "pages": Double(shelf.pages.count), "paths": Double(shelf.allApps.count),
                    "visible": Double(apps.count), "scale": screen.backingScaleFactor,
                    "max_hz": Double(screen.maximumFramesPerSecond),
                ]
                Task { await QueryProbe.run(shelf, row, output) }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}

enum QueryProbe {
    static var prepared = 0.0
    static var snapshot = 0.0
    static var runningReady = 0.0
    static var factsReady = 0.0
    static var renderDuration = 0.0
    static var snapshots = 0
    static var paths = 0
    static var fallbacks = 0

    static func run(_ shelf: ShelfController, _ input: [String: Double], _ output: URL) async {
        var row = input
        row["render_ms"] = renderDuration / 1e6
        try? await Task.sleep(for: .milliseconds(200))
        let start = MachTime.absoluteNs()
        shelf.view.beginSearch("c")
        row["first_letter_ms"] = (MachTime.absoluteNs() - start) / 1e6
        row["matches"] = Double(shelf.view.resultsView.shown.count)
        let next = MachTime.absoluteNs()
        shelf.searchChanged("ca")
        row["second_letter_ms"] = (MachTime.absoluteNs() - next) / 1e6
        try? await Task.sleep(for: .milliseconds(300))
        await shelf.session.factsTask?.value
        row["plain_snapshots"] = Double(snapshots)
        row["plain_paths"] = Double(paths)
        row["plain_fallbacks"] = Double(fallbacks)
        row["plain_facts_ms"] = snapshots > 0 ? (factsReady - start) / 1e6 : 0
        let menu: Double = await withCheckedContinuation { continuation in
            Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in
                MainActor.assumeIsolated {
                    let timer = Timer(timeInterval: 0.3, repeats: false) { _ in
                        MainActor.assumeIsolated { shelf.view.filterMenu.cancelTracking() }
                    }
                    RunLoop.main.add(timer, forMode: .common)
                    let menu = MachTime.absoluteNs()
                    shelf.openFilterMenu()
                    continuation.resume(returning: menu)
                }
            }
        }
        row["menu_prep_ms"] = (prepared - menu) / 1e6
        row["menu_end_ms"] = (MachTime.absoluteNs() - menu) / 1e6
        row["ready_in_menu"] = shelf.session.facts == nil ? 0 : 1
        let picked = MachTime.absoluteNs()
        shelf.pickFilter(.running)
        row["pick_sync_ms"] = (MachTime.absoluteNs() - picked) / 1e6
        row["running_from_menu_ms"] = runningReady == 0 ? 0 : (runningReady - menu) / 1e6
        await shelf.session.factsTask?.value
        row["pick_to_results_ms"] = (MachTime.absoluteNs() - picked) / 1e6
        row["facts_from_menu_ms"] = (factsReady - menu) / 1e6
        row["snapshot_ms"] = snapshot / 1e6
        row["filter_snapshots"] = Double(snapshots)
        row["filter_paths"] = Double(paths)
        row["active"] = shelf.session.query.filter == .running ? 1 : 0
        shelf.dismiss(.esc)
        shelf.trigger(.hotkey)
        let cold = snapshots
        shelf.view.beginSearch("")
        try? await Task.sleep(for: .milliseconds(200))
        await shelf.session.factsTask?.value
        row["empty_snapshots"] = Double(snapshots - cold)
        row["empty_paths"] = Double(shelf.session.facts?.count ?? 0)
        let misses = fallbacks
        shelf.searchChanged("outside-fixture")
        shelf.searchChanged("calc")
        try? await Task.sleep(for: .milliseconds(200))
        row["miss_fallbacks"] = Double(fallbacks - misses)
        row["after_miss_hits"] = Double(shelf.view.resultsView.shown.count)
        row["stale_mac"] = shelf.session.macApps.isEmpty ? 0 : 1
        shelf.view.numberKeys = true
        let first = shelf.view.resultsView.shown.first
        shelf.view.setHeldDigit(.init(keyCode: 18, index: 0, onPage: false))
        shelf.searchChanged("cale")
        row["target_changed"] = first != nil && !shelf.view.resultsView.shown.isEmpty && shelf.view.resultsView.shown.first != first ? 1 : 0
        row["changed_held"] = shelf.view.heldDigit == nil ? 0 : 1
        try? JSONEncoder().encode(row).write(to: output, options: .atomic)
        NSApp.terminate(nil)
    }
}
#endif
