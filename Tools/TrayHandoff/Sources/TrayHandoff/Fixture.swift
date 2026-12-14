import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

nonisolated final class Fixture: Sendable {
  enum Failure: Error { case refused, unverified }
  static let name = "Cover.png"
  static let png =
    Data(
      base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAACQAAAAcCAIAAACGS4oPAAAAd0lEQVR42mP4nRpEN8QwatmIs+z/m/XIiFaWoVlDjJUMVLcJj30M/ycEk4MIWYZVFwNNbMJh36hlI8QyslNjglY7GiLGMiy6yLOMGOvJ00WUZdRCo5YNpGUqYo64EBUsw2M6fkSUZWSbjgcx0NR0dMvoYMcIsAwAl0W41jqYq3UAAAAASUVORK5CYII="
    ) ?? Data()

  let root: URL
  let source: URL
  let output: URL
  private let input: FileHandle
  private let destination: FileHandle
  private let original: FileHandle

  init(id: UUID = UUID()) throws {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
      .appendingPathComponent("Tray-\(id.uuidString)", isDirectory: true)
    let target = folder.appendingPathComponent("Deliverables", isDirectory: true)
    root = folder
    source = folder.appendingPathComponent(Self.name)
    output = target.appendingPathComponent(Self.name)
    guard !Self.png.isEmpty, mkdir(folder.path, 0o700) == 0, mkdir(target.path, 0o700) == 0 else {
      throw Failure.refused
    }
    input = try Self.handle(open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW))
    destination = try Self.handle(open(target.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW))
    try Self.png.write(to: source, options: .withoutOverwriting)
    original = try Self.handle(openat(input.fileDescriptor, Self.name, O_NOFOLLOW | O_RDONLY))
  }

  func accepts(_ url: URL, count: Int, copy: Bool, promised: Bool, tile: Bool) -> Bool {
    count == 1 && copy && !promised && !tile && local(url, matches: source)
  }

  private func local(_ url: URL, matches expected: URL) -> Bool {
    url.isFileURL && (url.host ?? "").isEmpty && url.query == nil && url.fragment == nil
      && url.path == expected.path && !url.hasDirectoryPath
  }

  func write(to url: URL) throws {
    guard local(url, matches: output),
      try unchanged(), try sameDirectory()
    else { throw Failure.refused }
    let parent = destination.fileDescriptor
    let stage = ".tray-\(UUID().uuidString)"
    let file = try Self.handle(openat(parent, stage, O_CREAT | O_EXCL | O_NOFOLLOW | O_RDWR, 0o600))
    defer {
      if let created = try? Self.handle(openat(parent, stage, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)),
        (try? sameFile(created, file)) == true
      {
        _ = unlinkat(parent, stage, 0)
      }
    }
    let bytes = try read(original)
    guard bytes == Self.png else { throw Failure.refused }
    try file.write(contentsOf: bytes)
    try file.synchronize()
    guard try read(file) == bytes, try unchanged(), try sameDirectory(),
      linkat(parent, stage, parent, Self.name, 0) == 0
    else { throw Failure.refused }
    guard (try? verified()) == true else { throw Failure.unverified }
  }

  func unchanged() throws -> Bool {
    let folder = try Self.handle(open(root.path, O_DIRECTORY | O_RDONLY | O_NOFOLLOW))
    let current = try Self.handle(
      openat(input.fileDescriptor, Self.name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW))
    return try sameFile(folder, input) && sameFile(current, original) && read(current) == Self.png
  }

  func verified() throws -> Bool {
    let copy = try Self.handle(
      openat(destination.fileDescriptor, Self.name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW))
    return try unchanged() && sameDirectory() && !sameFile(original, copy) && read(copy) == Self.png
  }

  private func sameDirectory() throws -> Bool {
    let actual = try Self.handle(
      open(output.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW))
    return try sameFile(actual, destination)
  }

  private static func handle(_ descriptor: Int32) throws -> FileHandle {
    guard descriptor >= 0 else { throw Failure.refused }
    return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
  }

  private func sameFile(_ a: FileHandle, _ b: FileHandle) throws -> Bool {
    var lhs = stat()
    var rhs = stat()
    guard fstat(a.fileDescriptor, &lhs) == 0, fstat(b.fileDescriptor, &rhs) == 0 else {
      throw Failure.refused
    }
    return lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino
  }

  private func read(_ file: FileHandle) throws -> Data {
    var bytes = Data(count: Self.png.count + 1)
    let count = bytes.withUnsafeMutableBytes { buffer -> Int in
      guard let address = buffer.baseAddress else { return -1 }
      return pread(file.fileDescriptor, address, buffer.count, 0)
    }
    guard count == Self.png.count else { throw Failure.refused }
    bytes.count = count
    return bytes
  }
}
