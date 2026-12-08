import Foundation

public enum LibraryCodec {
    public static let schema = 1

    public struct Decoded: Hashable, Sendable {
        public let library: Library
        public let schema: Int

        /// A file from a newer Hotbar opens read-only so this version never overwrites what it can't represent.
        public var isReadOnly: Bool { schema > LibraryCodec.schema }
    }

    public enum DecodeError: Error, Hashable, Sendable {
        case malformed
        case unsupportedSchema(Int)
        case newerSchema(Int)
        case invalid(EditError)
    }

    public static func encode(_ library: Library) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let file = File(schema: schema, pages: library.pages, toggleShortcut: library.toggleShortcut)
        return try encoder.encode(file)
    }

    public static func decode(_ data: Data) throws(DecodeError) -> Decoded {
        let decoder = JSONDecoder()
        guard let version = try? decoder.decode(Version.self, from: data) else { throw .malformed }
        guard version.schema >= 1 else { throw .unsupportedSchema(version.schema) }
        guard let file = try? decoder.decode(File.self, from: data) else {
            throw version.schema > schema ? .newerSchema(version.schema) : .malformed
        }
        do {
            let library = try Library(pages: file.pages, toggleShortcut: file.toggleShortcut)
            return Decoded(library: library, schema: version.schema)
        } catch {
            throw .invalid(error)
        }
    }

    private struct Version: Decodable {
        let schema: Int
    }

    private struct File: Codable {
        let schema: Int
        let pages: [Page]
        let toggleShortcut: Shortcut?
    }
}
