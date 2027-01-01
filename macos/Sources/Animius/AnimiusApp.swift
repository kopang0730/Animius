import SwiftUI
import AnimiusCore

@main struct AnimiusApp: App {
    @State private var browser = Browser()
    @State private var updates = Updates()
    @State private var sync = LibrarySync()
    @AppStorage("automaticUpdates") private var automatic = true
    var body: some Scene {
        Window("Animius", id: "main") {
            Root().modifier(UpdatePrompts()).environment(updates).environment(browser).environment(sync)
                .task { await sync.watch(browser.library) }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    sync.sync(browser.library)
                }
                .preferredColorScheme(.light).tint(Theme.key)
                .frame(minWidth: 900, minHeight: 610)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    browser.playback.checkpoint()
                    browser.downloads.stop()
                }
        }
        .defaultSize(width: 1180, height: 790)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button(updates.label) { updates.check(browser: browser) }.disabled(updates.checking || updates.installing)
                Toggle("自动检查并下载更新", isOn: $automatic)
            }
            CommandMenu("浏览") {
                Button("番剧分类") { browser.navigate(.browse) }.keyboardShortcut("1")
                Button("我的收藏") { browser.navigate(.favorites) }.keyboardShortcut("2")
                Button("观看历史") { browser.navigate(.history) }.keyboardShortcut("3")
                Button("全站推荐") { browser.navigate(.discover) }.keyboardShortcut("4")
                Button("番剧时间表") { browser.navigate(.calendar) }.keyboardShortcut("5")
                Button("我的下载") { browser.navigate(.downloads) }.keyboardShortcut("6")
                Divider()
                Button("返回") { browser.back() }.keyboardShortcut("[")
                Button("搜索番剧") { NotificationCenter.default.post(name: .focusSearch, object: nil) }
                    .keyboardShortcut("f").disabled(browser.playback.episode != nil)
            }
        }
    }
}

extension Notification.Name {
    static let focusSearch = Notification.Name("com.kopang0730.Animius.focusSearch")
}

struct Root: View {
    @Environment(Browser.self) private var browser
    @Environment(LibrarySync.self) private var sync
    @State private var pairing = false
    @FocusState private var searchFocused: Bool
    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                Sidebar()
                Rectangle().fill(Theme.line).frame(width: 1)
                VStack(spacing: 0) {
                    header
                    if let warning = browser.library.errorMessage {
                        Text(warning).foregroundStyle(.orange).font(.callout).padding(.bottom, 8)
                    }
                    ZStack {
                        Shelf().id(browser.section).opacity(browser.selected == nil ? 1 : 0)
                            .allowsHitTesting(browser.selected == nil)
                            .accessibilityHidden(browser.selected != nil)
                        if let show = browser.selected { DetailPane(show: show).id(show.id) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .opacity(browser.playback.episode == nil ? 1 : 0)
            .allowsHitTesting(browser.playback.episode == nil)
            .accessibilityHidden(browser.playback.episode != nil)
            if browser.playback.episode != nil { PlayerPane() }
        }
        .background(Theme.canvas).foregroundStyle(Theme.ink)
        .ignoresSafeArea(.container, edges: .top)
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in searchFocused = true }
        .onChange(of: browser.selected) { _, _ in searchFocused = false }
        .task(id: browser.details?.show.poster ?? browser.selected?.poster) {
            let poster = browser.details?.show.poster ?? browser.selected?.poster
            await Theme.palette.update(poster: poster)
        }
        .onChange(of: browser.section) { _, _ in searchFocused = false }
        .onExitCommand {
            if browser.playback.episode != nil { browser.exitPlayer() }
            else if searchFocused { searchFocused = false } else { browser.back() }
        }
        .alert("Animius", isPresented: Binding(get: { browser.alert != nil }, set: { if !$0 { browser.alert = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(browser.alert ?? "") }
        .sheet(isPresented: $pairing) { PairingSheet() }
        .onAppear { browser.start() }
        .onDisappear { browser.playback.stop() }
    }

    var header: some View {
        @Bindable var model = browser
        return HStack(spacing: 13) {
            if browser.selected != nil || browser.section == .search {
                Tool(icon: "chevron.left", label: "返回") { browser.back() }
            }
            Text(browser.selected == nil ? browser.section.rawValue : "番剧详情")
                .font(.system(size: 23, weight: .bold)).lineLimit(1)
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.dim)
                TextField("搜索番剧或粘贴详情链接", text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 14))
                    .focused($searchFocused)
                    .accessibilityLabel("搜索番剧")
                    .onSubmit { searchFocused = false; browser.search() }
                if browser.query.isEmpty {
                    Text("⌘ F").font(.caption).foregroundStyle(Theme.dim)
                } else {
                    Button {
                        browser.query = ""
                        if browser.section == .search { browser.navigate(.browse) }
                        searchFocused = true
                    } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.dim) }
                    .buttonStyle(.plain).accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 12).frame(width: 274, height: 35)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(searchFocused ? Theme.key : Theme.line, lineWidth: 1))
            Tool(icon: sync.busy ? "arrow.triangle.2.circlepath.icloud" : (sync.enabled ? "checkmark.icloud" : "icloud"),
                 label: "跨端同步") { pairing = true }
            if browser.selected == nil && [.browse, .search].contains(browser.section) {
                Tool(icon: "arrow.clockwise", label: "重新加载", action: browser.reloadResults).keyboardShortcut("r")
            } else if browser.section == .calendar && browser.selected == nil {
                Tool(icon: "arrow.clockwise", label: "刷新时间表", action: browser.reloadSchedule).keyboardShortcut("r")
            } else if browser.section == .discover && browser.selected == nil {
                Tool(icon: "arrow.clockwise", label: "刷新首页") { browser.reloadHome() }.keyboardShortcut("r")
            }
        }.padding(.horizontal, 28).padding(.top, 8).frame(height: 82)
    }
}

