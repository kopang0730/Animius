import Foundation

package struct BrowseFilter: Codable, Hashable, Sendable {
    package var area: String
    package var year: String
    package var genre: String

    package init(area: String = "", year: String = "", genre: String = "") {
        self.area = area
        self.year = year
        self.genre = genre
    }

    package static let all = BrowseFilter()
    package static let japan = BrowseFilter(area: "日本")
    package static let areas = ["日本", "中国大陆", "韩国", "美国"]
    package static let ageAreas = ["日本", "中国大陆", "欧美"]
    package static let genres = ["奇幻", "战斗", "冒险", "治愈", "校园", "科幻", "日常", "搞笑", "热血", "悬疑",
                                 "青春", "爱情", "魔法", "运动", "竞技", "职场", "推理", "机战", "超能力", "剧情",
                                 "励志", "历史", "游戏", "战争", "犯罪", "妖怪", "解谜", "剧场版", "TV"]
    package static let years = (1950...max(1950, Calendar(identifier: .gregorian).component(.year, from: Date())))
        .reversed().map(String.init)
    private static let key = "browse.filter.v1"

    var valid: Bool {
        (area.isEmpty || Self.areas.contains(area) || Self.ageAreas.contains(area)) && (genre.isEmpty || Self.genres.contains(genre)) &&
        (year.isEmpty || Self.years.contains(year))
    }

    package static func load(from store: UserDefaults = .standard) -> BrowseFilter {
        guard let data = store.data(forKey: key),
              let result = try? JSONDecoder().decode(Self.self, from: data), result.valid else { return .japan }
        return result
    }

    package func save(to store: UserDefaults = .standard) {
        guard valid, let data = try? JSONEncoder().encode(self) else { return }
        store.set(data, forKey: Self.key)
    }
}
