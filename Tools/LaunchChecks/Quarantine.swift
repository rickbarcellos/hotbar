import CoreServices
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4, let download = URL(string: arguments[2]), let referrer = URL(string: arguments[3]) else {
    FileHandle.standardError.write(Data("usage: Quarantine <file> <download-url> <referrer-url>\n".utf8))
    exit(64)
}
var file = URL(fileURLWithPath: arguments[1])
var values = URLResourceValues()
values.quarantineProperties = [
    kLSQuarantineAgentNameKey as String: "Safari",
    kLSQuarantineAgentBundleIdentifierKey as String: "com.apple.Safari",
    kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
    kLSQuarantineDataURLKey as String: download,
    kLSQuarantineOriginURLKey as String: referrer,
]
do {
    try file.setResourceValues(values)
    let stored = try URL(fileURLWithPath: arguments[1]).resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties ?? [:]
    for key in stored.keys.sorted() {
        print(key, stored[key].map { "\($0)" } ?? "-")
    }
} catch {
    FileHandle.standardError.write(Data("quarantine failed: \(error)\n".utf8))
    exit(1)
}
