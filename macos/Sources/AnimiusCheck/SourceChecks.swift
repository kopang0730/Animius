import Foundation
import AnimiusCore

@MainActor enum SourceChecks {
    static func offline(_ directory: URL) throws {
        let show = Show(id: "/GV91/", title: "星", poster: nil)
        let linked = Show.fromLink("https://bg.girigirilove.com/GV91/?campaign=1")
        try check(linked?.id == show.id && linked?.source == .giri &&
                  Show.fromLink("https://evil.example/GV91/") == nil &&
                  Show.fromLink("https://user@animex.wang/anime/1") == nil &&
                  Show.fromLink("https://www.sorani.net/anime/1") == nil, "new sources restrict incoming links to matching domains")
        let giri = try Catalog.parseDetails("""
        <div class="vod-detail"><h3>星</h3></div>
        <div class="anthology-list">
        <ul><li><a href="/playGV91-1-1/">01</a></li><li><a href="/playGV92-1-1/">02</a></li></ul>
        <ul><li><a href="/playGV91-2-1/">01</a></li><li><a href="//evil.example">01</a></li></ul></div>
        """, show: show)
        guard let first = giri.episodes.first else { throw Failure("GiriGiri fixture") }
        try check(giri.tracks.map(\.count) == [1, 1] && giri.playbackOrder(for: first).last?.id == "/playGV91-2-1/",
                  "GiriGiri only uses matching show and episode numbers")
        func listing(_ host: String, points: Int = 0, ext: String = "m3u8") -> String {
            let raw = "https%3A%2F%2F" + host + "%2Ftest%2Findex." + ext
            return """
            <div class="player-box"><div class="player-left"><script>var player_test={"flag":"play","id":"91","sid":1,"nid":1,"points":\(points),"trysee":0,"url":"\(Data(raw.utf8).base64EncodedString())"}</script></div></div>
            """
        }
        let cdn = "akua.girigirilove.com"
        try check(try Giri.mediaURL(listing(cdn), first).host == cdn &&
                  Giri.mediaURL(listing("ana.girigirilove.com", ext: "mp4"), first).pathExtension == "mp4" &&
                  (try? Giri.mediaURL(listing(cdn, points: 1), first)) == nil &&
                  (try? Giri.mediaURL(listing(cdn), giri.episodes[1])) == nil &&
                  (try? Giri.mediaURL(listing("untrusted.invalid"), first)) == nil, "GiriGiri free HLS, MP4 and host restrictions")
        let sora = Show(id: "/anime/mal/15", title: "月", poster: nil)
        let a = Show(id: "/anime/15", title: "月", poster: nil)
        let web = try Catalog.parseDetails("""
        <h1>月</h1><a href="/anime/mal/15/episode/01">播放</a><a href="/anime/mal/15/episode/01">第01集</a>
        <a href="/anime/mal/16/episode/02">02</a><a href="/anime/mal/15/episode/..">XX</a>
        """, show: sora)
        let encoded = "/anime/mal/15/episode/%E7%AC%AC01%E9%9B%86(%E6%9A%82%E7%B9%81)"
        let special = try Catalog.parseDetails("""
        <h1>月</h1><a href="\(encoded)">01</a><a href="/anime/mal/15/episode/%2F">invalid</a>
        """, show: sora)
        try check(special.episodes.count == 1 && special.episodes[0].name == "第01集(暂繁)" &&
                  special.originalURL(for: special.episodes[0])?.absoluteString == "https://www.sorani.net" + encoded,
                  "encoded Sorani episode label and stable path")
        let x = try Catalog.parseDetails("""
        <h1>月</h1><a class="ep-btn" href="/watch/abc_123">第1集</a>
        <a class="ep-btn" href="https://invalid.test/watch/abc">假地址</a>
        """, show: a)
        try check(web.episodes.count == 1 && x.episodes.count == 1 &&
                  web.originalURL(for: web.episodes[0])?.absoluteString == "https://www.sorani.net/anime/mal/15/episode/01" &&
                  x.originalURL(for: x.episodes[0])?.absoluteString == "https://animex.wang/watch/abc_123" &&
                  x.originalURL(for: first) == nil && giri.originalURL(for: first) == nil, "original-site episode links, dedup and scoping")
        let row = #"{id:15,title:"月",alias:"",categoryName:"TV番剧",cover:"https://img.sorani.net/test.jpg",area:"日本",tags:"奇幻,治愈",updateWeekday:7,year:"2024"}"#
        let list = try Sorani.list(row + row)
        try check(list.count == 1 && list[0].day == 7 && list[0].matches("月", .init(area: "日本", year: "2024", genre: "奇幻")) &&
                  !list[0].matches("", .init(area: "中国大陆")), "Sorani title, country, year, genre and weekday")
        let path = directory.appending(path: "local-sources")
        let library = Library(directory: path)
        for item in [show, a, sora] { library.toggleFavorite(item) }
        library.record(show, episode: first, position: 45, duration: 1200)
        library.record(a, episode: x.episodes[0], position: 101, duration: 1200)
        library.record(sora, episode: web.episodes[0], position: 102, duration: 1200)
        let peer = Library(directory: directory.appending(path: "existing-peer"))
        peer.toggleFavorite(Show(id: "/detail/2", title: "旧", poster: nil))
        try library.apply(peer.snapshot())
        let loaded = Library(directory: path)
        try check(try loaded.favorites.count == 4 && loaded.history.count == 3 &&
                  loaded.snapshot().partition(extended: false) == peer.snapshot(), "legacy partition unchanged")
        let added = try loaded.snapshot().partition(extended: true)
        try peer.apply(added)
        try check(peer.favorites.count == 4 && peer.entries[show.id]?.latest?.resume == 45 &&
                  peer.entries[a.id]?.latest?.resume == 101 && peer.entries[sora.id]?.latest?.resume == 102, "three added sites resume")
        loaded.clearHistory()
        for item in [show, a, sora] { loaded.toggleFavorite(item) }
        try peer.apply(loaded.snapshot().partition(extended: true))
        try check(peer.favorites.count == 1 && peer.history.isEmpty, "extended removals survive sync")
    }

