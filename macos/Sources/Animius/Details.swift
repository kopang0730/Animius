import SwiftUI
import AnimiusCore

struct DetailPane: View {
    @Environment(Browser.self) private var browser
    let show: Show
    var body: some View {
        Group {
            if let data = browser.details {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        overview(data)
                        if data.tracks.isEmpty {
                            Notice(icon: "film", title: "暂无可用线路", message: "该站暂未提供可在客户端播放的剧集，可以切换数据源搜索。")
                        } else {
                            Episodes()
                        }
                    }.padding(.horizontal, 28).padding(.bottom, 34)
                }
            } else if let issue = browser.detailsError {
                Notice(icon: "wifi.exclamationmark", title: "详情加载失败", message: issue) { browser.open(show) }
            } else { Waiting(label: "正在加载「\(show.title)」") }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
    }

    func overview(_ data: Details) -> some View {
        let show = data.show
        let favorite = browser.library.entries[show.id]?.favorited != nil
        let last = browser.library.entries[show.id]?.latest
        return HStack(alignment: .center, spacing: 25) {
            Art(show: show).frame(width: 168, height: 237).clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 6)
            VStack(alignment: .leading, spacing: 13) {
                Text(show.title).font(.system(size: 27, weight: .bold)).textSelection(.enabled)
                if !data.tags.isEmpty || !show.source.supportsSync {
                    Text(([show.source.rawValue] + data.tags.prefix(7)).joined(separator: "  ·  ")).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.ink.opacity(0.79)).lineLimit(2)
                }
                if !show.summary.isEmpty {
                    Text(show.summary).font(.system(size: 13)).lineSpacing(5).foregroundStyle(Theme.ink.opacity(0.79))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if show.source.playsOnSite {
                    Label("选集后在浏览器中打开，可能需要登录。收藏留在本机，进度由原站管理。", systemImage: "arrow.up.right.square")
                        .font(.callout).foregroundStyle(Theme.dim)
                } else if !show.source.supportsSync {
                    Text("收藏和观看进度仅保存在这台 Mac。").font(.callout).foregroundStyle(Theme.dim)
                }
                HStack(spacing: 10) {
                    if let ep = browser.playTarget {
                        Button { browser.play(ep) } label: {
                            let resume = last?.episode.id == ep.id && (last?.resume ?? 0) > 0
                            Label(show.source.playsOnSite ? "原站播放 \(ep.name)" : (resume ? "继续 \(ep.name)" : "播放 \(ep.name)"),
                                  systemImage: show.source.playsOnSite ? "arrow.up.right.square" : "play.fill")
                                .lineLimit(1)
                        }.buttonStyle(ActionStyle(primary: true))
                    }
                    Button { browser.library.toggleFavorite(show) } label: {
                        Label(favorite ? "已收藏" : "收藏", systemImage: favorite ? "heart.fill" : "heart")
                            .foregroundStyle(favorite ? Theme.key : Theme.ink)
                    }.buttonStyle(ActionStyle())
                    if !show.source.playsOnSite, let ep = browser.playTarget {
                        DownloadButton(show: show, episode: ep)
                        ExternalMenu(episode: ep)
                    }
                    Menu {
                        ForEach(Provider.allCases.filter { $0 != show.source }, id: \.self) { site in
                            Button(site.rawValue + (site.playsOnSite ? " · 原站播放" : "")) {
                                browser.searchAgain(show, on: site)
                            }
                        }
                    } label: { Label("换源搜索", systemImage: "arrow.left.arrow.right") }
                    .menuStyle(.borderlessButton).fixedSize().foregroundStyle(Theme.key)
                }.padding(.top, 5)
            }
            Spacer(minLength: 0)
        }
        .padding(25).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Art(show: show, banner: true).blur(radius: 36).opacity(0.18)
                .background(Theme.panel)
                .overlay(LinearGradient(colors: [.clear, .white.opacity(0.64)], startPoint: .leading, endPoint: .trailing))
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.line))
    }
}

