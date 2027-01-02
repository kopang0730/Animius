import AppKit
import WebKit
import AnimiusCore

/// The original site owns its login and player. Only read a timestamp for the selected episode.
@MainActor
final class SitePlayer: NSObject, NSWindowDelegate, WKNavigationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
    private let web = WKWebView()
    private let label = NSTextField(labelWithString: "")
    private let url: URL
    private let library: Library
    private let show: Show
    private let episode: Episode
    private var job: Task<Void, Never>?
    private var last: Int
    private var editing = false

    init(url: URL, library: Library, show: Show, episode: Episode, restart: Bool) {
        self.url = url
        self.library = library
        self.show = show
        self.episode = episode
        let record = library.entries[show.id]?.progress[episode.id]
        last = Int((record?.position ?? 0) * 1000)
        super.init()
        let browser = NSButton(title: "用浏览器打开", target: self, action: #selector(external))
        let save = NSButton(title: "记进度", target: self, action: #selector(manual))
        let bar = NSStackView(views: [label, NSView(), browser, save])
        bar.edgeInsets = NSEdgeInsets(top: 7, left: 16, bottom: 7, right: 16)
        label.stringValue = last > 0 ? "上次看到 " + clockText(Double(last) / 1000) : "原站播放 · 读到时间后自动记录"
        window.delegate = self
        window.title = show.title + " · " + episode.name
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 540, height: 360)
        window.center()
        let root = NSView()
        window.contentView = root
        for child in [bar, web] as [NSView] {
            root.addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
            child.leadingAnchor.constraint(equalTo: root.leadingAnchor).isActive = true
            child.trailingAnchor.constraint(equalTo: root.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.topAnchor), web.topAnchor.constraint(equalTo: bar.bottomAnchor),
            web.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        web.navigationDelegate = self
        web.load(URLRequest(url: url))
        window.makeKeyAndOrderFront(nil)
        guard let file = Bundle.main.url(forResource: "animius-progress", withExtension: "js"),
              let code = try? String(contentsOf: file, encoding: .utf8),
              let encoded = try? JSONEncoder().encode(url.absoluteString) else {
            label.stringValue = "请使用「记进度」手动记录"
            return
        }
        let resume = restart ? 0 : Int((record?.resume ?? 0) * 1000)
        let script = "\(code)(\(String(decoding: encoded, as: UTF8.self)), \(resume))"
        job = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self else { return }
                guard !editing, let times = try? await web.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient) as? [Int],
                      !Task.isCancelled, !editing, times.count == 2, times[0] != last,
                      times[0] >= 1000, times[0] <= times[1], times[1] <= 864_000_000 else { continue }
                saveTime(times[0], duration: times[1])
            }
        }
    }

    func close() { window.close() }

    func windowWillClose(_ notification: Notification) {
        job?.cancel()
        job = nil
        web.stopLoading()
        web.pauseAllMediaPlayback()
        web.loadHTMLString("", baseURL: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let target = navigationAction.request.url, target.scheme == "https" else { return .cancel }
        if navigationAction.targetFrame?.isMainFrame != false &&
            (target.host != url.host || target.port != url.port) { return .cancel }
        return .allow
    }

    @objc private func external() { NSWorkspace.shared.open(url) }

    private func saveTime(_ ms: Int, duration: Int) {
        last = ms
        library.record(show, episode: episode, position: Double(ms) / 1000, duration: Double(duration) / 1000)
        label.stringValue = library.errorMessage ?? "已记录 " + clockText(Double(ms) / 1000)
    }

    @objc private func manual() {
        editing = true
        defer { editing = false }
        let prompt = NSAlert()
        prompt.messageText = "记录 " + episode.name + " 的进度"
        prompt.informativeText = "原站无法自动读取时间或用浏览器观看时，填入分钟和秒，例如 12:35。"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 26))
        input.stringValue = String(format: "%02d:%02d", last / 60000, last / 1000 % 60)
        prompt.accessoryView = input
        prompt.addButton(withTitle: "保存")
        prompt.addButton(withTitle: "取消")
        prompt.window.initialFirstResponder = input
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        let parts = input.stringValue.replacingOccurrences(of: "：", with: ":").split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Int(parts[1]),
              (0..<14400).contains(minutes), (0..<60).contains(seconds), minutes + seconds > 0 else {
            label.stringValue = "时间无效，请按 12:35 的格式填写"
            return
        }
        saveTime((minutes * 60 + seconds) * 1000, duration: 0)
    }
}
