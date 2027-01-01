import SwiftUI
import AnimiusCore

struct CoverStrip: View {
    let title: String
    let shows: [Show]
    let width: CGFloat
    var body: some View {
        let visible = max(1, Int((width + 16) / 149))
        let itemWidth = (width - 16 * CGFloat(visible - 1)) / CGFloat(visible)
        if !shows.isEmpty {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Text(title).font(.system(size: 19, weight: .bold))
                        Spacer()
                        if visible < shows.count {
                            nav("chevron.left", "查看最前的\(title)") {
                                withAnimation { proxy.scrollTo(shows[0].id, anchor: .leading) }
                            }
                            nav("chevron.right", "查看更多\(title)") {
                                withAnimation { proxy.scrollTo(shows[shows.count-1].id, anchor: .trailing) }
                            }
                        }
                    }.padding(.top, 7)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(shows) { item in
                                CoverCard(show: item).frame(width: itemWidth).id(item.id)
                            }
                        }.scrollTargetLayout()
                    }.scrollTargetBehavior(.viewAligned)
                }
            }
        }
    }

    private func nav(_ icon: String, _ message: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 24).background(Theme.line, in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(message).help(message)
    }
}

struct SearchCard: View {
    @Environment(Browser.self) private var browser
    let show: Show
    @State private var hover = false
    var body: some View {
        Button { browser.open(show) } label: {
            HStack(alignment: .top, spacing: 16) {
                Art(show: show).frame(width: 122, height: 173).clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 10) {
                    Text(show.title).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                        .foregroundStyle(hover ? Theme.key : Theme.ink)
                    if !show.subtitle.isEmpty { Text(show.subtitle).font(.callout).foregroundStyle(Theme.dim).lineLimit(1) }
                    Text(show.summary).font(.system(size: 13)).lineLimit(3).lineSpacing(4).foregroundStyle(Theme.dim)
                    Spacer(minLength: 2)
                    HStack(spacing: 5) {
                        Text(show.source.rawValue + (show.source.playsOnSite ? " · 原站播放" : " · 查看详情")).font(.system(size: 13, weight: .medium))
                        Image(systemName: "chevron.right").font(.caption)
                    }.foregroundStyle(Theme.key)
                }.padding(.vertical, 5)
                Spacer(minLength: 0)
            }.padding(12).frame(maxWidth: .infinity).frame(height: 197)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(hover ? Theme.key : Theme.line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityLabel(show.title)
    }
}
