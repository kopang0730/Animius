import AnimiusCore
import SwiftUI
import CoreImage.CIFilterBuiltins

@MainActor @Observable
final class LibrarySync {
    private(set) var enabled = UserDefaults.standard.bool(forKey: "librarySyncEnabled")
    private(set) var busy = false
    private(set) var status = ""
    private(set) var account: SyncAccount?
    private var pending = false
    @ObservationIgnored private var job: Task<Void, Never>?

    private let keychain = PairingKeychain()
    private(set) var needsImport = false

    func readPairing() -> SyncAccount? {
        do {
            let value = try keychain.read()
            needsImport = false
            status = ""
            return value
        } catch {
            if case PairingKeychainError.missing = error { needsImport = true }
            status = error.localizedDescription
            return nil
        }
    }

    func importPairing(_ value: SyncAccount) {
        guard !enabled, !busy else { return }
        busy = true
        status = ""
        job = Task {
            defer { busy = false }
            do {
                try await value.verifyPairing()
                try Task.checkCancellation()
                try keychain.save(value)
                needsImport = false
                status = "配对码已验证并存入登录钥匙串。点击「启用本机同步」后才会合并资料库。"
            } catch let error as PairingKeychainError {
                status = error.localizedDescription
            } catch {
                if !Task.isCancelled {
                    status = (error as? SyncError ?? .unavailable).localizedDescription
                }
            }
        }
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
        guard !busy else { return }
        account = readPairing()
        enabled = account != nil
        UserDefaults.standard.set(enabled, forKey: "librarySyncEnabled")
        if enabled { sync(library) }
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
                    for extended in [false, true] {
                        let result = try await account.exchange(library.snapshot(), extended: extended)
                        try Task.checkCancellation()
                        try library.apply(result)
                    }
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
    @State private var importing = false
    @State private var input = ""
    @State private var copied = false
    @State private var copiedHost = ""
    private var candidate: SyncAccount? { try? SyncAccount(input) }

    private func copyCode(_ account: SyncAccount) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        pasteboard.setString(account.code, forType: .string)
        copiedHost = account.host
        copied = true
        let count = pasteboard.changeCount
        Task {
            try? await Task.sleep(for: .seconds(60))
            if pasteboard.changeCount == count { pasteboard.clearContents() }
            if copiedHost == account.host { copied = false }
        }
    }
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
            Text("在 Mac 和 Android 之间接着看").font(.headline)
            Text("配对后，Silisili、AGE、GiriGiri、AnimeX 和青空次元的收藏、集数和观看进度会同步到 Mac、Windows 和 Android。取消收藏和删除历史也会同步。下载文件留在本机。")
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
                        Button(copied ? "已复制，60 秒后清除" : "复制配对码") { copyCode(account) }
                    }
                    Spacer()
                    Button("立即同步") { sync.sync(browser.library) }.disabled(sync.busy)
                }
                Button("暂停同步") { reveal = false; sync.disconnect() }.foregroundStyle(.secondary)
            } else if importing {
                Text("在原 Mac 的「跨端同步」中点「复制配对码」。请通过自己的密码管理器传递，不要发到聊天中。")
                    .fixedSize(horizontal: false, vertical: true)
                SecureField("粘贴完整配对码", text: $input)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                if let candidate {
                    Text("服务地址  " + candidate.host).font(.callout.monospaced()).textSelection(.enabled)
                } else if !input.isEmpty {
                    Text("配对码格式有误，请重新复制完整内容。").foregroundStyle(.red)
                }
                Text("请核对地址与原 Mac 一致。验证只会读取远端资料库，不会上传本机记录。")
                    .foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("验证并保存") {
                        guard let candidate else { return }
                        input = ""
                        importing = false
                        sync.importPairing(candidate)
                    }.buttonStyle(ActionStyle(primary: true)).disabled(candidate == nil || sync.busy)
                    Button("取消") { input = ""; importing = false }
                }
            } else {
                Text("首次启用会把本机记录加密后上传。换了 Mac 或系统用户，请先从原 Mac 导入配对码。")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("启用本机同步") { sync.connect(browser.library) }.buttonStyle(ActionStyle(primary: true))
                    Button("导入配对码") { importing = true; copied = false }
                    if !sync.needsImport {
                        Button(copied ? "已复制" : "复制配对码") {
                            if let value = sync.readPairing() { copyCode(value) }
                        }
                    }
                }.disabled(sync.busy)
                if copied {
                    Text("服务地址  " + copiedHost).font(.caption.monospaced()).textSelection(.enabled)
                    Text("配对码已复制，60 秒后清除。请勿转发。").font(.caption)
                }
                Link("个人服务部署指南", destination: URL(string: "https://github.com/kopang0730/Animius/blob/main/sync/README.md")!)
                    .font(.caption)
            }
            if !importing && (sync.busy || !sync.status.isEmpty) {
                Text(sync.busy ? (sync.enabled ? "正在同步…" : "正在验证配对码…") : sync.status).font(.callout).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24).frame(width: 462).background(Theme.canvas).foregroundStyle(Theme.ink)
    }
}
