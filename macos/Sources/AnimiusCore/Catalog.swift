import Foundation
import SwiftSoup

/// Only stable detail / episode paths enter the library. Stream URLs expire.
package struct Catalog: Sendable {
    static let origin = URL(string: "https://www.silisili.link")!
    let session: URLSession

    package init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    package static func path(_ value: String, episode: Bool) -> String? {
        let pattern = episode ? #"^/vodplay/[A-Za-z0-9_-]+/[0-9]+/[0-9]+/$"# : #"^/voddetail/[A-Za-z0-9_-]+/$"#
        guard let url = URL(string: value, relativeTo: origin)?.absoluteURL,
              url.host == origin.host, url.scheme == origin.scheme,
              url.port == nil, url.user == nil, url.password == nil else { return nil }
        var path = url.path
        if !path.hasSuffix("/") { path += "/" }
        guard path.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return path
    }

    package static func searchPath(_ query: String, page: Int, filter: BrowseFilter = .all) throws -> String {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard text.count <= 160, page > 0, filter.valid else { throw SourceError.invalidURL }
        func encode(_ part: String) throws -> String {
            guard let value = part.addingPercentEncoding(withAllowedCharacters: allowed) else { throw SourceError.invalidURL }
            return value
        }
        var path = try "/vodsearch\(encode(text))/"
        if !filter.area.isEmpty { path += try "area/\(encode(filter.area))/" }
        if !filter.genre.isEmpty { path += try "class/\(encode(filter.genre))/" }
        path += "page/\(page)/"
        if !filter.year.isEmpty { path += "year/\(filter.year)/" }
        return path
    }

    private func fetch(_ path: String, player: Bool = false) async throws -> Data {
        guard let url = URL(string: path, relativeTo: Self.origin)?.absoluteURL,
              url.host == Self.origin.host, url.scheme == "https" else { throw SourceError.invalidURL }
        var request = URLRequest(url: url)
        if player {
            request.timeoutInterval = 10
            request.httpMethod = "POST"
            request.httpBody = Data("player=sili".utf8)
            request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        } else {
            request.setValue("silisili=on;path=/;max-age=86400", forHTTPHeaderField: "Cookie")
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, response.url?.host == Self.origin.host,
              data.count <= 8_000_000 else { throw SourceError.invalidPage }
        guard (200...299).contains(http.statusCode) else { throw SourceError.server(http.statusCode) }
        return data
    }

    package func schedule(_ source: Provider) async throws -> Schedule {
        if let site = source.site { return try await site.schedule(session) }
        if source == .age { return try await AGE.schedule(session) }
        return try HTML.schedule(String(decoding: await fetch("/"), as: UTF8.self))
    }

    package func home(source: Provider = .sili) async throws -> Home {
        if let site = source.site { return try await site.home(session) }
        if source == .age { return try await AGE.home(session) }
        return try HTML.home(String(decoding: await fetch("/"), as: UTF8.self))
    }

    package func search(_ query: String, page: Int = 1, filter: BrowseFilter = .all, source: Provider = .sili) async throws -> Results {
        if let site = source.site { return try await site.search(query, page, filter, session) }
        if source == .age { return try await AGE.search(query, page: page, filter: filter, session: session) }
        let data = try await fetch(Self.searchPath(query, page: page, filter: filter))
        return try HTML.search(String(decoding: data, as: UTF8.self), page: page)
    }

    package func details(_ show: Show) async throws -> Details {
        if let site = show.source.site { return try await site.details(show, session) }
        if show.source == .age { return try await AGE.details(show, session) }
        guard let path = Self.path(show.id, episode: false) else { throw SourceError.invalidURL }
        return try HTML.details(String(decoding: await fetch(path), as: UTF8.self), show: show)
    }

    package func stream(_ episode: Episode) async throws -> URL {
        if episode.id.hasPrefix("/playGV") { return try await Giri.stream(episode, session) }
        if episode.id.hasPrefix("/play/") { return try await AGE.stream(episode, session) }
        guard let path = Self.path(episode.id, episode: true) else { throw SourceError.invalidURL }
        return try PlayerResponse.stream(await fetch(path, player: true))
    }
}

package enum HTML {
    private static func image(_ value: String) -> URL? {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.range(of: "url("), let end = text[start.upperBound...].firstIndex(of: ")") {
            text = String(text[start.upperBound..<end]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        }
        guard let part = text.split(separator: " ").first,
              var url = URLComponents(url: URL(string: String(part), relativeTo: Catalog.origin) ?? Catalog.origin,
                                      resolvingAgainstBaseURL: true),
              ["https","http"].contains(url.scheme), url.host != nil,
              url.user == nil, url.password == nil, url.path.count > 1 else { return nil }
        url.scheme = "https"
        return url.url
    }

    private static func card(_ href: String, _ title: String, _ poster: String,
                             _ note: String = "", _ description: String = "") -> Show? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let path = Catalog.path(href, episode: false), !name.isEmpty else { return nil }
        return Show(id: path, title: name, poster: image(poster), subtitle: note, summary: description)
    }

    private static func cards(_ document: Document, _ selector: String,
                              read: (Element) throws -> Show?) throws -> [Show] {
        var seen = Set<String>()
        return try document.select(selector).compactMap { element in
            guard let show = try read(element), seen.insert(show.id).inserted else { return nil }
            return show
        }
    }

    package static func schedule(_ html: String) throws -> Schedule {
        let document = try SwiftSoup.parse(html)
        let days = try document.select("div.week_item ul.tab-content").array()
        guard days.count >= 7 else { throw SourceError.invalidPage }
        var schedule = Schedule()
        for (n, day) in days.prefix(14).enumerated() {
            var seen = Set<String>()
            for row in try day.select("li.bangumi-item") {
                let anchor = try row.select("a.item-cover")
                let note = try row.select("p.num").text().replacingOccurrences(of: "\u{00a0}", with: " ")
                if let show = try card(anchor.attr("href"), anchor.attr("title"), row.select("span[style]").attr("style"), note),
                   seen.insert(show.id).inserted {
                    if n < 7 { schedule.days[n].append(show) }
                    else { schedule.china[n - 7].append(show) }
                }
            }
        }
        guard schedule.days.contains(where: { !$0.isEmpty }) else { throw SourceError.invalidPage }
        return schedule
    }

    package static func home(_ page: String) throws -> Home {
        let doc = try SwiftSoup.parse(page)
        let banners = try cards(doc, ".focus .swiper-slide") { el in
            let link = try el.select("a.block-fea")
            return try card(link.attr("href"), el.select(".swiper-slide-votitle").first()?.ownText() ?? "",
                            link.attr("style"), el.select("div").last()?.ownText() ?? "")
        }
        let today = try cards(doc, "div.index_slide_r > div.sliderlist > div.sliderli") { el in
            let section = try el.select(".list-footer").text().components(separatedBy: "，").first ?? ""
            return try card(el.select("a").attr("href"), el.select(".list-body").text(),
                            el.select("i.thumb").attr("style"), section)
        }
        let popular = try cards(doc, "div.list-box") { el in
            let parts = try el.select(".card-right-avatar-name").text().components(separatedBy: "|")
            return try card(el.select("a").attr("href"), parts.first ?? "",
                            el.select("img").attr("data-url"), parts.count > 1 ? parts.last! : "")
        }
        let updates = try cards(doc, "article.article") { el in
            try card(el.select(".entry-media > a").attr("href"), el.select("header a").first()?.ownText() ?? "",
                     el.select(".entry-media img").attr("src"), "", el.select(".entry-summary p").text())
        }
        guard !today.isEmpty || !popular.isEmpty || !updates.isEmpty else { throw SourceError.invalidPage }
        return Home(featured: banners, today: today, popular: popular, updates: updates)
    }

    package static func search(_ pageHTML: String, page: Int) throws -> Results {
        let doc = try SwiftSoup.parse(pageHTML)
        let shows = try cards(doc, "article.post-list") { el in
            let anchor = try el.select(".search-image a")
            let meta = try el.select(".entry-meta").text().components(separatedBy: "/").map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let note = meta.count >= 4 ? meta.suffix(2).reversed().joined(separator: " · ") : ""
            return try card(anchor.attr("href"), anchor.attr("title"), anchor.select("img").attr("srcset"),
                            note, el.select(".entry-summary p").text())
        }
        if shows.isEmpty, try doc.select("h3.page-title").isEmpty { throw SourceError.invalidPage }
        let more = try doc.select("ul.list-page a[href]").contains { try $0.attr("href").contains("/page/\(page+1)/") }
        return Results(shows: shows, more: !shows.isEmpty && more)
    }

    package static func details(_ page: String, show: Show) throws -> Details {
        let doc = try SwiftSoup.parse(page)
        var tracks = [[Episode]]()
        var seen = Set<String>()
        for group in try doc.select("div.play-pannel-list") {
            var episodes = [Episode]()
            for a in try group.select("li > a") {
                guard let id = try Catalog.path(a.attr("href"), episode: true),
                      id.split(separator: "/")[1] == show.id.split(separator: "/").dropFirst().first,
                      seen.insert(id).inserted else { continue }
                let name = try a.text()
                episodes.append(Episode(id: id, name: name.isEmpty ? "第 \(episodes.count + 1) 集" : name))
            }
            if !episodes.isEmpty { tracks.append(episodes) }
        }
        // Some lines repeat one grouped episode label across several links. Prefer a
        // fully labelled line and keep the original URL as the playback identity.
        if let preferred = tracks.firstIndex(where: { Set($0.map(\.name)).count == $0.count }), preferred != 0 {
            tracks.insert(tracks.remove(at: preferred), at: 0)
        }
        for i in tracks.indices {
            let counts = Dictionary(grouping: tracks[i], by: \.name)
            var used = [String: Int]()
            for j in tracks[i].indices {
                let ep = tracks[i][j]
                if counts[ep.name, default: []].count > 1 {
                    used[ep.name, default: 0] += 1
                    tracks[i][j] = Episode(id: ep.id, name: "\(ep.name) · \(used[ep.name, default: 1])")
                }
            }
        }
        let title = try doc.select("h1.entry-title").first()?.ownText() ?? ""
        guard !title.isEmpty || !tracks.isEmpty else { throw SourceError.invalidPage }
        let poster = try image(doc.select(".v_sd_l img").attr("src")) ?? show.poster
        var visited = Set<String>()
        let tags = try doc.select("p.data a[href]").filter { a in
            let path = try a.attr("href")
            return ["/vodsearch/class/", "/vodsearch/year/", "/vodsearch/area/"].contains { path.hasPrefix($0) }
        }.map { try $0.text() }.filter { !$0.isEmpty && visited.insert($0).inserted }
        let summary = try doc.select("div.v_cont").first()?.ownText() ?? ""
        let updated = Show(id: show.id, title: title.isEmpty ? show.title : title, poster: poster,
                           subtitle: show.subtitle, summary: summary.isEmpty ? show.summary : summary)
        return Details(show: updated, tags: tags, tracks: tracks)
    }
}
