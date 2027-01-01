import SwiftUI
import AVFoundation
import AnimiusCore

struct Transport: View {
    let player: AVPlayer
    let fullScreen: Bool
    @Binding var fill: Bool
    @Binding var dragging: Bool
    let visible: Bool
    let play: () -> Void
    let fullscreen: () -> Void
    @State private var scrubbing: Double?
    @State private var volume: Float = 1
    @State private var muted = false
    @State private var speed: Float = 1

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !visible)) { _ in
            let current = player.currentTime().seconds
            let length = player.currentItem?.duration.seconds ?? 0
            let total = length.isFinite && length > 0 ? length : 0
            let shown = scrubbing ?? (current.isFinite ? max(0, min(current, total)) : 0)
            VStack(spacing: 9) {
                HStack(spacing: 14) {
                    Text(clockText(shown))
                    Slider(value: Binding(get: { shown }, set: { scrubbing = $0 }), in: 0...max(1, total)) { moving in
                        dragging = moving
                        if !moving, let target = scrubbing {
                            player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
                            scrubbing = nil
                        }
                    }.disabled(total == 0).accessibilityLabel("播放进度")
                    Text(clockText(total))
                }.font(.system(size: 12, weight: .medium, design: .monospaced))
                HStack(spacing: 13) {
                    let paused = player.timeControlStatus == .paused
                    Tool(icon: paused ? "play.fill" : "pause.fill", label: paused ? "播放" : "暂停", onVideo: true, action: play)
                    Tool(icon: muted || volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                         label: muted ? "取消静音" : "静音", onVideo: true) {
                        muted.toggle()
                        player.isMuted = muted
                    }
                    Slider(value: Binding(get: { muted ? 0 : volume }, set: { value in
                        volume = value
                        player.volume = value
                        muted = value == 0
                        player.isMuted = muted
                    }), in: 0...1) { dragging = $0 }.frame(width: 88).accessibilityLabel("播放音量")
                    Spacer()
                    Menu {
                        ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                            Button {
                                speed = rate
                                player.defaultRate = rate
                                if player.rate != 0 { player.rate = rate }
                            } label: {
                                if rate == speed { Label(label(rate), systemImage: "checkmark") }
                                else { Text(label(rate)) }
                            }
                        }
                    } label: { Text(label(speed)).font(.system(size: 14, weight: .medium)) }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("播放倍速")
                    Tool(icon: fill ? "rectangle.center.inset.filled" : "arrow.up.left.and.down.right.magnifyingglass",
                         label: fill ? "恢复原比例" : "裁切铺满", onVideo: true) { fill.toggle() }
                    Tool(icon: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                         label: fullScreen ? "退出全屏" : "进入全屏", onVideo: true, action: fullscreen)
                }
            }.padding(.horizontal, 26).padding(.bottom, 18).padding(.top, 32)
        }
        .tint(.white)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.84)], startPoint: .top, endPoint: .bottom))
        .onAppear { speed = player.defaultRate; muted = player.isMuted; volume = player.volume }
        .onDisappear { dragging = false }
    }

    private func label(_ rate: Float) -> String { String(format: "%g×", rate) }
}
