import SwiftUI
import Observation

@MainActor @Observable
final class Palette {
    enum Choice: String, CaseIterable {
        case artwork = "跟随番剧海报", coral = "珊瑚红", ocean = "海蓝", pine = "松绿", violet = "紫藤"
    }
    var choice = Choice(rawValue: UserDefaults.standard.string(forKey: "accent") ?? "") ?? .artwork {
        didSet { UserDefaults.standard.set(choice.rawValue, forKey: "accent") }
    }
    private var artwork: Color?
    private let coral = Color(red: 0.78, green: 0.20, blue: 0.22)
    var current: Color {
        switch choice {
        case .artwork: artwork ?? coral
        case .coral: coral
        case .ocean: Color(red: 0.11, green: 0.37, blue: 0.69)
        case .pine: Color(red: 0.05, green: 0.44, blue: 0.36)
        case .violet: Color(red: 0.42, green: 0.25, blue: 0.74)
        }
    }

    func update(poster: URL?) async {
        artwork = nil
        guard let poster, let image = await Artwork.shared.fetch(poster), !Task.isCancelled else { return }
        // Choose a prominent saturated hue, then limit brightness to keep text legible on white.
        let n = 24
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        bytes.withUnsafeMutableBytes { pixels in
            let context = CGContext(data: pixels.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                    bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.interpolationQuality = .medium
            context?.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var votes = Array(repeating: CGFloat(0), count: 24)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let color = NSColor(srgbRed: CGFloat(bytes[i]) / 255, green: CGFloat(bytes[i+1]) / 255,
                                blue: CGFloat(bytes[i+2]) / 255, alpha: 1)
            if color.brightnessComponent > 0.22 && color.saturationComponent > 0.2 {
                votes[min(23, Int(color.hueComponent * 24))] += color.saturationComponent
            }
        }
        guard let peak = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[peak] > 0 else { return }
        let hue = (Double(peak) + 0.5) / 24.0
        let brightness: Double = (0.09...0.5).contains(hue) ? 0.44 : 0.66
        artwork = Color(hue: hue, saturation: 0.78, brightness: brightness)
    }
}

struct ThemeMenu: View {
    var body: some View {
        Menu {
            ForEach(Palette.Choice.allCases, id: \.self) { item in
                Button { Theme.palette.choice = item } label: {
                    if Theme.palette.choice == item { Label(item.rawValue, systemImage: "checkmark") }
                    else { Text(item.rawValue) }
                }
            }
        } label: {
            Label("浅色主题", systemImage: "paintpalette.fill").font(.system(size: 13, weight: .medium))
        }
        .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 11).padding(.bottom, 3)
        .help("强调色 · " + Theme.palette.choice.rawValue)
    }
}