struct Sidebar: View {
    @Environment(Updates.self) private var updates
    @Environment(Browser.self) private var browser
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                Image(systemName: "play.fill").font(.system(size: 15, weight: .black))
                    .foregroundStyle(.white).padding(.leading, 2).frame(width: 32, height: 32)
                    .background(Theme.action, in: RoundedRectangle(cornerRadius: 11))
                Text("Animius").font(.system(size: 21, weight: .bold, design: .rounded))
            }.padding(.leading, 8).padding(.top, 49).padding(.bottom, 26)
            SidebarItem(destination: .browse)
            SidebarItem(destination: .calendar)
            SidebarItem(destination: .discover)
            Text("资料库").font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.dim).padding(.leading, 13).padding(.top, 24).padding(.bottom, 5)
            SidebarItem(destination: .favorites)
            SidebarItem(destination: .history)
            SidebarItem(destination: .downloads)
            Spacer()
            ThemeMenu()
            Button { updates.check(browser: browser) } label: {
                HStack(spacing: 8) {
                    Image(systemName: updates.ready == nil ? "arrow.triangle.2.circlepath" : "arrow.down.circle.fill")
                    Text(updates.label).lineLimit(1)
                    if updates.ready == nil && !updates.checking {
                        Spacer(minLength: 0)
                        Text("v" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"))
                            .font(.caption2).fixedSize()
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(updates.ready == nil ? Theme.dim : Theme.key)
                .padding(.horizontal, 11).padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(updates.checking || updates.installing)
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up").font(.system(size: 13))
                Menu {
                    ForEach([false, true], id: \.self) { web in
                        SwiftUI.Section(web ? "原站播放" : "应用内播放") {
                            ForEach(Provider.allCases.filter { $0.playsOnSite == web }, id: \.self) { site in
                                Button { browser.changeSource(site) } label: {
                                    if site == browser.provider { Label(site.rawValue, systemImage: "checkmark") }
                                    else { Text(site.rawValue) }
                                }
                            }
                        }
                    }
                } label: { Text(browser.provider.rawValue).font(.system(size: 13, weight: .medium)) }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("切换数据源 " + browser.provider.rawValue)
                Spacer(minLength: 0)
            }.foregroundStyle(Theme.dim).padding(.horizontal, 11).padding(.bottom, 21)
        }
        .padding(.horizontal, 13).frame(width: 180).frame(maxHeight: .infinity)
        .background(Theme.panel)
    }
}

private struct SidebarItem: View {
    @Environment(Browser.self) private var browser
    let destination: Section
    @State private var hovered = false
    var body: some View {
        let active = browser.section == destination
        Button { browser.navigate(destination) } label: {
            HStack(spacing: 11) {
                Image(systemName: destination.icon).font(.system(size: 16)).frame(width: 21)
                Text(destination.rawValue).font(.system(size: 14, weight: active ? .semibold : .medium))
                Spacer(minLength: 0)
                if destination == .favorites && !browser.library.favorites.isEmpty {
                    Text("\(browser.library.favorites.count)").font(.caption)
                } else if destination == .downloads && !browser.downloads.items.isEmpty {
                    Text("\(browser.downloads.items.count)").font(.caption)
                }
            }
            .padding(.horizontal, 12).frame(height: 41)
            .foregroundStyle(active ? Theme.key : Theme.ink.opacity(0.86))
            .background(active ? Theme.key.opacity(0.095) : Theme.ink.opacity(hovered ? 0.06 : 0),
                        in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
    }
}
