import CryptoKit
import Foundation

package enum SyncError: Error, LocalizedError {
    case pairing, access, corrupt, size, conflict, unavailable
    package var errorDescription: String? {
        switch self {
        case .pairing: "配对码无效或钥匙串不可用。"
        case .access: "同步服务未授权此设备，请核对配对码。"
        case .corrupt: "资料库无法验证或读取，已保留原有数据。"
        case .size: "资料库超过同步容量，已保留本地记录。"
        case .conflict: "另一台设备刚更新了记录，稍后会自动重试。"
        case .unavailable: "暂时无法连接同步服务，恢复网络后会重试。"
        }
    }
}

package struct SyncPosition: Codable, Equatable, Sendable {
    package var name: String
    package var at: Int64
    package var position: Int64
    package var duration: Int64
}

package struct SyncShow: Codable, Equatable, Sendable {
    package var title = ""
    package var poster = ""
    package var star: Int64 = 0
    package var unstar: Int64 = 0
    package var cleared: Int64 = 0
    package var episodes: [String: SyncPosition] = [:]

    private var changed: Int64 { max(star, episodes.values.map(\.at).max() ?? 0) }

    func merged(_ other: Self) -> Self {
        let preferred = (changed, title, poster) >= (other.changed, other.title, other.poster) ? self : other
        var item = preferred
        item.unstar = max(unstar, other.unstar)
        item.cleared = max(cleared, other.cleared)
        item.star = max(star, other.star)
        if item.star <= item.unstar { item.star = 0 }
        item.episodes = episodes.merging(other.episodes) { a, b in
            var last = (a.at, a.position, a.duration, a.name) >= (b.at, b.position, b.duration, b.name) ? a : b
            if last.duration == 0 { last.duration = max(a.duration, b.duration) }
            return last
        }.filter { $0.value.at > item.cleared }
        if item.star == 0 && item.episodes.isEmpty { item.title = ""; item.poster = "" }
        return item
    }
}

