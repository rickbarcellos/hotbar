import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fail("usage: Keys.swift generate|sign KEY") }
let path = arguments[2]

switch arguments[1] {
case "generate":
    guard !FileManager.default.fileExists(atPath: path) else { fail("refusing an existing key file") }
    let key = Curve25519.Signing.PrivateKey()
    guard FileManager.default.createFile(atPath: path, contents: key.rawRepresentation,
                                         attributes: [.posixPermissions: 0o600]) else { fail("key file") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    do {
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: URL(fileURLWithPath: path)))
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let signature = try key.signature(for: data)
        guard key.publicKey.isValidSignature(signature, for: data) else { fail("signature") }
        print(signature.base64EncodedString())
    } catch {
        fail("signing failed")
    }
default:
    fail("usage: Keys.swift generate|sign KEY")
}
