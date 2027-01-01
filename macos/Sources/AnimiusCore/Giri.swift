import Foundation
import SwiftSoup

package enum Giri {
    private static let site = Provider.giri.site!

    static func search(_ query: String, _ page: Int, _ filter: BrowseFilter, _ session: URLSession) async throws -> Results {
        // The site's full-text search may require manual verification. Match each requested
        // page of the public Japanese catalog locally, with a separate link to the site.
        let pageToken = page == 1 ? "" : String(page)
        let path = "show/2---\(filter.genre)-----\(pageToken)---\(filter.year)/"
        let doc = try SwiftSoup.parse(await site.load(path, session))
        let pageItems = try site.cards(doc, ".public-list-box a.public-list-exp")
        guard try !pageItems.isEmpty || doc.select(".page-whole").first() != nil else { throw SourceError.invalidPage }
        let next = try doc.select(".page-btn a[href]").contains {
            try $0.attr("href").contains("-----\(page + 1)---")
        }
        let shows = pageItems.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
        return Results(shows: shows, more: next)
    }

    private struct Listing: Decodable {
        let flag: String, id: String, url: String
        let sid: Int, nid: Int, points: Int, trysee: Int
        var path: String { "/playGV\(id)-\(sid)-\(nid)/" }
    }

    static func stream(_ episode: Episode, _ session: URLSession) async throws -> URL {
        guard episode.id.range(of: "^" + site.episode + #"\z"#, options: .regularExpression) != nil else {
            throw SourceError.invalidURL
        }
        return try mediaURL(await site.load(episode.id, session), episode)
    }

    /// Read only the free episode listing. Its URL is a percent-encoded string wrapped in Base64.
    package static func mediaURL(_ html: String, _ episode: Episode) throws -> URL {
        let doc = try SwiftSoup.parse(html)
        for block in try doc.select(".player-box .player-left script:not([src])") {
            let data = block.data().trimmingCharacters(in: .whitespacesAndNewlines)
            guard data.hasPrefix("var player_"), let start = data.firstIndex(of: "{"), let end = data.lastIndex(of: "}"),
                  start < end, let listing = try? JSONDecoder().decode(Listing.self, from: Data(data[start...end].utf8)),
                  listing.flag == "play", listing.points == 0, listing.trysee == 0, listing.path == episode.id,
                  listing.url.count < 16384, let raw = Data(base64Encoded: listing.url),
                  let value = String(data: raw, encoding: .utf8)?.removingPercentEncoding,
                  let url = URL(string: value), url.scheme == "https", let host = url.host,
                  url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
                  !url.pathComponents.contains(".."),
                  (host == "akua.girigirilove.com" && url.pathExtension == "m3u8") ||
                  (["ana.girigirilove.com", "asuna.girigirilove.com"].contains(host) && url.pathExtension == "mp4")
            else { continue }
            return url
        }
        throw SourceError.noStream
    }
}