package struct SyncState: Codable, Equatable, Sendable {
    package var version = 1
    package var items: [String: SyncShow] = [:]
    package init() {}
    package func merging(_ other: Self) -> Self {
        var result = self
        result.items.merge(other.items) { $0.merged($1) }
        return result
    }

    package func partition(extended: Bool) -> Self {
        var state = Self()
        state.items = items.filter { path, _ in
            let legacy = path.hasPrefix("/detail/") || path.hasPrefix("/voddetail/")
            return legacy != extended
        }
        return state
    }

    // Keep the original percent-encoded slug as the ID. Never treat a decoded slash as a segment.
    static let soraniSlug = #"[a-zA-Z0-9_%()-][a-zA-Z0-9_.%()-]*"#
    static func soraniLabel(_ key: String) -> String? {
        guard let raw = key.split(separator: "/").last, let label = String(raw).removingPercentEncoding,
              label.range(of: #"^[A-Za-z0-9_()（）一-鿿-][A-Za-z0-9_(). （）一-鿿-]*\z"#, options: .regularExpression) != nil else { return nil }
        return label.hasPrefix("第") ? label : "第\(label)集"
    }

    func validate() throws {
        guard version == 1 else { throw SyncError.corrupt }
        for (path, show) in items {
            func matches(_ pattern: String) -> Bool {
                path.range(of: "^" + pattern + "\\z", options: .regularExpression) != nil
            }
            guard path.count < 200, let id = path.split(separator: "/").last,
                  min(show.star, show.unstar, show.cleared) >= 0,
                  show.title.utf16.count <= 1000, show.poster.utf16.count <= 4096 else { throw SyncError.corrupt }
            let pattern: String
            if matches("/detail/[0-9]+") { pattern = "/play/\(id)/[0-9]+/[0-9]+" }
            else if matches("/voddetail/[a-zA-Z0-9_-]+/") { pattern = "/vodplay/\(id)/[0-9]+/[0-9]+/" }
            else if matches("/GV[0-9]+/") { pattern = "/play\(id)-[0-9]+-[0-9]+/" }
            else if matches("/anime/[0-9]+") { pattern = "/watch/[a-zA-Z0-9_-]+" }
            else if matches("/anime/mal/[0-9]+") { pattern = path + "/episode/" + Self.soraniSlug }
            else { throw SyncError.corrupt }
            for (key, ep) in show.episodes {
                guard key.count < 256, key.range(of: "^" + pattern + "\\z", options: .regularExpression) != nil,
                      !path.hasPrefix("/anime/mal/") || Self.soraniLabel(key) != nil,
                      ep.at > 0, ep.name.utf16.count <= 512, (0...864_000_000).contains(ep.position),
                      (0...864_000_000).contains(ep.duration) else { throw SyncError.corrupt }
            }
        }
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

package struct SyncAccount: Sendable {
    package let host: String
    private let secret: Data
    private let limit = 1_500_000
    package init(_ code: String) throws {
        let parts = code.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ":")
        guard parts.count == 3, parts[0] == "animius1", parts[1].count < 254,
              parts[1].range(of: #"^([a-z0-9-]+\.)+[a-z]+$"#, options: .regularExpression) != nil,
              let bytes = Data(base64Encoded: parts[2]), bytes.count == 32 else { throw SyncError.pairing }
        host = parts[1]
        secret = bytes
    }
    package var code: String { "animius1:\(host):\(secret.base64EncodedString())" }
    private var token: String {
        SHA256.hash(data: Data("animius-auth-v1".utf8) + secret).map { String(format: "%02x", $0) }.joined()
    }
    package var accountID: String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    package func seal(_ state: SyncState) throws -> Data {
        try state.validate()
        let data = try JSONEncoder().encode(state)
        guard data.count + 28 <= limit else { throw SyncError.size }
        return try AES.GCM.seal(data, using: SymmetricKey(data: secret)).combined!
    }
    package func open(_ data: Data) throws -> SyncState {
        do {
            let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: secret))
            let state = try JSONDecoder().decode(SyncState.self, from: bytes)
            try state.validate()
            return state
        } catch { throw SyncError.corrupt }
    }

    private func request(extended: Bool, body: Data? = nil, matching tag: String? = nil) async throws -> (Data, String) {
        guard let url = URL(string: "https://\(host)/v1/\(extended ? "extended" : "library")") else { throw SyncError.pairing }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body, let tag {
            request.httpMethod = "PUT"
            request.setValue(tag, forHTTPHeaderField: "If-Match")
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (file, raw) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let response = raw as? HTTPURLResponse else { throw SyncError.unavailable }
        switch response.statusCode {
        case 401, 403: throw SyncError.access
        case 412: throw SyncError.conflict
        case 413: throw SyncError.size
        default: break
        }
        guard response.statusCode == (body == nil ? 200 : 204),
              let rev = response.value(forHTTPHeaderField: "ETag"),
              rev.range(of: "^\"[0-9]{1,15}\"$", options: .regularExpression) != nil else { throw SyncError.unavailable }
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= limit else { throw SyncError.size }
        return (try Data(contentsOf: file), rev)
    }

    // Validate only the remote library. Importing a code must never send a local snapshot.
    package func verifyPairing() async throws {
        let (data, tag) = try await request(extended: false)
        if tag == "\"0\"" && data.isEmpty { return }
        let state = try open(data)
        guard state == state.partition(extended: false) else { throw SyncError.corrupt }
    }

    package func exchange(_ state: SyncState, extended: Bool) async throws -> SyncState {
        try state.validate()
        let local = state.partition(extended: extended)
        for _ in 0..<3 {
            let (data, tag) = try await request(extended: extended)
            let remote = try tag == "\"0\"" && data.isEmpty ? SyncState() : open(data)
            guard remote == remote.partition(extended: extended) else { throw SyncError.corrupt }
            let combined = local.merging(remote)
            if combined == remote { return combined }
            try Task.checkCancellation()
            do {
                _ = try await request(extended: extended, body: seal(combined), matching: tag)
                return combined
            } catch SyncError.conflict { continue }
        }
        throw SyncError.conflict
    }
}
