import SwiftUI
import AnimiusCore

@MainActor @Observable
final class Updates {
    var checking = false
    var installing = false
    var message: String?
    var ask = false
    private(set) var ready: UpdateDownload?
    private var deferred = false
    @ObservationIgnored private var task: Task<Void, Never>?
    private let bundle = Bundle.main
    private let interval: TimeInterval = 6 * 3600
    private let lastCheck = "update.lastSuccessfulCheck"
    private var cache: URL {
        URL.cachesDirectory.appending(path: bundle.bundleIdentifier ?? "Animius").appending(path: "Updates")
    }
    private var version: AppVersion? {
        AppVersion(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    }
    private var key: String { bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "" }

    var label: String {
        if checking { return "正在检查更新…" }
        if installing { return "正在安装…" }
        if let ready { return "更新至 \(ready.version.text)" }
        return "检查更新"
    }

    func watch(browser: Browser) async {
        while !Task.isCancelled {
            let enabled = UserDefaults.standard.object(forKey: "automaticUpdates") as? Bool ?? true
            let elapsed = Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: lastCheck)
            if enabled && (elapsed >= interval || elapsed < 0) { check(browser: browser, automatic: true) }
            do { try await Task.sleep(for: .seconds(900)) } catch { return }
        }
    }

    func stoppedPlayback() {
        if deferred && ready != nil && !installing { deferred = false; ask = true }
    }

    func check(browser: Browser, automatic: Bool = false) {
        guard !checking, !installing else { return }
        if !automatic && ready != nil { deferred = false; ask = true; return }
        guard let version, !key.isEmpty else {
            if !automatic { message = "请从完整的 Animius 应用包检查更新。" }
            return
        }
        checking = true
        task = Task {
            defer { checking = false }
            do {
                let previous = ready?.version
                let result = try await UpdateDownload.check(installed: version, key: key, cache: cache, load: loader)
                try Task.checkCancellation()
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheck)
                ready = result
                if let result {
                    guard !automatic || result.version != previous else { return }
                    deferred = automatic && browser.playback.episode != nil
                    ask = !deferred
                } else {
                    if !automatic { message = "当前版本为 \(version.text)，暂未发现更新的 Mac 正式版。" }
                    try? FileManager.default.removeItem(at: cache.appending(path: "pending.zip"))
                }
            } catch {
                if !automatic && !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private var loader: UpdateDownload.Loader {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["ANIMIUS_TEST_RELEASES"],
           bundle.bundleIdentifier?.hasSuffix(".FiltersQA") == true {
            return { url, _ in
                let name = url == Release.endpoint ? "releases.json" : url.lastPathComponent
                return try Data(contentsOf: URL(filePath: path).appending(path: name))
            }
        }
        #endif
        return UpdateDownload.fetch
    }

    func confirm(browser: Browser) {
        guard let update = ready, !installing, let current = version, let id = bundle.bundleIdentifier else { return }
        installing = true
        let target = bundle.bundleURL, publicKey = key
        Task {
            do {
                let install = try await Task.detached(priority: .userInitiated) {
                    try Installation(update, target: target, current: current, identifier: id, key: publicKey)
                }.value
                let player = browser.playback.player
                let resume = player.rate != 0
                player.pause()
                browser.playback.checkpoint()
                do {
                    try await install.install { try await Self.relaunch($0) }
                } catch {
                    if resume { player.play() }
                    throw error
                }
                try? FileManager.default.removeItem(at: cache.appending(path: "pending.zip"))
                NSApp.terminate(nil)
            } catch {
                installing = false
                message = error.localizedDescription
            }
        }
    }

    private static func relaunch(_ app: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = true
        #if DEBUG
        if Bundle.main.bundleIdentifier?.hasSuffix(".FiltersQA") == true {
            config.environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("ANIMIUS_TEST_") }
            config.arguments = ["-startMuted", "YES"]
        }
        #endif
        let process = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
        guard process.processIdentifier != ProcessInfo.processInfo.processIdentifier else { throw UpdateFailure.launch }
        for _ in 0..<100 {
            if process.isTerminated { throw UpdateFailure.launch }
            if process.isFinishedLaunching { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        if !process.isTerminated { process.terminate() }
        throw UpdateFailure.launch
    }
}

struct UpdatePrompts: ViewModifier {
    @Environment(Updates.self) private var updates
    @Environment(Browser.self) private var browser

    func body(content: Content) -> some View {
        @Bindable var state = updates
        content
            .disabled(updates.installing)
            .overlay {
                if updates.installing {
                    Waiting(label: "正在验证并安装更新…").background(Theme.canvas.opacity(0.96))
                }
            }
            .task { await updates.watch(browser: browser) }
            .onChange(of: browser.playback.episode) { _, item in
                if item == nil { updates.stoppedPlayback() }
            }
            .alert("更新至 Animius \(updates.ready?.version.text ?? "")？", isPresented: $state.ask) {
                Button("稍后", role: .cancel) {}
                Button("安装并重启") { updates.confirm(browser: browser) }
            } message: {
                Text("新版已下载，发布签名校验通过。安装将保存当前播放进度并重新打开应用。选择「稍后」可在侧栏再次打开，退出时不会自动安装。")
            }
            .alert("软件更新", isPresented: Binding(get: { updates.message != nil },
                                                 set: { if !$0 { updates.message = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(updates.message ?? "") }
    }
}
