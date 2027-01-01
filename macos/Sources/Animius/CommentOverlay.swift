import SwiftUI
import AVFoundation
import AnimiusCore
import UniformTypeIdentifiers

@MainActor @Observable final class CommentModel {
    var enabled = false
    var lines = [Comment]()
    var status = "开启后按番名、集数匹配 B 站弹幕。"
    var episode: Episode?
    var title = ""
    var manualCID = ""
    @ObservationIgnored private var load: Task<Void, Never>?
    private var custom = false

    func change(_ item: Episode?, title: String) {
        guard episode != item else { return }
        load?.cancel()
        lines = []
        manualCID = ""
        if custom { enabled = false }
        custom = false
        episode = item
        self.title = title
        if enabled { automatic() }
        else { status = "开启后按番名、集数匹配 B 站弹幕。" }
    }

    func automatic() {
        custom = false
        guard let episode else { return }
        fetch { [title] in try await CommentSource.shared.load(title: title, episode: episode.name) }
    }

    func loadCID() {
        guard let cid = Int(manualCID), cid > 0 else { return }
        custom = true
        fetch { try await CommentSource.shared.load(cid: cid) }
    }

    func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.xml]
        panel.prompt = "导入弹幕"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        custom = true
        fetch { try await CommentSource.shared.file(url) }
    }

    func cancel() { load?.cancel() }

    private func fetch(_ operation: @escaping @Sendable () async throws -> [Comment]) {
        load?.cancel()
        enabled = true
        lines = []
        status = "正在读取弹幕…"
        load = Task {
            do {
                let data = try await operation()
                guard !Task.isCancelled else { return }
                lines = data
                status = "已载入 \(data.count) 条弹幕"
            } catch {
                if !Task.isCancelled { status = error.localizedDescription }
            }
        }
    }
}

struct CommentSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: CommentModel
    @AppStorage("commentAlpha") private var opacity = 0.86
    @AppStorage("commentSize") private var size = 21.0
    @AppStorage("commentOffset") private var offset = 0.0
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Toggle("显示弹幕", isOn: Binding(get: { model.enabled }, set: { value in
                    model.enabled = value
                    if !value { model.cancel() }
                    else if model.lines.isEmpty { model.automatic() }
                })).toggleStyle(.switch).font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim).accessibilityLabel("关闭弹幕设置")
            }
            Text(model.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("在线匹配") { model.automatic() }
                Button("导入 XML…") { model.pick() }
            }
            HStack {
                TextField("输入 B 站 CID", text: $model.manualCID)
                Button("载入") { model.loadCID() }.disabled((Int(model.manualCID) ?? 0) < 1)
            }
            Divider()
            HStack { Text("透明度"); Slider(value: $opacity, in: 0.25...1) }
            HStack { Text("字号"); Slider(value: $size, in: 15...34, step: 1) }
            HStack {
                Stepper("弹幕延时 \(offset, specifier: "%+.1f") 秒", value: $offset, in: -120...120, step: 0.5)
                Spacer()
                Button("归零") { offset = 0 }
            }
            Text("索引来自 bangumi-data · CC BY 4.0\n在线匹配会请求 GitHub 和哔哩哔哩。").font(.caption).foregroundStyle(.secondary)
        }.frame(width: 255).padding(18)
    }
}

struct CommentOverlay: View {
    let player: AVPlayer
    let lines: [Comment]
    @AppStorage("commentAlpha") private var opacity = 0.86
    @AppStorage("commentSize") private var size = 21.0
    @AppStorage("commentOffset") private var offset = 0.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let clock = player.currentTime().seconds - offset
            Canvas { context, bounds in
                guard clock.isFinite && clock >= 0 else { return }
                // Select the visible time window from playback time on every frame. Pausing,
                // seeking and changing playback rate need no independent animation clock.
                let duration = 8.0
                var low = 0, high = lines.count
                while low < high {
                    let mid = (low + high) / 2
                    if lines[mid].time < clock - duration { low = mid + 1 } else { high = mid }
                }
                let lanes = max(1, min(12, Int(bounds.height * 0.48 / (size + 7))))
                context.addFilter(.shadow(color: .black, radius: 1.5, x: 0.6, y: 1))
                context.opacity = opacity
                var right = Array(repeating: CGFloat(-1), count: lanes)
                for i in low..<lines.count {
                    let item = lines[i]
                    if item.time > clock { break }
                    let n = i % lanes
                    let rgb = item.rgb
                    let color = Color(red: Double((rgb >> 16) & 255) / 255,
                                      green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
                    let label = context.resolve(Text(verbatim: item.text).font(.system(size: size, weight: .semibold)).foregroundColor(color))
                    let w = label.measure(in: CGSize(width: 5000, height: size * 2)).width
                    let x = bounds.width - (bounds.width + w) * (clock - item.time) / duration
                    if right[n] >= 0 && x < right[n] + 15 { continue }
                    context.draw(label, at: CGPoint(x: x, y: 28 + CGFloat(n) * (size + 7)), anchor: .topLeading)
                    right[n] = x + w
                }
            }
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}
