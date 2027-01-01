import CryptoKit
import Foundation

package enum UpdateFailure: LocalizedError {
    case feed, download, signature, incompatible, readOnly, changed, launch, recovery(String)
    package var errorDescription: String? {
        switch self {
        case .feed: "无法读取 GitHub 正式版本列表，请稍后重试。"
        case .download: "更新包未下载完整，请稍后重新检查。"
        case .signature: "发布签名校验失败，已拒绝此更新。"
        case .incompatible: "应用标识、签名、版本或系统要求不符，已取消更新。"
        case .readOnly: "当前位置无法安装更新。请将 Animius 拖入可写的「应用程序」文件夹后，从那里打开。"
        case .changed: "磁盘上的应用已经变化，请退出并重新打开后再检查。"
        case .launch: "新版启动失败，已恢复原来的应用。"
        case .recovery(let path): "无法自动恢复，请保留当前窗口。原应用位于 \(path)"
        }
    }
}

package struct AppVersion: Comparable, Sendable {
    package let text: String
    private let fields: [Int]
    package init?(_ text: String) {
        let parts = text.components(separatedBy: ".")
        let fields = parts.compactMap(Int.init)
        guard fields.count == 3, fields.allSatisfy({ $0 >= 0 }),
              fields.map(String.init).joined(separator: ".") == text else { return nil }
        self.text = text
        self.fields = fields
    }
    package static func < (lhs: Self, rhs: Self) -> Bool { lhs.fields.lexicographicallyPrecedes(rhs.fields) }
}

package struct Release: Sendable {
    private struct Entry: Decodable {
        let tag_name: String
        let draft, prerelease: Bool
        let assets: [Asset]
        struct Asset: Decodable {
            let name: String
            let size: Int
            let state: String
        }
    }
    package static let endpoint = URL(string: "https://api.github.com/repos/kopang0730/Animius/releases?per_page=50")!
    private static let downloads = "https://github.com/kopang0730/Animius/releases/download"
    package let version: AppVersion
    package let url: URL
    let size: Int

    package static func latest(from data: Data, newerThan installed: AppVersion, arch: String) throws -> Release? {
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else { throw UpdateFailure.feed }
        var latest: Release?
        for entry in entries where !entry.draft && !entry.prerelease {
            let tag = entry.tag_name
            let number = ["macos-v", "v"].first { tag.hasPrefix($0) }.map { String(tag.dropFirst($0.count)) } ?? tag
            guard let version = AppVersion(number), version > (latest?.version ?? installed) else { continue }
            let name = "Animius-\(number)-\(arch).zip"
            let assets = entry.assets.filter { $0.state == "uploaded" }
            guard let zip = assets.first(where: { $0.name == name && (1...100_000_000).contains($0.size) }),
                  assets.contains(where: { $0.name == name + ".sig" && (1...512).contains($0.size) }),
                  let url = URL(string: "\(downloads)/\(tag)/\(name)") else { continue }
            latest = Release(version: version, url: url, size: zip.size)
        }
        return latest
    }

    package static func verify(_ data: Data, signature: Data, key: String) throws {
        let text = String(decoding: signature, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(base64Encoded: key), let sig = Data(base64Encoded: text),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              publicKey.isValidSignature(sig, for: data) else { throw UpdateFailure.signature }
    }
}

package struct UpdateDownload: Sendable {
    package let version: AppVersion
    package let archive: Data
    let signature: Data

    // The injected loader lets the integration check run without publishing a fake release.
    package typealias Loader = @Sendable (URL, Int) async throws -> Data

    package static func check(installed: AppVersion, key: String, cache: URL,
                              load: Loader = fetch) async throws -> UpdateDownload? {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let feed = try await load(Release.endpoint, 4_000_000)
        guard let next = try Release.latest(from: feed, newerThan: installed, arch: arch) else { return nil }
        let signature = try await load(next.url.appendingPathExtension("sig"), 512)
        let zip = cache.appending(path: "pending.zip")
        if let data = try? Data(contentsOf: zip), data.count == next.size,
           (try? Release.verify(data, signature: signature, key: key)) != nil {
            return UpdateDownload(version: next.version, archive: data, signature: signature)
        }
        let data = try await load(next.url, next.size)
        guard data.count == next.size else { throw UpdateFailure.download }
        try Release.verify(data, signature: signature, key: key)
        try Task.checkCancellation()
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? data.write(to: zip, options: .atomic)
        return UpdateDownload(version: next.version, archive: data, signature: signature)
    }

    package static func fetch(_ url: URL, limit: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 180
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Animius-Mac", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https",
              let host = http.url?.host, ["api.github.com", "github.com"].contains(host) || host.hasSuffix(".githubusercontent.com"),
              let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0, bytes <= limit
        else { throw url == Release.endpoint ? UpdateFailure.feed : UpdateFailure.download }
        return try Data(contentsOf: file)
    }
}
