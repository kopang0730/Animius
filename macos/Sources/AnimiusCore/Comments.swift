import Foundation

package struct Comment: Sendable {
    package let time: Double
    package let text: String
    package let rgb: UInt32

    package static func parse(_ xml: Data) throws -> [Comment] {
        guard xml.count <= 12_000_000, let string = String(data: xml, encoding: .utf8),
              !string.localizedCaseInsensitiveContains("<!DOCTYPE"), !string.localizedCaseInsensitiveContains("<!ENTITY")
        else { throw CommentError.unsupported }
        let parser = XMLParser(data: xml)
        let reader = Reader()
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), !reader.lines.isEmpty else { throw CommentError.empty }
        return reader.lines.sorted { $0.time < $1.time }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var lines = [Comment]()
        var attributes: [Substring] = []
        var text = ""
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributesDict: [String: String]) {
            guard name == "d", let raw = attributesDict["p"] else { return }
            attributes = raw.split(separator: ",", omittingEmptySubsequences: false)
            text = ""
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if !attributes.isEmpty && text.count < 150 { text += String(string.prefix(150)) }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
            guard name == "d" else { return }
            defer { attributes.removeAll(); text = "" }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            guard attributes.count >= 4, let t = Double(attributes[0]), t.isFinite, t >= 0, t < 86400,
                  let type = Int(attributes[1]), (1...6).contains(type), !value.isEmpty, lines.count < 40_000 else { return }
            lines.append(Comment(time: t, text: String(value.prefix(80)), rgb: UInt32(attributes[3]) ?? 0xFFFFFF))
        }
    }
}

package enum CommentError: LocalizedError {
    case unmatched, empty, unsupported
    package var errorDescription: String? {
        switch self {
        case .unmatched: "未匹配到这集的弹幕。可以输入 CID 或导入 XML。"
        case .empty: "没有可显示的弹幕。"
        case .unsupported: "请使用不超过 12 MB 的 B 站格式 UTF-8 弹幕 XML。"
        }
    }
}

/// The index is loaded only after opt-in. Title matching stays on this device.
/// Metadata attribution: bangumi-data, CC BY 4.0.
package actor CommentSource {
    package static let shared = CommentSource()
    private var index: [String: Set<Int>] = [:]
    private var seasons: [Int: [Int: Int]] = [:]
    private let session = URLSession(configuration: .ephemeral)

    private func fetch(_ url: String, limit: Int = 12_000_000) async throws -> Data {
        guard let target = URL(string: url), target.scheme == "https" else { throw CommentError.unmatched }
        let (data, response) = try await session.data(for: URLRequest(url: target, timeoutInterval: 25))
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.host == target.host,
              data.count <= limit else { throw CommentError.unmatched }
        return data
    }

    private static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private func mediaID(_ title: String) async throws -> Int {
        if index.isEmpty {
            let data = try await fetch("https://raw.githubusercontent.com/bangumi-data/bangumi-data/master/dist/data.json", limit: 24_000_000)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let shows = root["items"] as? [[String: Any]] else { throw CommentError.unmatched }
            for show in shows {
                guard let sites = show["sites"] as? [[String: Any]],
                      let site = sites.first(where: { $0["site"] as? String == "bilibili" }),
                      let value = site["id"] as? String, let id = Int(value) else { continue }
                let trans = show["titleTranslate"] as? [String: [String]] ?? [:]
                var names = trans["zh-Hans"] ?? []
                names += trans["zh-Hant"] ?? []
                if let original = show["title"] as? String { names.append(original) }
                for name in names where !name.isEmpty { index[Self.key(name), default: []].insert(id) }
            }
        }
        guard let ids = index[Self.key(title)], ids.count == 1, let id = ids.first else { throw CommentError.unmatched }
        return id
    }

    private func episodes(_ media: Int) async throws -> [Int: Int] {
        if let known = seasons[media] { return known }
        let data = try await fetch("https://api.bilibili.com/pgc/review/user?media_id=\(media)")
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any], let info = result["media"] as? [String: Any],
              let id = info["season_id"] as? Int else { throw CommentError.unmatched }
        let season = try await fetch("https://api.bilibili.com/pgc/view/web/season?season_id=\(id)")
        guard let object = try JSONSerialization.jsonObject(with: season) as? [String: Any],
              let payload = object["result"] as? [String: Any],
              let episodes = payload["episodes"] as? [[String: Any]] else { throw CommentError.unmatched }
        var resultIDs = [Int: Int]()
        for ep in episodes {
            guard let cid = ep["cid"] as? Int, cid > 0, let title = ep["title"] as? String, let n = Int(title) else { continue }
            resultIDs[n] = cid
        }
        seasons[media] = resultIDs
        return resultIDs
    }

    package func load(title: String, episode: String) async throws -> [Comment] {
        guard let match = episode.wholeMatch(of: /(?:第|EP)?\s*([0-9]+)\s*(?:集|话|話)?/),
              let n = Int(match.1) else { throw CommentError.unmatched }
        let id = try await mediaID(title)
        guard let cid = try await episodes(id)[n] else { throw CommentError.unmatched }
        return try await load(cid: cid)
    }

    package func load(cid: Int) async throws -> [Comment] {
        guard cid > 0 else { throw CommentError.unmatched }
        return try Comment.parse(await fetch("https://comment.bilibili.com/\(cid).xml"))
    }

    package func file(_ url: URL) throws -> [Comment] {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 12_000_000 else {
            throw CommentError.unsupported
        }
        return try Comment.parse(Data(contentsOf: url))
    }
}
