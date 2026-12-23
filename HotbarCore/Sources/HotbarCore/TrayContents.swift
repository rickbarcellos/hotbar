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
        var places = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.id, $0) })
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

    /// Puts the file an app made in its place. False when it was removed from the tray before it came.
    public mutating func arrive(_ file: TrayFile, for promise: UUID) -> Bool {
        guard let place = entries.firstIndex(of: .arriving(promise)) else { return false }
        entries[place] = file.problem == nil ? .file(file) : .failed(promise)
        return true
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
