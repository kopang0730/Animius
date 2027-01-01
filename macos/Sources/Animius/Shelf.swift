import SwiftUI
import AnimiusCore

struct Shelf: View {
    @Environment(Browser.self) private var browser
    @State private var confirming = false
    @State private var width: CGFloat = 943

    var body: some View {
        Group {
            switch browser.section {
            case .calendar: CalendarPane()
            case .downloads: DownloadsPane()
            case .discover:
                if let home = browser.home {
                    shelves {
                        if let issue = browser.homeError {
                            Label("刷新失败，保留上次内容。\(issue)", systemImage: "exclamationmark.circle")
                                .font(.callout).foregroundStyle(Theme.dim)
                        }
                        if !home.featured.isEmpty { Spotlight(choices: home.featured) }
                        if !browser.library.history.isEmpty {
                            ShelfTitle(title: "继续观看") { browser.navigate(.history) }
                            ResumeStrip()
                        }
                        CoverStrip(title: "今日更新", shows: home.today, width: width)
                        CoverStrip(title: "热门推荐", shows: home.popular, width: width)
                        showSection("最近更新", home.updates)
                    }
                } else if let error = browser.homeError {
                    Notice(icon: "wifi.exclamationmark", title: "首页暂时不可用", message: error, retry: browser.reloadHome)
                } else { Waiting(label: "正在加载推荐") }
            case .browse, .search:
                VStack(spacing: 18) {
                    FilterPanel(width: width).padding(.horizontal, 28)
                    if let url = browser.provider.originalSearch(browser.submitted) {
                        HStack {
                            Text(browser.provider == .giri ? "在日本分类中逐页匹配，原站全站搜索可能需要验证。" : "当前范围为青空次元首页，更多番剧可在原站查找。")
                            Spacer()
                            Link(destination: url) {
                                Label(browser.provider == .giri ? "原站搜索" : "原站筛选", systemImage: "arrow.up.right.square")
                            }.foregroundStyle(Theme.key)
                        }.font(.callout).foregroundStyle(Theme.dim).padding(.horizontal, 30)
                    }
                    results.id(browser.filter).id(browser.submitted).id(browser.provider)
                }
            case .favorites:
                if browser.library.favorites.isEmpty {
                    Notice(icon: "heart", title: "还没有收藏", message: "在番剧详情中点按「收藏」，就能在这里找到它。")
                } else {
                    shelves { CardGrid(shows: browser.library.favorites.map(\.show)) }
                }
            case .history:
                if browser.library.history.isEmpty {
                    Notice(icon: "clock", title: "还没有观看记录", message: "播放过的番剧会出现在这里。")
                } else {
                    shelves {
                        HStack {
                            Text("最近观看").font(.headline).foregroundStyle(Theme.dim)
                            Spacer()
                            Button("清空历史") { confirming = true }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                                .confirmationDialog("清空全部观看历史和播放进度？", isPresented: $confirming, titleVisibility: .visible) {
                                    Button("清空历史", role: .destructive) { browser.library.clearHistory() }
                                    Button("取消", role: .cancel) {}
                                } message: { Text("收藏的番剧会保留。") }
                        }
                        ForEach(browser.library.history) { entry in
                            if let record = entry.latest { HistoryRow(show: entry.show, record: record) }
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(260, $0 - 56) }
    }

    @ViewBuilder private var results: some View {
        let browsing = browser.section == .browse
        if browser.searching && browser.hits.isEmpty {
            Waiting(label: browsing ? "正在加载番剧" : "正在搜索「\(browser.submitted)」")
        } else if let issue = browser.searchError, browser.hits.isEmpty {
            Notice(icon: "wifi.exclamationmark", title: "加载遇到问题", message: issue, retry: browser.fetchNext)
        } else if browser.hits.isEmpty {
            VStack {
                Notice(icon: "magnifyingglass", title: browsing ? "未找到符合条件的番剧" : "没有找到「\(browser.submitted)」",
                       message: browser.provider == .giri || browser.provider == .sorani
                        ? "可在原站找到番剧后，把详情链接粘贴到搜索框。" : "试试放宽筛选条件，或在上方切换片源。")
                if browser.more {
                    Button("查找下一页") { browser.fetchNext() }.buttonStyle(ActionStyle()).padding(.bottom, 36)
                }
            }
        } else {
            shelves {
                if browsing {
                    CardGrid(shows: browser.hits)
                } else {
                    Text("「\(browser.submitted)」  ·  已加载 \(browser.hits.count) 部")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.dim)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 398), spacing: 16)], spacing: 16) {
                        ForEach(browser.hits) { show in SearchCard(show: show) }
                    }
                }
                if let error = browser.searchError {
                    Notice(icon: "wifi.exclamationmark", title: "下一页加载失败", message: error, retry: browser.fetchNext)
                } else if browser.searching { Waiting(label: "加载中") }
                else if browser.more {
                    Button("加载更多") { browser.fetchNext() }.buttonStyle(ActionStyle()).frame(maxWidth: .infinity)
                }
            }
        }
    }

    func shelves<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) { content() }
                .padding(.horizontal, 28).padding(.bottom, 36)
        }
    }

    @ViewBuilder func showSection(_ title: String, _ shows: [Show]) -> some View {
        if !shows.isEmpty {
            ShelfTitle(title: title)
            CardGrid(shows: shows)
        }
    }
}

