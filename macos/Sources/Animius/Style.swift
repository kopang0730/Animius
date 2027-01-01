import SwiftUI
import AnimiusCore
import ImageIO

@MainActor enum Theme {
    static let canvas = Color(red: 0.975, green: 0.978, blue: 0.986)
    static let panel = Color.white
    static let ink = Color(red: 0.11, green: 0.13, blue: 0.18)
    static let dim = Color(red: 0.36, green: 0.39, blue: 0.46)
    static let palette = Palette()
    static var key: Color { palette.current }
    static let line = ink.opacity(0.09)
    static let soft = ink.opacity(0.055)
    static var action: LinearGradient {
        LinearGradient(colors: [key.opacity(0.88), key], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct ActionStyle: ButtonStyle {
    var primary = false
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 14, weight: .semibold))
            .padding(.horizontal, compact ? 14 : 19)
            .frame(height: compact ? 33 : 40)
            .foregroundStyle(primary ? .white : Theme.ink)
            .background {
                if primary { Theme.action } else { Color.white.opacity(0.92) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(primary ? .clear : Theme.line))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .contentShape(Rectangle())
    }
}

struct Tool: View {
    let icon: String
    let label: String
    var selected = false
    var onVideo = false
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .frame(width: 33, height: 33)
                .foregroundStyle(selected ? Theme.key : (onVideo ? .white : Theme.ink))
                .background((onVideo ? Color.white : Theme.ink).opacity(hover ? 0.16 : 0.058), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label).accessibilityLabel(label)
        .onHover { hover = $0 }
    }
}

struct Notice: View {
    let icon: String
    let title: String
    let message: String
    var retry: (() -> Void)?
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 33, weight: .medium)).foregroundStyle(Theme.dim)
            Text(title).font(.system(size: 18, weight: .semibold))
            Text(message).font(.callout).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            if let retry { Button("重试", action: retry).buttonStyle(ActionStyle(compact: true)).padding(.top, 5) }
        }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Waiting: View {
    var label: String
    var body: some View {
        VStack(spacing: 13) {
            ProgressView().controlSize(.small)
            Text(label).foregroundStyle(Theme.dim).font(.callout)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Downsample off the main actor, and cap the decoded image cache for long scrolling sessions.
actor Artwork {
    static let shared = Artwork()
    let cache = NSCache<NSURL, CGImage>()
    let session: URLSession
    init() {
        cache.totalCostLimit = 88 * 1024 * 1024
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 22
        config.httpMaximumConnectionsPerHost = 5
        session = URLSession(configuration: config)
    }

    func fetch(_ url: URL) async -> CGImage? {
        guard url.scheme == "https" else { return nil }
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let (data, response) = try? await session.data(from: url), !Task.isCancelled,
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 16_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1440,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        cache.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        return image
    }
}

struct Art: View {
    let show: Show
    var banner = false
    @State private var image: CGImage?
    @State private var failed = false
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [Color(red: 0.92, green: 0.93, blue: 0.97), Color(red: 0.99, green: 0.91, blue: 0.90)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else if failed && !banner {
                    Text(String(show.title.prefix(6))).font(.system(size: 17, weight: .semibold))
                        .multilineTextAlignment(.center).padding(16).foregroundStyle(Theme.dim)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
        .task(id: show.poster) {
            image = nil
            failed = false
            if let url = show.poster {
                let result = await Artwork.shared.fetch(url)
                if !Task.isCancelled { image = result }
            }
            failed = image == nil
        }
        .accessibilityHidden(true)
    }
}
