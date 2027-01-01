import Foundation
import SwiftSoup

/// Fixed HTTPS origins. Never follow a provider redirect into a different site or run page scripts.
extension Site {
    func load(_ path: String, _ session: URLSession, query: [URLQueryItem] = []) async throws -> String {
        var url = origin.appending(path: path)
        if !query.isEmpty { url = url.appending(queryItems: query) }
        guard url.host == host, url.scheme == "https" else { throw SourceError.invalidURL }
        for attempt in 0...1 {
            let (data, response) = try await session.data(for: URLRequest(url: url), delegate: NoRedirect())
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.url?.host == host,
                  data.count <= 8_000_000 else { throw SourceError.invalidPage }
            if attempt == 0, [500, 502, 503, 504].contains(http.statusCode),
               http.value(forHTTPHeaderField: "Retry-After") == nil {
                try await Task.sleep(for: .milliseconds(750))
                continue
            }
            guard http.statusCode == 200 else { throw SourceError.server(http.statusCode) }
            guard http.mimeType == "text/html" else { throw SourceError.invalidPage }
            return String(decoding: data, as: UTF8.self)
        }
        throw SourceError.invalidPage
    }

    func poster(_ raw: String) -> URL? {
        guard !raw.isEmpty, let url = URL(string: raw, relativeTo: origin)?.absoluteURL,
              url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host, host == self.host || host == "img.sorani.net" || host == "bgmimg.anibt.net"
        else { return nil }
        return url
    }

    func cards(_ root: Element, _ selector: String) throws -> [Show] {
        var seen = Set<String>()
        return try root.select(selector).compactMap { a in
            let id = try a.attr("href"), name = try a.attr("title")
            guard valid(id), !name.isEmpty, seen.insert(id).inserted else { return nil }
            let image = try a.select("img").attr(provider == .giri ? "data-src" : "src")
            let note = try a.select(".public-list-prb, .badge-ep, .card-meta").map { try $0.text() }.joined(separator: " · ")
            return Show(id: id, title: name, poster: poster(image), subtitle: note)
        }
    }

    func home(_ session: URLSession) async throws -> Home {
        if provider == .sorani {
            let shows = try Sorani.list(await load("", session)).map(\.show)
            return Home(featured: Array(shows.prefix(5)), today: [], popular: [], updates: shows)
        }
        async let latest = search("", 1, .japan, session)
        let giri = provider == .giri
        let data = try await load(giri ? "show/2--hits---------/" : "anime/jp", session,
                                  query: giri ? [] : [URLQueryItem(name: "sort", value: "plays")])
        let popular = try cards(SwiftSoup.parse(data), giri ? "a.public-list-exp" : "article.anime-card a")
        let updates = try await latest.shows
        guard !popular.isEmpty || !updates.isEmpty else { throw SourceError.invalidPage }
        return Home(featured: Array(popular.prefix(5)), today: [], popular: popular, updates: updates)
    }

    func schedule(_ session: URLSession) async throws -> Schedule {
        var result = Schedule()
        switch provider {
        case .giri:
            let doc = try SwiftSoup.parse(await load("", session))
            for day in 1...7 {
                result.days[day % 7] = try cards(doc, "#week-module-\(day) a.public-list-exp")
            }
        case .animeX:
            let doc = try SwiftSoup.parse(await load("schedule", session))
            let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
            for row in try doc.select(".sched-day-card") {
                let label = try row.select(".sched-day-title").text()
                if let day = names.firstIndex(where: { label.hasPrefix($0) }) {
                    result.days[day] = try cards(row, "a.sched-item-thumb")
                }
            }
        case .sorani:
            for item in try Sorani.list(await load("anime/schedule", session)) {
                if let day = item.day, (1...7).contains(day) { result.days[day % 7].append(item.show) }
            }
        default: throw SourceError.invalidURL
        }
        guard result.days.contains(where: { !$0.isEmpty }) else { throw SourceError.invalidPage }
        return result
    }

    func search(_ text: String, _ page: Int, _ filter: BrowseFilter, _ session: URLSession) async throws -> Results {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count <= 160, (1...10000).contains(page), filter.valid,
              (filter.area.isEmpty || provider.areas.contains(filter.area)),
              (filter.genre.isEmpty || provider.genres.contains(filter.genre)) else { throw SourceError.invalidURL }
        switch provider {
        case .giri: return try await Giri.search(query, page, filter, session)
        case .animeX: return try await AnimeX.search(query, page, filter, session)
        case .sorani:
            guard page == 1 else { return Results(shows: [], more: false) }
            let list = try Sorani.list(await load("", session))
            return Results(shows: list.filter { $0.matches(query, filter) }.map(\.show), more: false)
        default: throw SourceError.invalidURL
        }
    }

    func details(_ show: Show, _ session: URLSession) async throws -> Details {
        guard valid(show.id) else { throw SourceError.invalidURL }
        return try parse(await load(show.id, session), show)
    }

    func parse(_ html: String, _ item: Show) throws -> Details {
        guard valid(item.id) else { throw SourceError.invalidURL }
        let doc = try SwiftSoup.parse(html)
        let title = try doc.select(provider == .giri ? ".vod-detail h3" : "h1").first()?.text() ?? ""
        guard !title.isEmpty else { throw SourceError.invalidPage }
        let tags: [String], summary: String, image: String
        let lists: [Elements]
        switch provider {
        case .giri:
            image = try doc.select(".detail-pic img").attr("data-src")
            summary = try doc.select("#height_limit").text()
            tags = try doc.select(".vod-detail .slide-info a[href^=/show/]").map { try $0.text() }
            lists = try doc.select(".anthology-list ul").map { try $0.select("li a[href]") }
        case .animeX:
            image = try doc.select("img.detail-poster").attr("src")
            summary = try doc.select(".detail-synopsis").text()
            tags = try doc.select(".detail-eyebrow-link, .detail-genre-chip").map { try $0.text() }
            lists = [try doc.select("a.ep-btn[href]")]
        case .sorani:
            image = try doc.select("meta[property=og:image]").attr("content")
            summary = try doc.select("meta[name=description]").attr("content")
            tags = []
            lists = [try doc.select("a[href*=/episode/]")]
        default: throw SourceError.invalidURL
        }
        var seen = Set<String>()
        let tracks = try lists.map { list in
            try list.compactMap { a -> Episode? in
                let id = try a.attr("href")
                guard valid(id, in: item.id), seen.insert(id).inserted else { return nil }
                let label = provider == .sorani ? "第" + String(id.split(separator: "/").last!) + "集" : try a.text()
                return Episode(id: id, name: label.isEmpty ? "第\(seen.count)集" : label)
            }
        }.filter { !$0.isEmpty }
        let fresh = Show(id: item.id, title: title, poster: poster(image) ?? item.poster, subtitle: item.subtitle, summary: summary)
        return Details(show: fresh, tags: tags.filter { !$0.isEmpty }, tracks: tracks)
    }
}

extension Catalog {
    package static func parseDetails(_ html: String, show: Show) throws -> Details {
        guard let site = show.source.site else { throw SourceError.invalidURL }
        return try site.parse(html, show)
    }
}