private struct ShelfTitle: View {
    let title: String
    var action: (() -> Void)?
    var body: some View {
        HStack {
            Text(title).font(.system(size: 19, weight: .bold))
            Spacer()
            if let action {
                Button(action: action) {
                    HStack(spacing: 5) { Text("全部"); Image(systemName: "chevron.right").font(.caption) }
                }.buttonStyle(.plain).foregroundStyle(Theme.dim)
            }
        }.padding(.top, 9)
    }
}

private struct Spotlight: View {
    @Environment(Browser.self) private var browser
    let choices: [Show]
    @State private var index = 0
    var body: some View {
        let current = choices[index % choices.count]
        ZStack(alignment: .bottomLeading) {
            Art(show: current, banner: true)
            LinearGradient(stops: [.init(color: .black.opacity(0.82), location: 0),
                                   .init(color: .black.opacity(0.5), location: 0.32),
                                   .init(color: .black.opacity(0.03), location: 0.80)],
                           startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [.clear, .black.opacity(0.52)], startPoint: .center, endPoint: .bottom)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.key)
                        Text("精选推荐")
                        if !current.subtitle.isEmpty { Text("·"); Text(current.subtitle) }
                    }.font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.86))
                    Text(current.title).foregroundStyle(.white).lineLimit(2).font(.system(size: 37, weight: .bold))
                        .minimumScaleFactor(0.66).shadow(color: .black.opacity(0.35), radius: 6)
                        .onTapGesture { browser.open(current) }
                    HStack(spacing: 10) {
                        Button { browser.open(current, start: true) } label: {
                            Label(current.source.playsOnSite ? "原站播放" : (browser.library.entries[current.id]?.latest?.resume ?? 0 > 0 ? "继续观看" : "立即播放"),
                                  systemImage: current.source.playsOnSite ? "arrow.up.right.square" : "play.fill")
                        }.buttonStyle(ActionStyle(primary: true))
                        Button("查看详情") { browser.open(current) }.buttonStyle(ActionStyle())
                    }.padding(.top, 10)
                }.frame(maxWidth: 435, alignment: .leading)
                Spacer(minLength: 12)
                HStack(spacing: 5) {
                    ForEach(choices.indices, id: \.self) { n in
                        Button {
                            index = n
                        } label: {
                            Capsule().fill(.white.opacity(current == choices[n] ? 1 : 0.50))
                                .frame(width: current == choices[n] ? 18 : 6, height: 6)
                                .padding(.vertical, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(choices[n].title).help(choices[n].title)
                    }
                }
                .padding(.trailing, 4)
                Tool(icon: "chevron.left", label: "上一条推荐", onVideo: true) { index = (index + choices.count - 1) % choices.count }
                Tool(icon: "chevron.right", label: "下一条推荐", onVideo: true) { index = (index + 1) % choices.count }
            }.padding(28)
        }
        .frame(height: 268)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.line))
    }
}

