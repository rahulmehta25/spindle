import AppKit
import SpindleCore
import SwiftUI

enum WidgetMetrics {
    static let captionHeight: CGFloat = 40
    static let captionSpacing: CGFloat = 6

    @MainActor
    static func turntableSize(for settings: Settings) -> CGSize {
        let size = settings.layout.size(forRecordRadius: settings.size.recordRadius)
        return CGSize(width: size.width.rounded(), height: size.height.rounded())
    }

    @MainActor
    static func windowSize(for settings: Settings) -> CGSize {
        var size = turntableSize(for: settings)
        if settings.showCaption { size.height += captionSpacing + captionHeight }
        return size
    }
}

/// Everything inside the desktop window.
struct WidgetRootView: View {
    let model: AppModel

    var body: some View {
        let settings = model.settings
        let service = model.service
        let size = WidgetMetrics.turntableSize(for: settings)

        VStack(spacing: WidgetMetrics.captionSpacing) {
            TurntableRepresentable(
                nowPlaying: service.nowPlaying,
                artwork: service.artwork,
                style: .init(
                    theme: settings.theme,
                    showTonearm: settings.showTonearm,
                    showPlinth: settings.showPlinth,
                    rpm: settings.speed.rpm
                ),
                onClick: { service.send(.playPause) },
                menuProvider: { model.makeContextMenu() }
            )
            .frame(width: size.width, height: size.height)

            if settings.showCaption {
                CaptionView(nowPlaying: service.nowPlaying, theme: settings.theme)
                    .frame(width: size.width, height: WidgetMetrics.captionHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct CaptionView: View {
    let nowPlaying: NowPlaying?
    let theme: Settings.Theme

    var body: some View {
        let primary: Color = theme == .dark ? .white : Color(white: 0.08)
        let shadow: Color = theme == .dark ? .black.opacity(0.6) : .white.opacity(0.7)

        VStack(spacing: 2) {
            if let nowPlaying {
                Text(nowPlaying.title)
                    .font(.system(size: 13, weight: .semibold))
                Text([nowPlaying.artist, nowPlaying.album].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11, weight: .medium))
                    .opacity(0.75)
            } else {
                Text("Nothing playing")
                    .font(.system(size: 12, weight: .medium))
                    .opacity(0.6)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .multilineTextAlignment(.center)
        .foregroundStyle(primary)
        .shadow(color: shadow, radius: 3, y: 1)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct TurntableRepresentable: NSViewRepresentable {
    var nowPlaying: NowPlaying?
    var artwork: NSImage?
    var style: TurntableView.Style
    var onClick: () -> Void
    var menuProvider: () -> NSMenu?

    func makeNSView(context: Context) -> TurntableView {
        TurntableView(frame: .zero)
    }

    func updateNSView(_ view: TurntableView, context: Context) {
        view.style = style
        view.onClick = onClick
        view.menuProvider = menuProvider
        view.update(nowPlaying: nowPlaying, artwork: artwork)
    }
}
