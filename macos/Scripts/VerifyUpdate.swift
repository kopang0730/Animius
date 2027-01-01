import Foundation
import CryptoKit

let archive = try Data(contentsOf: URL(filePath: CommandLine.arguments[1]))
let signature = try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)
    .trimmingCharacters(in: .whitespacesAndNewlines)
guard let bytes = Data(base64Encoded: CommandLine.arguments[3]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes),
      let signed = Data(base64Encoded: signature), key.isValidSignature(signed, for: archive) else {
    FileHandle.standardError.write(Data("Release key does not match the app. Do not publish these files.\n".utf8))
    exit(1)
}
