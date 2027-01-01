import Foundation

/// The site renders just one weekday as HTML. Its public page contains the other six
/// lists as text too. Read only the named metadata fields and never evaluate scripts.
package enum Sorani {
    package struct Item {
        package let show: Show
        package let day: Int?
        let area: String, year: String, category: String, genres: [String]

        package func matches(_ query: String, _ filter: BrowseFilter) -> Bool {
            let genre = ["TV": "TV番剧", "剧场版": "剧场动画", "爱情": "恋爱"][filter.genre] ?? filter.genre
            return (query.isEmpty || show.title.localizedStandardContains(query)) &&
                (filter.area.isEmpty || area == filter.area) &&
                (filter.year.isEmpty || year == filter.year) &&
                (genre.isEmpty || category == genre || genres.contains(genre))
        }
    }

    package static func list(_ html: String) throws -> [Item] {
        let site = Provider.sorani.site!
        var seen = Set<String>()
        var result = [Item]()
        let fields = try NSRegularExpression(pattern: #",(title|categoryName|cover|area|tags|updateWeekday|year):("(?:[^"\\]|\\.)*"|[0-9]+|null)"#)
        for fragment in html.components(separatedBy: "{id:").dropFirst() {
            let id = fragment.prefix { $0.isNumber }
            guard !id.isEmpty, fragment.dropFirst(id.count).hasPrefix(",title:") else { continue }
            let path = "/anime/mal/" + id
            guard site.valid(path), !seen.contains(path) else { continue }
            let entry = String(fragment.prefix(8000))
            var values = [String: String]()
            for match in fields.matches(in: entry, range: NSRange(entry.startIndex..., in: entry)) {
                guard let key = Range(match.range(at: 1), in: entry), let value = Range(match.range(at: 2), in: entry) else { continue }
                let keyName = String(entry[key])
                let token = entry[value]
                if token.hasPrefix("\"") {
                    values[keyName] = try? JSONDecoder().decode(String.self, from: Data(token.utf8))
                } else if token != "null" { values[keyName] = String(token) }
                if keyName == "year" { break }
            }
            guard let name = values["title"], !name.isEmpty, let kind = values["categoryName"],
                  let cover = values["cover"], let image = site.poster(cover) else { continue }
            let year = values["year"] ?? ""
            let note = [year, kind].filter { !$0.isEmpty }.joined(separator: " · ")
            let show = Show(id: path, title: name, poster: image, subtitle: note)
            let area = values["area"] ?? ""
            result.append(Item(show: show, day: values["updateWeekday"].flatMap(Int.init),
                               area: area == "中国" ? "中国大陆" : area, year: year, category: kind,
                               genres: (values["tags"] ?? "").components(separatedBy: ",")))
            seen.insert(path)
        }
        guard !result.isEmpty else { throw SourceError.invalidPage }
        return result
    }
}
