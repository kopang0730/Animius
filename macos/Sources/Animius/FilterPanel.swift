import SwiftUI
import AnimiusCore

struct FilterPanel: View {
    @Environment(Browser.self) private var browser
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                row("地区", \.area, browser.provider == .age ? BrowseFilter.ageAreas : BrowseFilter.areas, count: 4)
                Spacer(minLength: 0)
                Button { browser.apply(.japan) } label: {
                    Label("重置", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.dim)
                }.buttonStyle(.plain).help("恢复日本地区，不限年份和题材").disabled(browser.filter == .japan)
            }
            row("年份", \.year, BrowseFilter.years, count: max(5, min(10, Int((width - 260) / 62))))
            row("题材", \.genre, BrowseFilter.genres, count: max(5, min(11, Int((width - 260) / 57))))
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Theme.line))
    }

    private func row(_ name: String, _ key: WritableKeyPath<BrowseFilter, String>, _ values: [String], count: Int) -> some View {
        let selected = browser.filter[keyPath: key]
        let others = Array(values.dropFirst(count))
        func choose(_ value: String) {
            var next = browser.filter
            next[keyPath: key] = value
            browser.apply(next)
        }
        return HStack(spacing: 5) {
            Text(name).foregroundStyle(Theme.dim).frame(width: 40, alignment: .leading)
            ForEach([""] + values.prefix(count), id: \.self) { item in
                let active = item == selected
                Button { choose(item) } label: {
                    Text(item.isEmpty ? "全部" : item)
                        .fontWeight(active ? .semibold : .regular)
                        .padding(.horizontal, 10).frame(height: 28)
                        .foregroundStyle(active ? Theme.key : Theme.ink)
                        .background(active ? Theme.key.opacity(0.10) : .clear, in: Capsule())
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(name + " " + (item.isEmpty ? "全部" : item))
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
            if !others.isEmpty {
                let active = others.contains(selected)
                Menu {
                    if key == \.year {
                        ForEach(Array(stride(from: 0, to: others.count, by: 10)), id: \.self) { start in
                            let group = Array(others.dropFirst(start).prefix(10))
                            Menu(group[0] + " – " + group[group.count - 1]) {
                                ForEach(group, id: \.self) { item in Button(item) { choose(item) } }
                            }
                        }
                    } else {
                        ForEach(others, id: \.self) { item in Button(item) { choose(item) } }
                    }
                } label: {
                    Text(active ? selected : (key == \.year ? "更早年份" : "更多题材"))
                        .fontWeight(active ? .semibold : .regular)
                }
                .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 9).frame(height: 28)
                .foregroundStyle(active ? Theme.key : Theme.dim)
                .background(active ? Theme.key.opacity(0.10) : .clear, in: Capsule())
            }
        }.font(.system(size: 13)).lineLimit(1)
    }
}
