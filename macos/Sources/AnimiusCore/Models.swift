import Foundation

package struct Show: Codable, Identifiable, Hashable, Sendable {
    package let id: String
    package let title: String
    package let poster: URL?
    package var subtitle = ""
    package var summary = ""
    package init(id: String, title: String, poster: URL?, subtitle: String = "", summary: String = "") {
        self.id = id
        self.title = title
        self.poster = poster
        self.subtitle = subtitle
        self.summary = summary
    }
}

package struct Episode: Codable, Identifiable, Hashable, Sendable {
    package let id: String
    package let name: String
    package init(id: String, name: String) { self.id = id; self.name = name }
}

package struct Details: Sendable {
    package let show: Show
    package let tags: [String]
    package let tracks: [[Episode]]
    package var episodes: [Episode] { tracks.flatMap { $0 } }

    /// Match both the episode number in the path and the label. A grouped cut,
    /// special, or different ordering on another line must not silently replace it.
    package func playbackOrder(for selected: Episode) -> [Episode] {
        func number(_ episode: Episode) -> Substring? {
            episode.id.split(separator: show.source == .giri ? "-" : "/").last
        }
        let selectedNumber = number(selected)
        let matches = tracks.compactMap { track -> Episode? in
            guard !track.contains(selected) else { return nil }
            return track.first { $0.name == selected.name && number($0) == selectedNumber }
        }
        return matches.isEmpty ? [selected, selected] : [selected] + matches.prefix(2)
    }
}

package struct Home: Sendable {
    package let featured: [Show]
    package let today: [Show]
    package let popular: [Show]
    package let updates: [Show]
}

package struct Results: Sendable {
    package let shows: [Show]
    package let more: Bool
}

package enum SourceError: LocalizedError {
    case invalidPage, invalidURL, noStream, server(Int), timedOut, unplayable(Int)
    package var errorDescription: String? {
        switch self {
        case .invalidPage: "暂时无法读取番剧信息，数据源的页面可能有变动。"
        case .invalidURL: "这条番剧链接无效，请重新搜索。"
        case .noStream: "本集暂时没有可用的播放地址，请重试或换一集。"
        case .server(let code): "数据源返回了 HTTP \(code)，请稍后重试。"
        case .timedOut: "视频加载超时，请检查网络或重试。"
        case .unplayable(let code): "视频暂时无法播放（\(code)），请重试或换一集。"
        }
    }
}

package func clockText(_ seconds: Double) -> String {
    let safe = seconds.isFinite ? max(0, min(seconds, 864_000)) : 0
    let n = Int(safe)
    return n >= 3600 ? String(format: "%d:%02d:%02d", n/3600, n/60%60, n%60)
                     : String(format: "%02d:%02d", n/60, n%60)
}