struct DownloadButton: View {
    @Environment(Browser.self) private var browser
    let show: Show
    let episode: Episode
    var onVideo = false
    var body: some View {
        let item = browser.downloads.items.first { $0.id == episode.id }
        let label = item?.file != nil ? "已下载" : item?.active == true ? "下载中" : "下载"
        let action = {
            if item?.active == true || item?.file != nil { browser.navigate(.downloads) }
            else { browser.downloads.enqueue(show, episode) }
        }
        if onVideo {
            Tool(icon: item == nil ? "arrow.down.circle" : "arrow.down.circle.fill",
                 label: label + " " + episode.name, onVideo: true, action: action)
        } else {
            Button(action: action) { Label(label, systemImage: "arrow.down.circle").lineLimit(1) }
                .buttonStyle(ActionStyle()).help(label + " " + episode.name)
        }
    }
}

struct Episodes: View {
    @Environment(Browser.self) private var browser
    var compact = false
    @State private var part: Int = 0
    private let batch = 60
    var body: some View {
        @Bindable var model = browser
        let items = browser.episodes
        let tracks = browser.details?.tracks ?? []
        let parts = max(1, (items.count + batch - 1) / batch)
        let page = min(part, parts - 1)
        let record = browser.details.flatMap { browser.library.entries[$0.show.id] }
        let current = browser.playback.episode?.id ?? record?.latest?.episode.id
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 9) {
                Text("选集").font(.system(size: 19, weight: .bold))
                Text("\(items.count) 集").foregroundStyle(Theme.dim).font(.callout)
                Spacer()
                if tracks.count > 1 {
                    Picker("播放线路", selection: $model.track) {
                        ForEach(tracks.indices, id: \.self) { n in Text("线路 \(n + 1)").tag(n) }
                    }.labelsHidden().fixedSize().accessibilityLabel("播放线路")
                }
            }
            if parts > 1 {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(0..<parts, id: \.self) { n in
                                Button("\(n * batch + 1)–\(min((n + 1) * batch, items.count))") { part = n }
                                    .buttonStyle(.plain).font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .foregroundStyle(n == page ? Theme.key : Theme.dim)
                                    .background(n == page ? Theme.key.opacity(0.12) : Color.clear, in: Capsule())
                                    .id(n)
                            }
                        }
                    }.onChange(of: part, initial: true) { _, new in scroll.scrollTo(new, anchor: .center) }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 70 : 91), spacing: 9)], spacing: 9) {
                ForEach(Array(items.dropFirst(page * batch).prefix(batch))) { episode in
                    let highlighted = current == episode.id
                    let watched = record?.progress[episode.id]
                    Button { browser.play(episode) } label: {
                        Text(episode.name)
                            .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(highlighted ? Theme.key : Theme.ink.opacity(watched == nil ? 0.92 : 0.61))
                            .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 38)
                            .background(highlighted ? Theme.key.opacity(0.12) : Theme.panel)
                            .overlay(alignment: .bottomLeading) {
                                if let watched {
                                    GeometryReader { frame in
                                        Theme.key.opacity(0.72).frame(width: frame.size.width * watched.fraction)
                                    }.frame(height: 2)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.line)).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(episode.name)
                        .contextMenu {
                            if browser.details?.show.source.playsOnSite == true {
                                Button("原站播放") { browser.play(episode) }
                            } else if let show = browser.details?.show {
                                Button("从头播放") { browser.play(episode, restart: true) }
                                Button("下载 " + episode.name) { browser.downloads.enqueue(show, episode) }
                            }
                        }
                }
            }
        }
        .onChange(of: browser.track, initial: true) { _, _ in
            part = (items.firstIndex { $0.id == current } ?? 0) / batch
        }
        .onChange(of: browser.playback.episode) { _, active in
            if let i = items.firstIndex(where: { $0.id == active?.id }) { part = i / batch }
        }
    }
}
