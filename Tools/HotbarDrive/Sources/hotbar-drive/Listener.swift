import Foundation
import Network

/// M4's stand-in for gethotbar.app/api/feedback: an HTTP listener on the loopback interface that answers each request
/// with the next status in `statuses` (the last one repeats) and keeps every request. Nothing leaves the Mac.
nonisolated final class FeedbackListener: @unchecked Sendable {
    struct Request {
        let line: String
        let body: Data
    }

    private let listener: NWListener
    private let statuses: [Int]
    private let queue = DispatchQueue(label: "hotbar-drive.feedback-listener")
    private let lock = NSLock()
    private var received: [Request] = []

    init(statuses: [Int]) throws {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.acceptLocalOnly = true
        listener = try NWListener(using: params, on: .any)
        self.statuses = statuses
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        listener.start(queue: queue)
    }

    /// The URL to hand the app as HOTBAR_FEEDBACK_URL, once the listener has a port. The host is localhost, an unqualified
    /// name, because App Transport Security refuses plain HTTP to an IP address from macOS 14 on and allows it to an
    /// unqualified name.
    @MainActor func url(timeout: Double = 3) -> String? {
        let end = Date(timeIntervalSinceNow: timeout)
        while listener.port == nil || listener.port?.rawValue == 0 {
            if Date() >= end { return nil }
            idle(0.02)
        }
        return listener.port.map { "http://localhost:\($0.rawValue)/api/feedback" }
    }

    var requests: [Request] { lock.withLock { received } }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let split = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<split.lowerBound], as: UTF8.self)
                let length = head.split(separator: "\r\n").lazy.compactMap { line -> Int? in
                    let parts = line.split(separator: ":", maxSplits: 1)
                    return parts.count == 2 && parts[0].lowercased() == "content-length" ? Int(parts[1].trimmingCharacters(in: .whitespaces)) : nil
                }.first ?? 0
                let body = buffer[split.upperBound...]
                if body.count >= length {
                    answer(connection, line: head.split(separator: "\r\n").first.map(String.init) ?? "", body: Data(body.prefix(length)))
                    return
                }
            }
            if done || error != nil { connection.cancel() } else { read(connection, buffer) }
        }
    }

    private func answer(_ connection: NWConnection, line: String, body: Data) {
        let status = lock.withLock {
            received.append(Request(line: line, body: body))
            return statuses[min(received.count, statuses.count) - 1]
        }
        let reply = status < 300 ? #"{"ok":true}"# : #"{"error":"hotbar-drive"}"#
        let response = "HTTP/1.1 \(status) \(status < 300 ? "OK" : "Error")\r\nContent-Type: application/json\r\nContent-Length: \(reply.utf8.count)\r\nConnection: close\r\n\r\n\(reply)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
