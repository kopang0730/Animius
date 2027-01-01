import Foundation
import SwiftSoup

enum AnimeX {
    static func search(_ query: String, _ page: Int, _ filter: BrowseFilter, _ session: URLSession) async throws -> Results {
        let site = Provider.animeX.site!
        let category = ["日本": "anime/jp", "中国大陆": "anime/cn", "欧美": "anime/west"][filter.area] ?? "anime"
        let genre = filter.genre == "爱情" ? "恋爱" : filter.genre
        var parameters = [URLQueryItem]()
        if query.isEmpty {
            if !genre.isEmpty { parameters.append(URLQueryItem(name: "genre", value: genre)) }
            if !filter.year.isEmpty { parameters.append(URLQueryItem(name: "year", value: filter.year)) }
        } else {
            parameters.append(URLQueryItem(name: "q", value: query))
        }
        if page > 1 { parameters.append(URLQueryItem(name: "page", value: String(page))) }
        let path = query.isEmpty ? category : "search"
        let doc = try SwiftSoup.parse(await site.load(path, session, query: parameters))
        guard try doc.title().contains("AnimeX") else { throw SourceError.invalidPage }
        var shows = try site.cards(doc, "article.anime-card a")
        let more = try doc.select("a.page-link").contains { a in
            try URLComponents(string: a.attr("href"))?.queryItems?.contains(URLQueryItem(name: "page", value: String(page + 1))) == true
        }
        if !query.isEmpty && filter != .all {
            // Search cards omit the country and show only two genres. Check the detail tags
            // in small, ordered batches so a Japan-only search never admits unknown regions.
            if !filter.year.isEmpty { shows = shows.filter { $0.subtitle.contains(filter.year) } }
            var filtered = [Show]()
            for start in stride(from: 0, to: shows.count, by: 4) {
                try Task.checkCancellation()
                let batch = shows.dropFirst(start).prefix(4)
                let ids = try await withThrowingTaskGroup(of: String?.self) { group in
                    for show in batch {
                        group.addTask {
                            let detail = try await site.details(show, session)
                            guard (filter.area.isEmpty || detail.tags.first == filter.area),
                                  (genre.isEmpty || detail.tags.contains(genre)) else { return nil }
                            return show.id
                        }
                    }
                    var matches = Set<String>()
                    for try await id in group { if let id { matches.insert(id) } }
                    return matches
                }
                filtered += batch.filter { ids.contains($0.id) }
            }
            shows = filtered
        }
        return Results(shows: shows, more: more)
    }
}
