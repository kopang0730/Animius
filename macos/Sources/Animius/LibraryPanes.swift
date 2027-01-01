import SwiftUI
import AnimiusCore

struct CalendarPane: View {
    @Environment(Browser.self) private var browser
    @State private var day = Calendar.current.component(.weekday, from: Date()) - 1
    @State private var domestic = false
    private let days = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(browser.provider.rawValue + "  ·  每周更新").foregroundStyle(Theme.dim)
                Spacer()
                if browser.provider == .sili {
                    Picker("时间表地区", selection: $domestic) {
                        Text("日漫").tag(false)
                        Text("国创").tag(true)
                    }.pickerStyle(.segmented).frame(width: 160).labelsHidden()
                } else {
                    Text("全站排期").foregroundStyle(Theme.dim)
                }
            }.padding(.horizontal, 28)
            HStack(spacing: 8) {
                ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { n in
                    Button { day = n } label: {
                        VStack(spacing: 3) {
                            Text(days[n]).font(.system(size: 15, weight: .semibold))
                            let today = Calendar.current.component(.weekday, from: Date()) - 1
                            Text((today == n ? "今天 · " : "") + String(entries(n).count) + " 部").font(.caption)
                        }
                        .frame(maxWidth: .infinity).frame(height: 57)
                        .background(day == n ? Theme.key : Theme.panel, in: RoundedRectangle(cornerRadius: 11))
                        .foregroundStyle(day == n ? Color.white : Theme.ink)
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Theme.line))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(day == n ? .isSelected : [])
                }
            }.padding(.horizontal, 28)
            if let message = browser.scheduleError {
                Notice(icon: "calendar.badge.exclamationmark", title: "时间表暂时无法读取", message: message, retry: browser.reloadSchedule)
            } else if browser.schedule == nil {
                Waiting(label: "正在读取一周排期")
            } else if entries(day).isEmpty {
                Notice(icon: "calendar", title: days[day] + "暂无更新", message: "选择其他日期查看，或切换数据源。")
            } else {
                ScrollView {
                    if browser.provider == .age {
                        LazyVStack(spacing: 8) {
                            ForEach(entries(day)) { item in
                                Button { browser.open(item) } label: {
                                    HStack(spacing: 14) {
                                        Text(item.subtitle).font(.callout.monospacedDigit()).foregroundStyle(Theme.key)
                                            .frame(width: 130, alignment: .leading)
                                        Text(item.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(Theme.dim)
                                    }.padding(16).background(Theme.panel, in: RoundedRectangle(cornerRadius: 11))
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 28)
                    } else {
                        CardGrid(shows: entries(day)).padding(.horizontal, 28)
                    }
                }.id("\(day)-\(domestic)").padding(.bottom, 12)
            }
        }.onAppear { domestic = browser.filter.area == "中国大陆" }
    }

    private func entries(_ n: Int) -> [Show] {
        guard let schedule = browser.schedule else { return [] }
        return browser.provider == .sili && domestic ? schedule.china[n] : schedule.days[n]
    }
}

struct DownloadsPane: View {
    @Environment(Browser.self) private var browser
    @State private var deletion: Download?
    var body: some View {
        let store = browser.downloads
        VStack(alignment: .leading, spacing: 10) {
            if let warning = store.warning { Text(warning).foregroundStyle(.orange) }
            if store.items.isEmpty {
                Notice(icon: "arrow.down.circle", title: "还没有下载", message: "在详情页点「下载」或右键点集数，完成后即可离线观看。")
            } else {
                Text("已完成 \(store.items.filter { $0.file != nil }.count) 集  ·  下载过程中请保持应用运行")
                    .font(.callout).foregroundStyle(Theme.dim)
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(store.items) { item in
                            HStack(spacing: 15) {
                                Art(show: item.show).frame(width: 58, height: 78).clipShape(RoundedRectangle(cornerRadius: 7))
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(item.show.title + "   " + item.episode.name).font(.headline).lineLimit(1)
                                    if let file = item.file {
                                        Text(item.show.source.rawValue + " · 已下载 · " + (file.pathExtension == "movpkg" ? "HLS" : "MP4"))
                                            .font(.callout).foregroundStyle(Theme.dim)
                                    } else if let issue = item.error {
                                        Text(issue).font(.callout).foregroundStyle(.orange).lineLimit(2)
                                    } else {
                                        Text(item.id == store.current ? "下载中  \(Int(item.fraction * 100))%" : "排队中")
                                            .font(.callout).foregroundStyle(Theme.dim)
                                        ProgressView(value: item.fraction).frame(maxWidth: 320)
                                    }
                                }
                                Spacer()
                                if let file = item.file {
                                    Button("离线播放") { browser.playDownload(item) }.buttonStyle(ActionStyle(primary: true, compact: true))
                                    if file.pathExtension == "mp4" {
                                        ExternalMenu(episode: item.episode)
                                        Tool(icon: "folder", label: "在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                                    }
                                } else if item.error != nil {
                                    Button("重试") { store.enqueue(item.show, item.episode) }.buttonStyle(ActionStyle(compact: true))
                                }
                                Tool(icon: item.active ? "xmark" : "trash", label: item.active ? "取消下载" : "移除下载") {
                                    if item.file == nil { store.remove(item.id) } else { deletion = item }
                                }
                            }.padding(13).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }.padding(.bottom, 30)
                }
            }
        }.padding(.horizontal, 28)
        .confirmationDialog("移除下载并将文件移到废纸篓？", isPresented: Binding(get: { deletion != nil },
                                               set: { if !$0 { deletion = nil } }), titleVisibility: .visible, presenting: deletion) { item in
            Button("移除下载", role: .destructive) { store.remove(item.id) }
            Button("取消", role: .cancel) {}
        } message: { item in Text(item.show.title + " " + item.episode.name + " 的观看记录和收藏会保留。") }
    }
}
