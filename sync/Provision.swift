// Run on the owner's Mac once. Only an account digest may be printed or sent to D1.
import Foundation
import CryptoKit
import Security

guard CommandLine.arguments.count == 2,
      CommandLine.arguments[1].range(of: #"^([a-z0-9-]+\.)+[a-z]+$"#, options: .regularExpression) != nil else { exit(1) }
let host = CommandLine.arguments[1]
let bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
let code = "animius1:\(host):\(bytes.base64EncodedString())"
let item: [CFString: Any] = [
    kSecClass: kSecClassGenericPassword, kSecAttrService: "com.kopang0730.Animius.library-sync",
    kSecAttrAccount: "owner", kSecAttrLabel: "Animius 跨端同步配对码",
    kSecAttrSynchronizable: false, kSecValueData: Data(code.utf8)
]
let status = SecItemAdd(item as CFDictionary, nil)
guard status == errSecSuccess else {
    FileHandle.standardError.write(Data("Could not add the pairing item (\(status)). Existing credentials are preserved.\n".utf8))
    exit(1)
}
func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
print(hex(Data(hex(Data("animius-auth-v1".utf8) + bytes).utf8)))
