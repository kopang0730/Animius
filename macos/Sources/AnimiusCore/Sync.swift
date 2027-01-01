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

    func validate() throws {
        guard version == 1 else { throw SyncError.corrupt }
        for (path, show) in items {
            let age = path.hasPrefix("/detail/")
            let pattern = age ? #"^/detail/[0-9]+$"# : #"^/voddetail/[a-zA-Z0-9_-]+/$"#
            guard path.count < 200, path.range(of: pattern, options: .regularExpression) != nil,
                  let id = path.split(separator: "/").last, min(show.star, show.unstar, show.cleared) >= 0,
                  show.title.count <= 1000, show.poster.count <= 4096 else { throw SyncError.corrupt }
            let prefix = age ? "/play/\(id)/" : "/vodplay/\(id)/"
            for (key, ep) in show.episodes {
                guard key.hasPrefix(prefix), key.count < 256,
                      String(key.dropFirst(prefix.count)).range(of: age ? #"^\d+/\d+$"# : #"^\d+/\d+/$"#, options: .regularExpression) != nil,
                      ep.at > 0, ep.name.count <= 512, (0...864_000_000).contains(ep.position),
                      (0...864_000_000).contains(ep.duration) else { throw SyncError.corrupt }
            }
        }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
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

    private func request(body: Data? = nil, matching tag: String? = nil) async throws -> (Data, String) {
        guard let url = URL(string: "https://\(host)/v1/library") else { throw SyncError.pairing }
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
        let (data, tag) = try await request()
        if tag == "\"0\"" && data.isEmpty { return }
        _ = try open(data)
    }

    package func exchange(_ local: SyncState) async throws -> SyncState {
        for _ in 0..<3 {
            let (data, tag) = try await request()
            let remote = try tag == "\"0\"" && data.isEmpty ? SyncState() : open(data)
            let combined = local.merging(remote)
            if combined == remote { return combined }
            try Task.checkCancellation()
            do {
                _ = try await request(body: seal(combined), matching: tag)
                return combined
            } catch SyncError.conflict { continue }
        }
        throw SyncError.conflict
    }
}