struct CardGrid: View {
    let shows: [Show]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 133, maximum: 205), spacing: 16, alignment: .top)],
                  alignment: .leading, spacing: 23) {
            ForEach(shows) { show in CoverCard(show: show) }
        }
    }
}

struct CoverCard: View {
    @Environment(Browser.self) private var browser
    let show: Show
    @State private var hovered = false
    var body: some View {
        let favorite = browser.library.entries[show.id]?.favorited != nil
        Button { browser.open(show) } label: {
            VStack(alignment: .leading, spacing: 9) {
                Art(show: show).aspectRatio(0.715, contentMode: .fit)
                    .overlay(alignment: .topTrailing) {
                        if favorite {
                            Image(systemName: "heart.fill").font(.system(size: 13)).foregroundStyle(Theme.key)
                                .padding(7).background(.black.opacity(0.65), in: Circle()).padding(8)
                        }
                    }
                    .overlay {
                        if hovered {
                            Color.black.opacity(0.24)
                            Image(systemName: "play.fill").foregroundStyle(.white).font(.title2).padding(.leading, 3).frame(width: 48, height: 48)
                                .background(.black.opacity(0.65), in: Circle())
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(hovered ? Theme.key : Theme.line, lineWidth: hovered ? 2 : 1))
                Text(show.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    .foregroundStyle(hovered ? Theme.key : Theme.ink)
                if browser.section == .favorites {
                    Text(show.source.rawValue + (show.source.playsOnSite ? " · 原站播放" : ""))
                        .font(.system(size: 12)).foregroundStyle(Theme.dim).lineLimit(1).padding(.top, -5)
                } else if !show.subtitle.isEmpty {
                    Text(show.subtitle).font(.system(size: 12)).foregroundStyle(Theme.dim).lineLimit(1).padding(.top, -5)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(show.title).accessibilityLabel(show.title)
        .onHover { hovered = $0 }
        .contextMenu {
            Button(show.source.playsOnSite ? "原站播放" : "播放") { browser.open(show, start: true) }
            Button(favorite ? "取消收藏" : "收藏") { browser.library.toggleFavorite(show) }
        }
    }
}

private struct ResumeStrip: View {
    @Environment(Browser.self) private var browser
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(browser.library.history.prefix(8)) { entry in
                    if let record = entry.latest {
                        HistoryRow(show: entry.show, record: record, compact: true).frame(width: 280)
                    }
                }
            }
        }
    }
}

private struct HistoryRow: View {
    @Environment(Browser.self) private var browser
    let show: Show
    let record: ProgressRecord
    var compact = false
    var body: some View {
        HStack(spacing: 13) {
            Button { browser.open(show, start: true) } label: {
                HStack(spacing: 15) {
                    Art(show: show).frame(width: 58, height: 78).clipShape(RoundedRectangle(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(show.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text("\(record.episode.name)  ·  \(record.completed ? "已看完" : clockText(record.position))")
                            .font(.callout).foregroundStyle(Theme.dim).lineLimit(1)
                        ProgressView(value: record.fraction).accessibilityHidden(true).progressViewStyle(.linear).frame(maxWidth: 230)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill").font(.system(size: 16)).foregroundStyle(Theme.key)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("播放 \(show.title)")
            if !compact {
                Text(record.date, format: .relative(presentation: .named)).font(.caption).foregroundStyle(Theme.dim)
                Tool(icon: "ellipsis", label: "查看详情") { browser.open(show) }
                Tool(icon: "xmark", label: "移除记录") { browser.library.forget(show) }
            }
        }.padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }
}
