import Foundation
import AppKit
import Observation
import AnimiusCore

enum Section: String {
    case calendar = "番剧时间表", downloads = "我的下载"
    case browse = "番剧分类", discover = "全站推荐", favorites = "我的收藏", history = "观看历史", search = "搜索结果"
    var icon: String {
        switch self {
        case .browse: "square.grid.2x2.fill"
        case .discover: "safari.fill"
        case .calendar: "calendar"
        case .downloads: "arrow.down.circle.fill"
        case .favorites: "heart.fill"
        case .history: "clock.fill"
        case .search: "magnifyingglass"
        }
    }
}

@MainActor @Observable
final class Browser {
    let catalog = Catalog()
    let library: Library
    let playback: Playback
    @ObservationIgnored private var sitePlayer: SitePlayer?
    let downloads: Downloads
    private(set) var provider = Provider(rawValue: UserDefaults.standard.string(forKey: "provider") ?? "") ?? .sili
    var schedule: Schedule?
    var scheduleError: String?
    var alert: String?
    var externalBusy = false
    @ObservationIgnored private var scheduleJob: Task<Void, Never>?
    var section: Section = .browse
    private(set) var filter = BrowseFilter.load()
    var home: Home?
    var homeError: String?
    var query = ""
    var submitted = ""
    var hits: [Show] = []
    var more = false
    var searching = false
    var searchError: String?
    private var currentPage = 0
    var selected: Show?
    var details: Details?
    var track = 0
    var detailsError: String?
    @ObservationIgnored private var searchJob: Task<Void, Never>?
    @ObservationIgnored private var detailJob: Task<Void, Never>?
    @ObservationIgnored private var homeJob: Task<Void, Never>?

    init() {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["ANIMIUS_TEST_LIBRARY"] {
            library = Library(directory: URL(filePath: path))
        } else { library = Library() }
        #else
        library = Library()
        #endif
        let directory: URL
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["ANIMIUS_TEST_LIBRARY"] {
            directory = URL(filePath: path).appending(path: "Downloads")
        } else { directory = URL.applicationSupportDirectory.appending(path: "com.kopang0730.Animius/Downloads") }
        #else
        directory = URL.applicationSupportDirectory.appending(path: "com.kopang0730.Animius/Downloads")
        #endif
        downloads = Downloads(directory: directory, resolve: catalog.stream)
        playback = Playback(library: library) { [downloads, catalog] episode in
            if let local = await downloads.local(episode) { return local }
            return try await catalog.stream(episode)
        }
        playback.player.isMuted = UserDefaults.standard.bool(forKey: "startMuted")
        filter = provider.adjusted(filter)
    }

    private var lastEpisode: Episode? {
        guard let details else { return nil }
        let id = library.entries[details.show.id]?.latest?.episode.id
        return details.episodes.first { $0.id == id } ?? details.episodes.first
    }
    var playTarget: Episode? {
        guard let last = lastEpisode else { return episodes.first }
        return episodes.first { $0.id == last.id } ?? episodes.first { $0.name == last.name } ?? episodes.first
    }

    var episodes: [Episode] {
        guard let details, details.tracks.indices.contains(track) else { return [] }
        return details.tracks[track]
    }

    func start() {
        if section == .browse && hits.isEmpty && !searching { reloadResults() }
    }

    func changeSource(_ value: Provider) {
        guard provider != value else { return }
        provider = value
        filter = value.adjusted(filter)
        filter.save()
        UserDefaults.standard.set(value.rawValue, forKey: "provider")
        homeJob?.cancel()
        scheduleJob?.cancel()
        home = nil
        schedule = nil
        closeDetails()
        switch section {
        case .discover: reloadHome()
        case .calendar: reloadSchedule()
        case .search, .browse: reloadResults()
        default: navigate(.browse)
        }
    }

    func reloadSchedule() {
        scheduleJob?.cancel()
        schedule = nil
        scheduleError = nil
        let source = provider
        scheduleJob = Task {
            do {
                let data = try await catalog.schedule(source)
                if !Task.isCancelled { schedule = data }
            } catch {
                if !Task.isCancelled { scheduleError = error.localizedDescription }
            }
        }
    }

