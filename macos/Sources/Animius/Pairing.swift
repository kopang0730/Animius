import AnimiusCore
import SwiftUI
import CoreImage.CIFilterBuiltins
import Security

@MainActor @Observable
final class LibrarySync {
    private(set) var enabled = UserDefaults.standard.bool(forKey: "librarySyncEnabled")
    private(set) var busy = false
    private(set) var status = ""
    private(set) var account: SyncAccount?
    private var pending = false
    @ObservationIgnored private var job: Task<Void, Never>?

    private func keychain() throws -> SyncAccount {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.kopang0730.Animius.library-sync", kSecAttrAccount: "owner",
            kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { throw SyncError.pairing }
        return try SyncAccount(String(decoding: data, as: UTF8.self))
    }

    func watch(_ library: Library) async {
        library.onLocalChange = { [weak self, weak library] in
            if let library { self?.sync(library) }
        }
        if enabled { connect(library) }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            if NSApp.isActive && !busy { sync(library) }
        }
    }

    func connect(_ library: Library) {
        do {
            account = try keychain()
            enabled = true
            UserDefaults.standard.set(true, forKey: "librarySyncEnabled")
            sync(library)
        } catch {
            enabled = false
            UserDefaults.standard.set(false, forKey: "librarySyncEnabled")
            status = "未能读取本机配对码。请允许访问钥匙串，或先按部署指南配置个人服务。"
        }
    }

    func disconnect() {
        job?.cancel()
        job = nil
        enabled = false
        busy = false
        pending = false
        account = nil
        UserDefaults.standard.set(false, forKey: "librarySyncEnabled")
        status = "已暂停同步，本机记录和钥匙串中的配对码仍保留。"
    }

    func sync(_ library: Library) {
        guard enabled, let account else { return }
        if busy { pending = true; return }
        busy = true
        job = Task {
            repeat {
                pending = false
                do {
                    let result = try await account.exchange(library.snapshot())
                    try Task.checkCancellation()
                    try library.apply(result)
                    status = "上次同步 " + Date.now.formatted(date: .omitted, time: .standard)
                } catch {
                    guard !Task.isCancelled else { return }
                    status = (error as? SyncError ?? .unavailable).localizedDescription
                    break
                }
            } while pending && !Task.isCancelled
            if !Task.isCancelled { busy = false }
        }
    }
}

struct PairingSheet: View {
    @Environment(Browser.self) private var browser
    @Environment(LibrarySync.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @State private var reveal = false
    private func qr(_ code: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage?.transformed(by: .init(scaleX: 6, y: 6)) else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Label("跨端同步", systemImage: "icloud").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("用 Android 接着看").font(.headline)
            Text("配对后，Silisili 和 AGE 的收藏、线路、集数和播放进度会自动合并。取消收藏、删除历史也会同步。下载文件留在原设备。")
                .foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            if let account = sync.account, sync.enabled {
                Text("在 Android 打开「时间表」→ 时钟图标 →「播放记录」→ 云朵图标 →「扫描 Mac 配对码」，核对服务地址后点「配对并合并」。")
                    .fixedSize(horizontal: false, vertical: true)
                Text(account.host).font(.caption.monospaced()).foregroundStyle(Theme.dim)
                if reveal {
                    HStack {
                        Spacer()
                        if let image = qr(account.code) {
                            Image(decorative: image, scale: 1).interpolation(.none).resizable().frame(width: 194, height: 194)
                                .padding(18).background(.white)
                        }
                        Spacer()
                    }
                    Text("持有配对码就能读取和修改资料库。请勿分享或截屏。").foregroundStyle(.orange).font(.caption)
                }
                HStack {
                    Button(reveal ? "隐藏配对码" : "显示配对码") { reveal.toggle() }
                    if reveal {
                        Button("复制配对码") {
                            let pasteboard = NSPasteboard.general
                            pasteboard.clearContents()
                            pasteboard.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
                            pasteboard.setString(account.code, forType: .string)
                            let count = pasteboard.changeCount
                            Task {
                                try? await Task.sleep(for: .seconds(60))
                                if pasteboard.changeCount == count { pasteboard.clearContents() }
                            }
                        }
                    }
                    Spacer()
                    Button("立即同步") { sync.sync(browser.library) }.disabled(sync.busy)
                }
                Button("暂停同步") { reveal = false; sync.disconnect() }.foregroundStyle(.secondary)
            } else {
                Text("首次启用会把本机记录加密后上传至个人同步服务。配对码保存在这台 Mac 的钥匙串中。")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("启用本机同步") { sync.connect(browser.library) }.buttonStyle(ActionStyle(primary: true))
                    Spacer()
                    Link("个人服务部署指南", destination: URL(string: "https://github.com/kopang0730/Animius/blob/main/sync/README.md")!)
                }
            }
            if sync.busy || !sync.status.isEmpty {
                Text(sync.busy ? "正在同步…" : sync.status).font(.callout).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24).frame(width: 462).background(Theme.canvas).foregroundStyle(Theme.ink)
    }
}
