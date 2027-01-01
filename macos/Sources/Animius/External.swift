import SwiftUI
import AnimiusCore
import AVFoundation
import UniformTypeIdentifiers

struct ExternalMenu: View {
    @Environment(Browser.self) private var browser
    let episode: Episode
    var onVideo = false
    private let players = [("IINA", "com.colliderli.iina"), ("VLC", "org.videolan.vlc"),
                           ("QuickTime Player", "com.apple.QuickTimePlayerX")]

    var body: some View {
        Menu {
            ForEach(players, id: \.1) { name, id in
                if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    Button(name) { open(app) }
                }
            }
            Divider()
            Button("选择其他播放器…") {
                let panel = NSOpenPanel()
                panel.directoryURL = URL(filePath: "/Applications")
                panel.allowedContentTypes = [.application]
                panel.canChooseDirectories = false
                panel.prompt = "用此播放器打开"
                if panel.runModal() == .OK, let app = panel.url { open(app) }
            }
        } label: {
            Image(systemName: browser.externalBusy ? "hourglass" : "arrow.up.forward.app")
                .font(.system(size: 16)).foregroundStyle(onVideo ? .white : Theme.ink)
        }
        .disabled(browser.externalBusy)
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 33, height: 33)
        .background((onVideo ? Color.white : Theme.ink).opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
        .help("在外部播放器中打开").accessibilityLabel("外部播放器")
    }

    private func open(_ app: URL) {
        guard !browser.externalBusy else { return }
        browser.externalBusy = true
        Task {
            defer { browser.externalBusy = false }
            do {
                let url: URL
                if let cached = browser.downloads.local(episode), cached.pathExtension == "mp4" { url = cached }
                else if let source = browser.playback.player.currentItem?.asset as? AVURLAsset,
                        browser.playback.episode == episode, source.url.scheme == "https" { url = source.url }
                else { url = try await browser.catalog.stream(episode) }
                guard url.isFileURL || url.scheme == "https" else { throw SourceError.invalidURL }
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                if browser.playback.episode == episode { browser.playback.player.pause() }
            } catch {
                browser.alert = "外部播放器未能打开此集，请尝试其他播放器或线路。\n" + error.localizedDescription
            }
        }
    }
}
