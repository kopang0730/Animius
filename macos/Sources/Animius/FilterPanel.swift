import SwiftUI
import AnimiusCore

struct FilterPanel: View {
    @Environment(Browser.self) private var browser
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            sites
            HStack {
                if browser.provider == .giri {
                    Text("地区").foregroundStyle(Theme.dim).frame(width: 40, alignment: .leading)
                    Text("日本").fontWeight(.semibold).foregroundStyle(Theme.key)
                        .padding(.horizontal, 10).frame(height: 28).background(Theme.key.opacity(0.1), in: Capsule())
                } else {
                    row("地区", \.area, browser.provider.areas, count: 4)
                }
                Spacer(minLength: 0)
                Button { browser.apply(.japan) } label: {
                    Label("重置", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.dim)
                }.buttonStyle(.plain).help("恢复日本地区，不限年份和题材").disabled(browser.filter == .japan)
            }
            row("年份", \.year, BrowseFilter.years, count: max(5, min(10, Int((width - 260) / 62))))
            row("题材", \.genre, browser.provider.genres, count: max(5, min(11, Int((width - 260) / 57))))
        }
        .font(.system(size: 13))
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Theme.line))
    }

    private var sites: some View {
        HStack(spacing: 5) {
            Text("片源").foregroundStyle(Theme.dim).frame(width: 40, alignment: .leading)
            ForEach(Provider.allCases, id: \.self) { source in
                let active = browser.provider == source
                Button { browser.changeSource(source) } label: {
                    HStack(spacing: 4) {
                        Text(source.rawValue)
                        if source.playsOnSite { Image(systemName: "arrow.up.right.square").font(.caption) }
                    }
                    .fontWeight(active ? .semibold : .medium)
                    .padding(.horizontal, 10).frame(height: 28)
                    .foregroundStyle(active ? Color.white : Theme.ink)
                    .background(active ? Theme.key : .clear, in: Capsule()).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                    .help(source.rawValue + (source.playsOnSite ? " · 原站播放" : " · 应用内播放"))
            }
            Spacer(minLength: 0)
            Text(browser.provider.playsOnSite ? "原站播放" : "应用内播放").foregroundStyle(Theme.dim).font(.caption)
        }.lineLimit(1)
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
