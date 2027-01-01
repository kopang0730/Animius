import SwiftUI
import AVFoundation
import AnimiusCore

struct PlayerPane: View {
    @Environment(Browser.self) private var browser
    @State private var listVisible = false
    @State private var comments = CommentModel()
    @State private var commentsVisible = false
    @State private var visible = true
    @State private var fullScreen = false
    @State private var fill = false
    @State private var dragging = false
    @State private var hideTask: Task<Void, Never>?
    private var playback: Playback { browser.playback }

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Color.black
                VideoSurface(player: playback.player, fill: fill, activity: reveal, keyboard: handle)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2, perform: toggleFullScreen)
                    .onTapGesture { if listVisible { listVisible = false } else { togglePlay() } }

                if comments.enabled, !comments.lines.isEmpty, !playback.waiting, playback.problem == nil {
                    CommentOverlay(player: playback.player, lines: comments.lines)
                }
                if let message = playback.problem {
                    VStack(spacing: 13) {
                        Image(systemName: "exclamationmark.circle").font(.largeTitle)
                        Text("本集加载失败").font(.title3.bold())
                        Text(message).foregroundStyle(.white.opacity(0.8))
                        HStack {
                            Button("重新播放") { if let ep = playback.episode { browser.play(ep) } }
                                .buttonStyle(ActionStyle(primary: true))
                            Button("选择其他剧集或线路") { listVisible = true }.buttonStyle(ActionStyle())
                        }
                    }
                } else if playback.waiting {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text(playback.retrying ? "正在重新获取播放地址" : "正在加载 \(playback.episode?.name ?? "")")
                    }.allowsHitTesting(false)
                }
                VStack(spacing: 0) {
                    header
                    Spacer(minLength: 0)
                    if !playback.waiting && playback.problem == nil {
                        Transport(player: playback.player, fullScreen: fullScreen, fill: $fill, dragging: $dragging,
                                  visible: visible, play: togglePlay, fullscreen: toggleFullScreen)
                            .id(playback.episode?.id)
                    }
                }
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible).accessibilityHidden(!visible)
            }
            .foregroundStyle(.white).environment(\.colorScheme, .dark)
            if listVisible {
                ScrollView { Episodes(compact: true).padding(16) }
                    .frame(width: 290).background(Theme.canvas)
            }
        }
        .background(.black).ignoresSafeArea()
        .onAppear { fullScreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) == true; reveal() }
        .onDisappear { comments.cancel(); hideTask?.cancel(); NSCursor.setHiddenUntilMouseMoves(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            fullScreen = true
            listVisible = false
            reveal()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            fullScreen = false
            reveal()
        }
        .onChange(of: commentsVisible) { _, _ in reveal() }
        .onChange(of: playback.episode, initial: true) { _, active in
            comments.change(active, title: browser.details?.show.title ?? "")
            if let active, let index = browser.details?.tracks.firstIndex(where: { $0.contains(active) }) {
                browser.track = index
                listVisible = false
            }
        }
        .onChange(of: playback.waiting) { _, _ in reveal() }
        .onChange(of: dragging) { _, _ in reveal() }
        .onChange(of: listVisible) { _, _ in reveal() }
    }

    private var header: some View {
        let ep = playback.episode
        let list = browser.details?.tracks.first(where: { $0.contains { $0.id == ep?.id } }) ?? []
        let position = list.firstIndex { $0.id == ep?.id }
        return HStack(spacing: 12) {
            Tool(icon: "chevron.left", label: "返回详情", onVideo: true) { browser.back() }
            Text(browser.details?.show.title ?? "").font(.system(size: 16, weight: .semibold)).lineLimit(1)
            Text(ep?.name ?? "").font(.system(size: 14)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
            Spacer()
            Tool(icon: "backward.end.fill", label: "上一集", onVideo: true) {
                if let i = position, i > 0 { browser.play(list[i - 1]) }
            }.disabled((position ?? 0) == 0)
            Tool(icon: "forward.end.fill", label: "下一集", onVideo: true) {
                if let i = position, i + 1 < list.count { browser.play(list[i + 1]) }
            }.disabled((position ?? 0) + 1 >= list.count)
            Tool(icon: comments.enabled ? "text.bubble.fill" : "text.bubble", label: "弹幕设置", onVideo: true) {
                commentsVisible.toggle()
            }
            .popover(isPresented: $commentsVisible, arrowEdge: .bottom) {
                CommentSettings(model: comments)
                    .foregroundStyle(Theme.ink).background(Theme.panel).tint(Theme.key)
                    .environment(\.colorScheme, .light)
                    .onExitCommand { commentsVisible = false }
            }
            if let ep, let show = browser.details?.show {
                DownloadButton(show: show, episode: ep, onVideo: true)
                ExternalMenu(episode: ep, onVideo: true)
            }
            Tool(icon: "list.bullet", label: "显示或隐藏选集", onVideo: true) { listVisible.toggle() }
        }
        .padding(.leading, fullScreen ? 24 : 85).padding(.trailing, 20).padding(.bottom, 18).frame(height: 90)
        .background(LinearGradient(colors: [.black.opacity(0.84), .clear], startPoint: .top, endPoint: .bottom))
    }

    // Only user input resets the timer. Playback ticks and hit-testing changes must never wake the HUD.
    private func reveal() {
        hideTask?.cancel()
        if !visible { NSCursor.setHiddenUntilMouseMoves(false); visible = true }
        guard !listVisible, !commentsVisible, !dragging, !playback.waiting, playback.problem == nil else { return }
        hideTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            withAnimation(.easeOut(duration: 0.18)) { visible = false }
            if fullScreen && NSApp.isActive { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }

    private func toggleFullScreen() {
        listVisible = false
        NSApp.keyWindow?.toggleFullScreen(nil)
        reveal()
    }

    private func togglePlay() {
        guard !playback.waiting, playback.problem == nil else { return }
        let player = playback.player
        if player.timeControlStatus == .paused {
            if let total = player.currentItem?.duration.seconds, player.currentTime().seconds >= total - 0.15 {
                player.seek(to: .zero)
            }
            player.play()
        } else { player.pause() }
        reveal()
    }

    private func handle(_ code: UInt16) -> Bool {
        if commentsVisible {
            if code == 53 { commentsVisible = false; return true }
            return false
        }
        switch code {
        case 53:
            if listVisible { listVisible = false } else { browser.exitPlayer() }
        case 3: toggleFullScreen() // F
        case 49: togglePlay()
        case 123, 124:
            let player = playback.player
            guard !playback.waiting, let total = player.currentItem?.duration.seconds, total.isFinite else { return false }
            let at = max(0, min(total, player.currentTime().seconds + (code == 123 ? -10 : 10)))
            player.seek(to: CMTime(seconds: at, preferredTimescale: 600))
            reveal()
        default: return false
        }
        return true
    }
}

/// A single video layer fills the content area in both window modes. No second AVKit full-screen window.
private struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer
    let fill: Bool
    let activity: () -> Void
    let keyboard: (UInt16) -> Bool

    final class Surface: NSView {
        let video = AVPlayerLayer()
        var monitor: Any?
        private var restoreMouseEvents = false
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if restoreMouseEvents { window?.acceptsMouseMovedEvents = false }
            restoreMouseEvents = false
            super.viewWillMove(toWindow: newWindow)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window, !window.acceptsMouseMovedEvents {
                restoreMouseEvents = true
                window.acceptsMouseMovedEvents = true
            }
        }
        var activity: (() -> Void)?
        var keyboard: ((UInt16) -> Bool)?
        override func makeBackingLayer() -> CALayer { video }

        func start() {
            wantsLayer = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .keyDown]) { [weak self] event in
                guard let self, let window, window === event.window, window.isKeyWindow else { return event }
                if event.type == .keyDown {
                    if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                       keyboard?(event.keyCode) == true { return nil }
                } else if bounds.contains(convert(event.locationInWindow, from: nil)) { activity?() }
                return event
            }
        }
    }
    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.start()
        view.video.player = player
        return view
    }
    func updateNSView(_ view: Surface, context: Context) {
        view.video.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        view.activity = activity
        view.keyboard = keyboard
    }
    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
        view.video.player = nil
        view.activity = nil
        view.keyboard = nil
    }
}
