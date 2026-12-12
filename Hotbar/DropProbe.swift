import AppKit
import HotbarCore
import UniformTypeIdentifiers

final class DropProbe {
    private let control: Bool
    private let output: URL
    private var samples: [String: [Double]] = [:]
    private var start = 0.0
    private var sequence = -1
    private var dwell = DragDwell()
    private var handlers: Set<String> = []
    private var accepted: AppRef?
    private var lookup: Task<Void, Never>?

    init?() {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["HOTBAR_PNG_PROBE"], ["control", "trial"].contains(mode),
              let path = env["HOTBAR_LIBRARY"], path.contains("/hotbar-e2e/libraries/X1-") else { return nil }
        control = mode == "control"
        output = URL(fileURLWithPath: path).deletingLastPathComponent()
    }

    private func fixture(_ info: any NSDraggingInfo) -> URL? {
        guard info.draggingSource == nil, info.draggingSequenceNumber == sequence,
              let items = info.draggingPasteboard.pasteboardItems, items.count == 1,
              let raw = items.first?.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL,
              url.lastPathComponent == "HotbarSample-\(output.lastPathComponent).png",
              url.path.contains("/hotbar-drive/finder/\(output.lastPathComponent)/") else { return nil }
        return url
    }

    @concurrent
    nonisolated private static func pngHandlers() async -> (Set<String>, Double) {
        let begin = CACurrentMediaTime()
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: UTType.png)
        return (Set(apps.map(\.path)), (CACurrentMediaTime() - begin) * 1000)
    }

    func enter(_ info: any NSDraggingInfo, on view: ShelfView) -> NSDragOperation {
        samples["entry_clock_ms"] = [Double(MachTime.continuousNs()) / 1e6]
        start = CACurrentMediaTime()
        defer { samples["enter_ms"] = [(CACurrentMediaTime() - start) * 1000] }
        if control { return view.dragEntered(info) }
        sequence = info.draggingSequenceNumber
        guard fixture(info) != nil else {
            view.dropProbe = nil
            return view.dragEntered(info)
        }
        lookup = Task { [weak self] in
            let (apps, ms) = await Self.pngHandlers()
            guard !Task.isCancelled, let self else { return }
            self.handlers = apps
            self.samples["lookup_ms"] = [ms]
            self.samples["ready_ms"] = [(CACurrentMediaTime() - self.start) * 1000]
            self.samples["preview_handler"] = [apps.contains("/System/Applications/Preview.app") ? 1 : 0]
            self.samples["calculator_handler"] = [apps.contains("/System/Applications/Calculator.app") ? 1 : 0]
        }
        return update(info, on: view)
    }

    private func target(_ info: any NSDraggingInfo, on view: ShelfView) -> AppRef? {
        guard info.draggingSequenceNumber == sequence, !view.showsResults, view.window?.isVisible == true,
              info.draggingSourceOperationMask.contains(.copy) else { return nil }
        let point = view.convert(info.draggingLocation, from: nil)
        let zone = view.layout.dragZone(at: point, bounds: view.bounds, page: view.strip.page, pageCount: view.strip.count)
        guard case let .cell(cell) = zone else { return nil }
        let items = view.pages[view.strip.page].items
        guard items.indices.contains(cell) else { return nil }
        let app = items[cell]
        guard view.missing[app.path] == nil, handlers.contains(app.path),
              app.path == "/System/Applications/Preview.app" else { return nil }
        return app
    }

    func update(_ info: any NSDraggingInfo, on view: ShelfView) -> NSDragOperation {
        let begin = CACurrentMediaTime()
        defer {
            samples["update_ms", default: []].append((CACurrentMediaTime() - begin) * 1000)
            let point = view.convert(info.draggingLocation, from: nil)
            samples["x", default: []].append(Double(point.x))
            samples["y", default: []].append(Double(point.y))
            samples["at_ms", default: []].append((begin - start) * 1000)
            samples["allowed", default: []].append(accepted == nil ? 0 : 1)
        }
        if control { return view.dragUpdated(info) }
        let point = view.convert(info.draggingLocation, from: nil)
        let zone = view.layout.dragZone(at: point, bounds: view.bounds, page: view.strip.page, pageCount: view.strip.count)
        if let page = dwell.update(zone, at: begin) {
            view.switchPage(to: page, .drag)
            samples["flip_ms", default: []].append((CACurrentMediaTime() - begin) * 1000)
        }
        accepted = target(info, on: view)
        guard accepted != nil else { return [] }
        if samples["first_allowed_ms"] == nil { samples["first_allowed_ms"] = [(CACurrentMediaTime() - start) * 1000] }
        return .copy
    }

    func perform(_ info: any NSDraggingInfo, on view: ShelfView) -> Bool {
        let begin = CACurrentMediaTime()
        samples["perform_ms"] = [(begin - start) * 1000]
        guard let accepted, target(info, on: view) == accepted, let url = fixture(info) else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.allowsRunningApplicationSubstitution = false
        config.addsToRecentItems = false
        config.promptsUserIfNeeded = false
        let result = output.appending(path: "completion.txt")
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: accepted.path), configuration: config) { app, error in
            let ok = app != nil && error == nil
            try? "\(ok) \((CACurrentMediaTime() - begin) * 1000)".write(to: result, atomically: true, encoding: .utf8)
        }
        samples["request_ms"] = [(CACurrentMediaTime() - begin) * 1000]
        return true
    }

    func finish() {
        lookup?.cancel()
        Task.detached { [samples, output] in
            let file = output.appending(path: "probe-\(UUID().uuidString).json")
            try? JSONEncoder().encode(samples).write(to: file)
        }
    }
}
