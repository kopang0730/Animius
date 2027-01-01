import Foundation
import SwiftSoup

package enum Provider: String, CaseIterable, Sendable {
    case sili = "Silisili"
    case age = "AGE 动漫"
}

extension Show {
    package var source: Provider { id.hasPrefix("/detail/") ? .age : .sili }
}

package struct Schedule: Sendable {
    // Both websites use Sunday as index zero.
    package var days = Array(repeating: [Show](), count: 7)
    package var china = Array(repeating: [Show](), count: 7)
}

enum AGE {
    private static let origin = URL(string: "https://www.agedm.io")!

    private static func load(_ url: URL, _ session: URLSession, embedded: Bool = false) async throws -> String {
        let allowed = embedded ? ["m3u8.wuzhoupai.com", "yyds.wuzhoupai.com"] : ["www.agedm.io"]
        guard url.scheme == "https", allowed.contains(url.host ?? ""), url.user == nil, url.password == nil,
              url.port == nil || (embedded && url.port == 8443) else { throw SourceError.invalidURL }
        var request = URLRequest(url: url, timeoutInterval: 15)
        if embedded { request.setValue(origin.absoluteString + "/", forHTTPHeaderField: "Referer") }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", allowed.contains(http.url?.host ?? ""),
              data.count <= 5_000_000 else { throw SourceError.invalidPage }
        return String(decoding: data, as: UTF8.self)
    }

    private static func link(_ value: String, episode: Bool = false) -> URL? {
        let regex = episode ? #"^/play/[0-9]+/[0-9]+/[0-9]+$"# : #"^/detail/[0-9]+$"#
        guard let url = URL(string: value, relativeTo: origin)?.absoluteURL, url.host == origin.host,
              url.path.range(of: regex, options: .regularExpression) != nil else { return nil }
        return URL(string: url.path, relativeTo: origin)?.absoluteURL
    }

    private static func show(_ el: Element, note: String = "") throws -> Show? {
        guard let anchor = try el.select("a[href*=/detail/]").first(),
              let url = try link(anchor.attr("href")) else { return nil }
        let label = try anchor.attr("title")
        let title = try label.isEmpty ? anchor.text() : label
        guard !title.isEmpty else { return nil }
        let raw = try el.select("img").attr("data-original")
        let image = URL(string: raw)
        return Show(id: url.path, title: title, poster: image?.scheme == "https" ? image : nil, subtitle: note)
    }

    static func home(_ session: URLSession) async throws -> Home {
        let doc = try SwiftSoup.parse(await load(origin, session))
        let recent = try doc.select(".recent_update .video_item").compactMap { try show($0) }
        let popular = try doc.select(".recommend_list .video_item").compactMap { try show($0) }
        guard !recent.isEmpty || !popular.isEmpty else { throw SourceError.invalidPage }
        return Home(featured: Array(popular.prefix(5)), today: [], popular: popular, updates: recent)
    }

    static func schedule(_ session: URLSession) async throws -> Schedule {
        let doc = try SwiftSoup.parse(await load(origin, session))
        var schedule = Schedule()
        for day in 0...6 {
            var seen = Set<String>()
            schedule.days[day] = try doc.select("#week-\(day)-pane li").compactMap { row in
                guard let item = try show(row, note: row.select(".title_sub").text()),
                      seen.insert(item.id).inserted else { return nil }
                return item
            }
        }
        guard schedule.days.contains(where: { !$0.isEmpty }) else { throw SourceError.invalidPage }
        return schedule
    }

