import Foundation

package enum Provider: String, CaseIterable, Sendable {
    case sili = "Silisili"
    case age = "AGE 动漫"
    case giri = "GiriGiri"
    case animeX = "AnimeX"
    case sorani = "青空次元"

    package var playsOnSite: Bool { self == .animeX || self == .sorani }
    package var supportsSync: Bool { self == .age || self == .sili }

    package var areas: [String] {
        switch self {
        case .sili: BrowseFilter.areas
        case .age, .animeX: BrowseFilter.ageAreas
        case .sorani: ["日本", "中国大陆"]
        case .giri: ["日本"]
        }
    }

    package var genres: [String] {
        switch self {
        case .sili, .age: BrowseFilter.genres
        case .giri: ["奇幻", "冒险", "校园", "科幻", "日常", "热血", "悬疑", "爱情", "运动", "职场", "剧情", "战争"]
        case .animeX: ["奇幻", "战斗", "冒险", "治愈", "校园", "科幻", "搞笑", "热血", "悬疑", "青春",
                       "爱情", "运动", "竞技", "推理", "机战", "超能力", "历史"]
        case .sorani: BrowseFilter.genres
        }
    }

    package func adjusted(_ value: BrowseFilter) -> BrowseFilter {
        var result = value
        if areas.count == 1 || (!value.area.isEmpty && !areas.contains(value.area)) { result.area = "日本" }
        if !genres.contains(value.genre) { result.genre = "" }
        return result
    }

    static func identify(_ id: String) -> Provider {
        if id.hasPrefix("/detail/") { return .age }
        if id.hasPrefix("/GV") { return .giri }
        if id.hasPrefix("/anime/mal/") { return .sorani }
        if id.hasPrefix("/anime/") { return .animeX }
        return .sili
    }

    var site: Site? {
        switch self {
        case .sili, .age: nil
        case .giri: Site(provider: self, host: "bg.girigirilove.com", show: #"/GV[0-9]+/"#, episode: #"/playGV[0-9]+-[0-9]+-[0-9]+/"#)
        case .animeX: Site(provider: self, host: "animex.wang", show: #"/anime/[0-9]+"#, episode: #"/watch/[a-zA-Z0-9_-]+"#)
        case .sorani: Site(provider: self, host: "www.sorani.net", show: #"/anime/mal/[0-9]+"#, episode: #"/anime/mal/[0-9]+/episode/[a-zA-Z0-9._-]+"#)
        }
    }

    package func originalSearch(_ query: String) -> URL? {
        guard let site else { return nil }
        if self == .sorani { return site.origin.appending(path: "anime/explore") }
        guard self == .giri, !query.isEmpty, query.count <= 160,
              let text = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "/search/\(text)----------1---/", relativeTo: site.origin)?.absoluteURL
    }
}

extension Show {
    package var source: Provider { Provider.identify(id) }

    /// Accept a pasted public detail link only. Never send a pasted URL to a keyword search service.
    package static func fromLink(_ input: String) -> Show? {
        guard input.count < 1024, let url = URLComponents(string: input), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil,
              let site = Provider.identify(url.path).site, url.host == site.host else { return nil }
        var path = url.percentEncodedPath
        if site.provider == .giri && !path.hasSuffix("/") { path += "/" }
        guard site.valid(path) else { return nil }
        return Show(id: path, title: site.provider.rawValue, poster: nil)
    }
}

extension Details {
    package func originalURL(for episode: Episode) -> URL? {
        guard show.source.playsOnSite, let site = show.source.site, episodes.contains(episode),
              site.valid(episode.id, in: show.id) else { return nil }
        return URL(string: episode.id, relativeTo: site.origin)?.absoluteURL
    }
}

struct Site: Sendable {
    let provider: Provider
    let host: String
    let show: String
    let episode: String
    var origin: URL { URL(string: "https://" + host)! }

    func valid(_ path: String, in parent: String? = nil) -> Bool {
        let pattern = parent == nil ? show : episode
        guard path.utf8.count < 200, path.range(of: "^" + pattern + #"\z"#, options: .regularExpression) != nil else { return false }
        guard let parent else { return true }
        guard valid(parent) else { return false }
        switch provider {
        case .giri: return path.hasPrefix("/play" + parent.dropFirst().dropLast() + "-")
        case .sorani: return path.hasPrefix(parent + "/episode/") && ![".", ".."].contains(String(path.split(separator: "/").last ?? ""))
        case .animeX: return true
        default: return false
        }
    }
}
