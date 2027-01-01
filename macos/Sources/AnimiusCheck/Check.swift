import Foundation
import AnimiusCore
import AVFoundation

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func check(_ value: Bool, _ name: String) throws {
    guard value else { throw Failure(name) }
    print("PASS", name)
}

/// A command-line check also works with Command Line Tools installations lacking XCTest.
@main @MainActor struct Check {
    static func main() async {
        let directory = URL.temporaryDirectory.appending(path: "AnimiusCheck-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            try offline(directory)
            try UpdateChecks.offline()
            try SyncChecks.offline(directory)
            try SourceChecks.offline(directory)
            if CommandLine.arguments.contains("--check-sources") { try await SourceChecks.live() }
            if CommandLine.arguments.contains("--test-keychain") { try SyncChecks.keychain() }
            if let i = CommandLine.arguments.firstIndex(of: "--sync-peer"), CommandLine.arguments.count > i + 1 {
                try await SyncChecks.peer(CommandLine.arguments[i + 1], directory: directory)
            }
            if CommandLine.arguments.contains("--github") { try await UpdateChecks.github() }
            if let i = CommandLine.arguments.firstIndex(of: "--prepare-update-test"), CommandLine.arguments.count > i + 2 {
                try await UpdateChecks.exercise(app: URL(filePath: CommandLine.arguments[i+1]),
                                                directory: URL(filePath: CommandLine.arguments[i+2]))
            }
            if let i = CommandLine.arguments.firstIndex(of: "--download-test"), CommandLine.arguments.count > i + 1,
               let port = UInt16(CommandLine.arguments[i + 1]) { try await downloads(directory, port: port) }
            if CommandLine.arguments.contains("--comments") {
                let lines = try await CommentSource.shared.load(title: "葬送的芙莉莲", episode: "第01集")
                try check(lines.count > 1 && lines.first!.time <= lines.last!.time, "online episode comments \(lines.count)")
            }
            if CommandLine.arguments.contains("--providers") { try await providers(directory) }
            if CommandLine.arguments.contains("--filters") { try await filters(directory) }
            if CommandLine.arguments.contains("--live") {
                try await live(directory)
            }
        } catch {
            print("FAIL", error.localizedDescription)
            exit(1)
        }
    }