    static func live() async throws {
        let catalog = Catalog()
        for source in [Provider.sili, .age] {
            let results = try await catalog.search("葬送的芙莉莲", filter: .japan, source: source)
            guard let hit = results.shows.first else { throw Failure(source.rawValue + " search") }
            let detail = try await catalog.details(hit)
            try check(hit.source == source && !detail.episodes.isEmpty, "\(source.rawValue) Japan search and details \(hit.title)")
        }
        for source in [Provider.giri, .animeX, .sorani] {
            print("Checking", source.rawValue)
            let home = try await catalog.home(source: source)
            let days = try await catalog.schedule(source).days
            try check(!home.updates.isEmpty && days.allSatisfy { !$0.isEmpty }, "\(source.rawValue) home \(home.updates.count), week \(days.map(\.count))")
            let criteria = source == .sorani ? BrowseFilter.japan : BrowseFilter(area: "日本", year: "2024", genre: "奇幻")
            let first = try await catalog.search("", filter: criteria, source: source)
            guard let show = first.shows.first, show.source == source else { throw Failure("\(source.rawValue) catalog") }
            if source != .sorani {
                let next = try await catalog.search("", page: 2, filter: criteria, source: source)
                try check(first.more && !next.shows.isEmpty && next.shows.first?.id != show.id,
                          "\(source.rawValue) 2024 Japan fantasy pages \(first.shows.count), \(next.shows.count)")
            }
            print("Search", source == .animeX ? "葬送的芙莉莲" : show.title)
            let search = try await catalog.search(source == .animeX ? "葬送的芙莉莲" : show.title,
                                                  filter: source == .animeX ? .japan : criteria, source: source)
            guard let found = search.shows.first else { throw Failure("\(source.rawValue) keyword") }
            print("Match", found.id, found.title)
            let details = try await catalog.details(found)
            try check(!details.episodes.isEmpty && details.show.poster != nil,
                      "\(source.rawValue) search, cover and details \(found.title) \(details.tracks.map(\.count))")
            if source.playsOnSite {
                try check(details.episodes.allSatisfy { details.originalURL(for: $0) != nil }, "\(source.rawValue) original episode links")
            }
        }
        let older = try await catalog.details(Show(id: "/GV25759/", title: "", poster: nil))
        guard let episode = older.episodes.first else { throw Failure("GiriGiri MP4 episode") }
        let mp4 = try await catalog.stream(episode)
        var head = URLRequest(url: mp4)
        head.httpMethod = "HEAD"
        let (_, info) = try await URLSession.shared.data(for: head)
        try check(info.mimeType == "video/mp4" && info.expectedContentLength > 0, "GiriGiri MP4 headers")
        for id in ["/GV27218/", "/GV27222/"] {
            let detail = try await catalog.details(Show(id: id, title: "", poster: nil))
            guard let ep = detail.episodes.first else { throw Failure("GiriGiri empty episodes") }
            let url = try await catalog.stream(ep)
            let (data, response) = try await URLSession.shared.data(from: url)
            let playlist = String(decoding: data, as: UTF8.self)
            try check(response.url?.host == url.host && playlist.hasPrefix("#EXTM3U") && playlist.contains("#EXTINF"),
                      "GiriGiri \(id) HLS manifest (no media segments)")
        }
    }
}
