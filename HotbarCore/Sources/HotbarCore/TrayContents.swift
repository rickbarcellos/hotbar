import Foundation

/// What the tray holds, in the order it came in. A file is in once, however often it's dropped.
public struct TrayContents: Hashable, Sendable {
    public enum Entry: Hashable, Sendable {
        case file(TrayFile)
        /// A file its app is still making.
        case arriving(UUID)
        /// An app never made the file it promised.
        case failed(UUID)

        public enum ID: Hashable, Sendable {
            case path(String), promise(UUID)
        }

        public var id: ID {
            switch self {
            case let .file(file): TrayContents.id(of: file.url)
            case let .arriving(promise), let .failed(promise): .promise(promise)
            }
        }

        public var file: TrayFile? {
            if case let .file(file) = self { file } else { nil }
        }

        public var isReady: Bool {
            if case let .file(file) = self { file.problem == nil } else { false }
        }
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }
    public var files: [TrayFile] { entries.compactMap(\.file) }
    public var readyCount: Int { entries.count(where: \.isReady) }

    /// How many of these files aren't in yet.
    public func countNew(_ urls: [URL]) -> Int {
        Set(urls.map(Self.id(of:))).subtracting(entries.map(\.id)).count
    }

    /// Looks at each file as it goes in. One that's already in keeps its place.
    public mutating func add(_ urls: [URL]) {
        // Two entries can come to share an id: macOS drops /private from an address only while the file is there.
        var places = Dictionary(entries.enumerated().map { ($1.id, $0) }) { first, _ in first }
        for url in urls {
            let entry = Entry.file(TrayFile(at: url))
            if let place = places[entry.id] {
                entries[place] = entry
            } else {
                places[entry.id] = entries.count
                entries.append(entry)
            }
        }
    }

    public mutating func expect(_ promise: UUID) {
        entries.append(.arriving(promise))
    }

    /// Puts the file an app made in its place, or says there that it made none. A file that's already in isn't added again,
    /// and one removed from the tray before it came stays out.
    public mutating func arrive(_ file: TrayFile?, for promise: UUID) {
        guard let place = entries.firstIndex(of: .arriving(promise)) else { return }
        guard let file, file.problem == nil else { return entries[place] = .failed(promise) }
        let made = Entry.file(file)
        if entries.contains(where: { $0.id == made.id }) { entries.remove(at: place) } else { entries[place] = made }
    }

    public mutating func remove(_ ids: Set<Entry.ID>) {
        entries.removeAll { ids.contains($0.id) }
    }

    /// Takes in what a later look found, for the files that are still here.
    public mutating func update(_ looked: [TrayFile]) {
        let found = Dictionary(looked.map { (Entry.file($0).id, $0) }) { $1 }
        for (place, entry) in entries.enumerated() {
            if entry.file != nil, let file = found[entry.id] { entries[place] = .file(file) }
        }
    }

    public static func id(of url: URL) -> Entry.ID { .path(url.standardizedFileURL.path) }
}
