import CryptoKit
import Foundation

guard CommandLine.arguments.count == 3,
    let key = Data(base64Encoded: CommandLine.arguments[1]),
    let signature = Data(base64Encoded: CommandLine.arguments[2]),
    let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
    verifier.isValidSignature(signature, for: FileHandle.standardInput.readDataToEndOfFile())
else { exit(1) }
