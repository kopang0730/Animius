import Foundation
import CommonCrypto
import CryptoKit

// The same player response format used by Android's SilisiliSource and Util.kt.
// The payload is JSON metadata. Media playback itself is handled by AVFoundation.
enum PlayerResponse {
    private struct Response: Decodable { let url: String }
    static func stream(_ data: Data) throws -> URL {
        let payload = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let json: Data
        if payload.hasPrefix("{") {
            json = Data(payload.utf8)
        } else {
            guard payload.utf8.count > 9, payload.utf8.count < 512_000,
                  let bytes = Data(base64Encoded: String(payload.dropFirst(9))),
                  !bytes.isEmpty else { throw SourceError.noStream }
            // Legacy wire compatibility only, not an authentication check.
            let digest = Insecure.MD5.hash(data: Data(payload.utf8.prefix(9)))
            let hex = digest.map { String(format: "%02x", $0) }.joined().utf8
            let key = Array(hex.suffix(16)), iv = Array(hex.prefix(16))
            var decoded = [UInt8](repeating: 0, count: bytes.count + kCCBlockSizeAES128)
            let capacity = decoded.count
            var count = 0
            let result = bytes.withUnsafeBytes { input in
                CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding), key, key.count, iv, input.baseAddress,
                        input.count, &decoded, capacity, &count)
            }
            guard result == kCCSuccess else { throw SourceError.noStream }
            json = Data(decoded.prefix(count))
        }
        guard let address = try? JSONDecoder().decode(Response.self, from: json).url,
              let url = URL(string: address), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { throw SourceError.noStream }
        return url
    }
}