    static func search(_ input: String, page: Int, filter: BrowseFilter, session: URLSession) async throws -> Results {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard page > 0, filter.valid, query.count <= 160 else { throw SourceError.invalidURL }
        let year = filter.year.isEmpty ? "all" : filter.year
        let area = ["中国大陆": "中国", "": "all"][filter.area] ?? filter.area
        let type = ["TV", "剧场版"].contains(filter.genre) ? filter.genre : "all"
        let genre = filter.genre.isEmpty || type != "all" ? "all" : filter.genre
        let url: URL
        if query.isEmpty {
            url = origin.appending(path: "catalog/\(type)-\(year)-all-\(genre)-all-time-\(page)-\(area)-all-all")
        } else {
            url = origin.appending(path: "search").appending(queryItems: [
                URLQueryItem(name: "query", value: query), URLQueryItem(name: "page", value: String(page))
            ])
        }
        let doc = try SwiftSoup.parse(await load(url, session))
        guard try doc.title().contains("AGE动漫"), !(try doc.title().contains("丢失")) else { throw SourceError.invalidPage }
        var hits = [Show]()
        var known = Set<String>()
        for el in try doc.select(".cata_video_item") {
            let info = try el.select(".video_detail_info").map { $0.ownText() }
            let date = info.first { $0.range(of: #"^[12][0-9]{3}-"#, options: .regularExpression) != nil }
            let stamp = date.map { String($0.prefix(4)) } ?? ""
            let status = try el.select(".video_play_status").text()
            if !filter.year.isEmpty, !stamp.isEmpty, filter.year != stamp { continue }
            if !query.isEmpty, !filter.genre.isEmpty, !info.contains(where: { $0.contains(filter.genre) }) { continue }
            let note = [stamp, status].filter { !$0.isEmpty }.joined(separator: " · ")
            if let item = try show(el, note: note), known.insert(item.id).inserted { hits.append(item) }
        }
        if !query.isEmpty && !filter.area.isEmpty {
            // AGE omits the region on search cards. Look it up in small batches, preserving site order.
            var matches = [Show]()
            for start in stride(from: 0, to: hits.count, by: 4) {
                let batch = Array(hits.dropFirst(start).prefix(4))
                let accepted = try await withThrowingTaskGroup(of: String?.self) { group in
                    for item in batch {
                        group.addTask {
                            let details = try await details(item, session)
                            return details.tags.first == area ? item.id : nil
                        }
                    }
                    var ids = Set<String>()
                    for try await id in group { if let id { ids.insert(id) } }
                    return ids
                }
                matches += batch.filter { accepted.contains($0.id) }
            }
            hits = matches
        }
        let more = try doc.select(".common_pagination a[href]").contains { a in
            let href = try a.attr("href")
            return query.isEmpty ? (href.contains("-time-\(page + 1)-") || href.hasSuffix("-time-\(page + 1)"))
                : href.hasSuffix("page=\(page + 1)")
        }
        return Results(shows: hits, more: more)
    }

    static func details(_ show: Show, _ session: URLSession) async throws -> Details {
        guard let url = link(show.id) else { throw SourceError.invalidURL }
        let doc = try SwiftSoup.parse(await load(url, session))
        let title = try doc.select("h2.video_detail_title").text()
        guard !title.isEmpty else { throw SourceError.invalidPage }
        let meta = try doc.select(".detail_imform_list li .detail_imform_value").map { try $0.text() }
        let tags = [0, 1, 6, 8].compactMap { meta.indices.contains($0) ? meta[$0] : nil }
        let raw = try doc.select(".video_detail_cover img").attr("data-original")
        let cover = URL(string: raw)
        let fresh = Show(id: show.id, title: title, poster: cover?.scheme == "https" ? cover : show.poster,
                         subtitle: show.subtitle, summary: try doc.select(".video_detail_desc").text())
        var tracks = [[Episode]]()
        var seen = Set<String>()
        for line in try doc.select(".video_detail_playlist_wrapper .tab-pane") {
            // Only list providers offering standard HLS links to native clients.
            guard try line.attr("id").hasSuffix("m3u8") else { continue }
            let episodes = try line.select("a[href]").compactMap { a -> Episode? in
                guard let ep = try link(a.attr("href"), episode: true),
                      ep.path.hasPrefix("/play/\(url.lastPathComponent)/"), seen.insert(ep.path).inserted else { return nil }
                return Episode(id: ep.path, name: try a.text())
            }
            if !episodes.isEmpty { tracks.append(episodes) }
        }
        return Details(show: fresh, tags: tags, tracks: tracks)
    }

    static func stream(_ episode: Episode, _ session: URLSession) async throws -> URL {
        guard let url = link(episode.id, episode: true) else { throw SourceError.invalidURL }
        let doc = try SwiftSoup.parse(await load(url, session))
        guard let iframe = try URL(string: doc.select("iframe#iframeForVideo").attr("src")) else { throw SourceError.noStream }
        let html = try await load(iframe, session, embedded: true)
        guard let match = html.firstMatch(of: /var\s+Vurl\s*=\s*"(https:\/\/[^"]+)"/),
              let stream = URL(string: String(match.1)), stream.scheme == "https", stream.host != nil,
              stream.user == nil, stream.password == nil, ["mp4", "m3u8"].contains(stream.pathExtension.lowercased())
        else { throw SourceError.noStream }
        return stream
    }
}