    func reloadHome() {
        homeJob?.cancel()
        homeError = nil
        homeJob = Task {
            do {
                let fresh = try await catalog.home(source: provider)
                if !Task.isCancelled { home = fresh }
            } catch {
                if !Task.isCancelled { homeError = error.localizedDescription }
            }
        }
    }

    func navigate(_ destination: Section) {
        closeDetails()
        section = destination
        if destination != .search {
            searchJob?.cancel()
            query = ""
            submitted = ""
            hits = []
            searching = false
            searchError = nil
            if destination == .browse { reloadResults() }
            if destination == .discover && home == nil { reloadHome() }
            if destination == .calendar && schedule == nil { reloadSchedule() }
        }
    }

    func exitPlayer() {
        if let window = NSApp.keyWindow, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        } else { back() }
    }

    func back() {
        if playback.episode != nil {
            playback.stop()
            if selected == nil { details = nil }
        } else if selected != nil {
            closeDetails()
        } else if section == .search {
            navigate(.browse)
        }
    }

    func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if section == .search { navigate(.browse) }
            return
        }
        if text.contains("://") {
            guard let show = Show.fromLink(text) else {
                alert = "请粘贴 GiriGiri、AnimeX 或青空次元的 HTTPS 番剧详情链接。"
                return
            }
            query = submitted
            open(show)
            return
        }
        navigate(.search)
        query = text
        submitted = text
        reloadResults()
    }

    func searchAgain(_ show: Show, on source: Provider) {
        navigate(.search)
        query = show.title
        submitted = show.title
        if source == provider { reloadResults() } else { changeSource(source) }
    }

    func apply(_ value: BrowseFilter) {
        guard filter != value else { return }
        filter = value
        filter.save()
        reloadResults()
    }

    func reloadResults() {
        currentPage = 0
        hits = []
        more = false
        fetchNext()
    }

    func fetchNext() {
        searchJob?.cancel()
        searching = true
        searchError = nil
        let next = currentPage + 1, text = submitted, criteria = filter, site = provider
        searchJob = Task {
            do {
                let results = try await catalog.search(text, page: next, filter: criteria, source: site)
                guard !Task.isCancelled else { return }
                let known = Set(hits.map(\.id))
                let added = results.shows.filter { !known.contains($0.id) }
                hits += added
                more = results.more && (results.shows.isEmpty || !added.isEmpty)
                currentPage = next
            } catch {
                guard !Task.isCancelled else { return }
                searchError = error.localizedDescription
            }
            searching = false
        }
    }

    func closeDetails() {
        detailJob?.cancel()
        playback.stop()
        details = nil
        selected = nil
        detailsError = nil
        track = 0
    }

    func open(_ show: Show, start: Bool = false) {
        closeDetails()
        selected = show
        detailJob = Task {
            do {
                let data = try await catalog.details(show)
                guard !Task.isCancelled else { return }
                details = data
                if let target = lastEpisode {
                    track = data.tracks.firstIndex(where: { $0.contains(target) }) ?? 0
                    if start { play(target) }
                }
            } catch {
                if !Task.isCancelled { detailsError = error.localizedDescription }
            }
        }
    }

    func playDownload(_ download: Download) {
        sitePlayer?.close()
        guard downloads.local(download.episode) != nil else {
            alert = "下载文件已失效，请重新下载。"
            return
        }
        closeDetails()
        details = download.details
        playback.open(download.details, download.episode)
    }

    func play(_ episode: Episode, restart: Bool = false) {
        guard let details, details.episodes.contains(episode) else { return }
        sitePlayer?.close()
        sitePlayer = nil
        if details.show.source.playsOnSite {
            guard let url = details.originalURL(for: episode) else {
                alert = "这集的原站链接无效，请重新加载详情。"
                return
            }
            playback.stop()
            sitePlayer = SitePlayer(url: url, library: library, show: details.show, episode: episode, restart: restart)
            return
        }
        track = details.tracks.firstIndex { $0.contains(episode) } ?? 0
        playback.open(details, episode, fromStart: restart)
    }
}