    static func offline(_ directory: URL) throws {
        let xml = Data(#"<i><d p="12,1,25,16777215">第二条</d><d p="nan,1,25,0">跳过</d><d p="0,1,25,0">第一条</d></i>"#.utf8)
        let comments = try Comment.parse(xml)
        try check(comments.count == 2 && comments.first?.text == "第一条" && comments.last?.time == 12, "import and order XML comments")
        let raw = """
        <article class="post-list"><div class="search-image"><a href="/voddetail/AA1/" title="星 与 海">
        <img srcset="//example.org/cover.jpg 1x"></a></div></article>
        """
        let search = try HTML.search(raw + raw + "<ul class=list-page><a href='/vodsearchX/page/2/'>2</a></ul>", page: 1)
        try check(search.shows.count == 1 && search.more && search.shows.first?.poster?.scheme == "https", "dedup, cover and paging")
        let criteria = BrowseFilter(area: "日本", year: "2023", genre: "奇幻")
        try check(try Catalog.searchPath("", page: 1) == "/vodsearch/page/1/" &&
            Catalog.searchPath(" 芙莉莲 ", page: 2, filter: criteria).removingPercentEncoding ==
            "/vodsearch芙莉莲/area/日本/class/奇幻/page/2/year/2023/", "browse + scoped search path")
        let links = "<ul class=list-page><a href='/vodsearch/page/2/year/2023/'>2</a></ul>"
        try check(try HTML.search(raw + links, page: 1).more &&
                  !HTML.search(raw + links.replacingOccurrences(of: "2/year", with: "20/year"), page: 1).more,
                  "pagination with trailing year and exact page boundary")
        let suite = "AnimiusCheck." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        try check(BrowseFilter.load(from: store) == .japan, "default Japan")
        criteria.save(to: store)
        try check(BrowseFilter.load(from: store) == criteria &&
                  (try? Catalog.searchPath("", page: 1, filter: BrowseFilter(area: "/bad"))) == nil,
                  "remember filters and reject invalid components")
        let valid = try Catalog.searchPath(" 星 与 海 / 夏?# ", page: 2)
        try check(valid.contains("%20") && valid.contains("%2F") && valid.hasSuffix("%3F%23/page/2/"), "encode query as a single path component")
        try check(Catalog.path("https://other.example/vodplay/a/1/1/", episode: true) == nil &&
                  Catalog.path("/voddetail/AA1/", episode: true) == nil, "reject off-site and invalid episode links")
        let empty = try HTML.search("<h3 class='page-title'>无结果</h3>", page: 1)
        try check(empty.shows.isEmpty && (try? HTML.search("<html>error</html>", page: 1)) == nil, "empty results vs. bad page")
        let details = try HTML.details("""
        <h1 class="entry-title">星 与 海 <div>评分</div></h1>
        <div class="play-pannel-list"><li><a href="/vodplay/AA1/1/1/">第1集</a></li>
        <li><a href="/vodplay/wrong/1/2/">错集</a></li></div>
        <div class="play-pannel-list"><li><a href="/vodplay/AA1/2/1/">第1集</a></li></div>
        """, show: search.shows[0])
        try check(details.show.title == "星 与 海" && details.tracks.count == 2 && details.episodes.count == 2, "full title and separate tracks")
        let repeated = try HTML.details("""
        <div class="play-pannel-list"><li><a href="/vodplay/AA1/1/1/">第1-2集</a></li>
        <li><a href="/vodplay/AA1/1/2/">第1-2集</a></li></div>
        <div class="play-pannel-list"><li><a href="/vodplay/AA1/2/1/">第1集</a></li>
        <li><a href="/vodplay/AA1/2/2/">第2集</a></li></div>
        """, show: search.shows[0])
        try check(repeated.tracks.first?.first?.name == "第1集" &&
                  Set(repeated.episodes.map(\.name)).count == 4, "prefer unambiguous episode labels")
        try check(details.playbackOrder(for: details.episodes[0]) == details.episodes &&
                  repeated.playbackOrder(for: repeated.episodes[0]).allSatisfy { $0 == repeated.episodes[0] },
                  "only use another line for the exact same episode")
        let db = Library(directory: directory), show = details.show, ep = details.episodes
        db.toggleFavorite(show)
        db.record(show, episode: ep[0], position: 42, duration: 160)
        db.record(show, episode: ep[1], position: 159, duration: 160)
        let restored = Library(directory: directory)
        try check(restored.favorites.count == 1 && restored.history.count == 1 && restored.entries[show.id]?.progress[ep[0].id]?.resume == 42
                  && restored.entries[show.id]?.progress[ep[1].id]?.resume == 0, "persist favorites and per-episode progress, restart completed episode")
        restored.clearHistory()
        try check(restored.history.isEmpty && Library(directory: directory).favorites.count == 1, "clear history keeps favorites")
        restored.toggleFavorite(show)
        try check(Library(directory: directory).entries.isEmpty && restored.errorMessage == nil, "unfavorite after clearing")
        let corrupted = directory.appending(path: "library-v1.json")
        let garbage = Data("broken json".utf8)
        try garbage.write(to: corrupted)
        let protected = Library(directory: directory)
        protected.toggleFavorite(show)
        try check(try Data(contentsOf: corrupted) == garbage && protected.errorMessage != nil, "preserve unreadable library")
    }

    static func downloads(_ root: URL, port: UInt16) async throws {
        let sample = try HTML.search("""
          <article class="post-list"><div class="search-image"><a href="/voddetail/Check/" title="下载测试"></a></div></article>
          """, page: 1).shows[0]
        let data = try HTML.details("""
          <div class="play-pannel-list"><li><a href="/vodplay/Check/1/1/">MP4</a></li>
          <li><a href="/vodplay/Check/1/2/">HLS</a></li></div>
          """, show: sample)
        let path = root.appending(path: "downloads")
        let queue = Downloads(directory: path) { ep in
            URL(string: "http://127.0.0.1:\(port)/" + (ep.name == "MP4" ? "bars.mp4" : "index.m3u8"))!
        }
        for ep in data.episodes { queue.enqueue(sample, ep); queue.enqueue(sample, ep) }
        let deadline = ContinuousClock.now + .seconds(65)
        while queue.current != nil && .now < deadline { try await Task.sleep(for: .milliseconds(150)) }
        try check(queue.items.count == 2, "download queue deduplicates")
        for item in queue.items { print("DOWNLOAD", item.episode.name, item.file?.pathExtension ?? "none", item.fraction, item.error ?? "") }
        let reopened = Downloads(directory: path) { _ in throw Failure("no network expected") }
        for ep in data.episodes {
            guard let file = reopened.local(ep) else { throw Failure("no saved \(ep.name)") }
            defer { try? FileManager.default.removeItem(at: file) }
            let session = Playback(library: Library(directory: root.appending(path: "file-db")), resolve: { _ in file })
            session.player.isMuted = true
            session.open(data, ep)
            defer { session.stop() }
            try await frame(session, after: 0.5)
            try check(session.player.currentItem != nil, "\(ep.name) offline playback")
        }
    }

    static func providers(_ root: URL) async throws {
        let catalog = Catalog()
        for source in Provider.allCases {
            let schedule = try await catalog.schedule(source)
            try check(schedule.days.allSatisfy { !$0.isEmpty }, "\(source.rawValue) 7 days \(schedule.days.map(\.count))")
            if source == .sili { try check(schedule.china.count == 7 && !schedule.china[0].isEmpty, "CN schedule") }
        }
        let home = try await catalog.home(source: .age)
        try check(!home.popular.isEmpty && !home.updates.isEmpty, "AGE homepage")
        let page = try await catalog.search("", filter: .japan, source: .age)
        let more = try await catalog.search("", page: 2, filter: .japan, source: .age)
        try check(page.more && page.shows.count > 0 && more.shows.first?.id != page.shows.first?.id, "AGE Japan pagination")
        let search = try await catalog.search("葬送的芙莉莲", filter: BrowseFilter(area: "日本", year: "2023", genre: "奇幻"), source: .age)
        guard let show = search.shows.first(where: { $0.title == "葬送的芙莉莲" }) else { throw Failure("AGE filtered search") }
        let details = try await catalog.details(show)
        print("AGE", details.show.title, details.tags, details.tracks.map(\.count))
        guard let episode = details.episodes.first else { throw Failure("AGE empty episodes") }
        let session = Playback(library: Library(directory: root.appending(path: "age")), resolve: catalog.stream)
        session.player.isMuted = true
        session.open(details, episode)
        defer { session.stop() }
        try await frame(session, after: 0.6)
    }

    static func filters(_ root: URL) async throws {
        let catalog = Catalog()
        let criteria = BrowseFilter(area: "日本", year: "2023", genre: "奇幻")
        let first = try await catalog.search("", filter: criteria)
        let next = try await catalog.search("", page: 2, filter: criteria)
        let all = first.shows + next.shows
        try check(first.more && !next.shows.isEmpty && Set(all.map(\.id)).count == all.count &&
                  all.allSatisfy { $0.subtitle.contains("2023") }, "Japan + 2023 + fantasy \(all.count) distinct results on two pages")
        let older = try await catalog.search("", filter: BrowseFilter(area: "日本", year: "1995"))
        try check(!older.shows.isEmpty && older.shows.allSatisfy { $0.subtitle.contains("1995") }, "1995 back catalog")
        let excluded = try await catalog.search("完美世界", filter: .japan)
        let unrestricted = try await catalog.search("完美世界")
        try check(excluded.shows.isEmpty && !unrestricted.shows.isEmpty, "Japan filter excludes non-matching title")
        let titles = try await catalog.search("葬送的芙莉莲", filter: criteria)
        guard let hit = titles.shows.first(where: { $0.title == "葬送的芙莉莲" && $0.subtitle.contains("2023") })
        else { throw Failure("no match for filtered keyword") }
        let details = try await catalog.details(hit)
        guard let episode = details.episodes.first else { throw Failure("no filtered episodes") }
        print("FILTER", hit.title, hit.subtitle, details.tags)
        let session = Playback(library: Library(directory: root.appending(path: "filtered")), resolve: catalog.stream)
        session.player.isMuted = true
        defer { session.stop() }
        session.open(details, episode)
        try await frame(session, after: 0.6)
        session.player.defaultRate = 1.5
        session.player.rate = 1.5
        try await frame(session, after: 1.6)
        try check(session.player.rate == 1.5, "filtered playback at 1.5x")
    }

    static func live(_ root: URL) async throws {
        let catalog = Catalog()
        let home = try await catalog.home()
        try check(!home.today.isEmpty && !home.updates.isEmpty,
                  "home \(home.featured.count) featured / \(home.today.count) today / \(home.popular.count) popular / \(home.updates.count) updates")
        let page1 = try await catalog.search("猫")
        let page2 = try await catalog.search("猫", page: 2)
        try check(page1.more && !page2.shows.isEmpty && page1.shows.first != page2.shows.first, "live paging")
        let queries = CommandLine.arguments.dropFirst(2).filter { !$0.hasPrefix("--") }
        for query in queries.isEmpty ? ["来自深渊 马璐璐库的日常", "完美世界"] : queries {
            let titles = try await catalog.search(query)
            guard let hit = titles.shows.first(where: { $0.title == query }) ?? titles.shows.first(where: { $0.title.contains(query) }) else {
                throw Failure("no match for \(query)")
            }
            let details = try await catalog.details(hit)
            guard let first = details.episodes.first else { throw Failure("no episodes for \(query)") }
            print("SEARCH",query, titles.shows.count,"DETAIL",details.show.title, details.tracks.map(\.count), first.name)
            let dir = root.appending(path: UUID().uuidString)
            let db = Library(directory: dir)
            db.toggleFavorite(details.show)
            let session = Playback(library: db, resolve: catalog.stream)
            session.player.isMuted = true
            session.open(details, first)
            try await frame(session, after: 0.6)
            let seek = await session.player.seek(to: CMTime(seconds: 35, preferredTimescale: 600),
                                                 toleranceBefore: .zero, toleranceAfter: .zero)
            try check(seek, "seek to 35s")
            try await frame(session, after: 35.1)
            session.stop()
            let next = Library(directory: dir)
            let saved = next.history.first?.latest?.resume ?? 0
            try check(saved >= 35 && next.favorites.first?.show.id == hit.id, "reopen library at \(clockText(saved))")
            let resumeTarget = next.history.first?.latest?.episode ?? first
            let resumed = Playback(library: next, resolve: catalog.stream)
            resumed.player.isMuted = true
            resumed.open(details, resumeTarget)
            try await frame(resumed, after: saved - 1)
            try check(abs(resumed.player.currentTime().seconds - saved) < 6, "resume playback")
            if let active = resumed.episode,
               let track = details.tracks.first(where: { $0.contains(active) }), track.count > 1 {
                resumed.open(details, track[1])
                try await frame(resumed, after: 0.4)
                try check(resumed.player.currentTime().seconds < 10, "next episode starts independently")
            }
            resumed.stop()
            try check(resumed.player.currentItem == nil, "release media when leaving")
            if CommandLine.arguments.contains("--force-failover") {
                let fallback = Playback(library: next) { candidate in
                    if candidate == first { throw SourceError.timedOut }
                    return try await catalog.stream(candidate)
                }
                fallback.player.isMuted = true
                fallback.open(details, first, fromStart: true)
                try await frame(fallback, after: 0.5)
                try check(fallback.episode?.id != first.id && fallback.episode?.name == first.name,
                          "simulated first-line outage recovered on same episode")
                fallback.stop()
            }
        }
    }

    static func frame(_ session: Playback, after seconds: Double) async throws {
        let deadline = ContinuousClock.now + .seconds(110)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        var observing: AVPlayerItem?
        defer { observing?.remove(output) }
        var retried = false
        while .now < deadline {
            if session.retrying && !retried {
                print("RETRY fresh address")
                retried = true
            }
            try await Task.sleep(for: .milliseconds(90))
            if let error = session.problem { throw Failure(error) }
            guard let item = session.player.currentItem else { continue }
            if observing !== item {
                observing?.remove(output)
                item.add(output)
                observing = item
            }
            let now = session.player.currentTime()
            if !session.waiting, now.seconds > seconds, session.player.timeControlStatus == .playing,
               let frame = output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) {
                let size = "\(CVPixelBufferGetWidth(frame))x\(CVPixelBufferGetHeight(frame))"
                print("FRAME", session.episode?.name ?? "", size, clockText(now.seconds), "/", clockText(item.duration.seconds))
                return
            }
        }
        throw Failure("no decoded video after \(seconds)s")
    }
}
