import AppKit
import SpindleCore
import SwiftUI

enum WidgetMetrics {
    static let captionHeight: CGFloat = 56
    static let captionSpacing: CGFloat = 6

    @MainActor
    static func turntableSize(for settings: Settings) -> CGSize {
        if settings.perspective {
            // The 3D scene: a desk seen from above, wide enough for the sleeves.
            let width = settings.size.recordRadius * 4.9
            return CGSize(width: width.rounded(), height: (width * 0.62).rounded())
        }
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
            Group {
                if settings.perspective {
                    SceneTurntableRepresentable(
                        style: .init(theme: settings.theme, showTonearm: settings.showTonearm, rpm: settings.speed.rpm),
                        nowPlaying: service.nowPlaying,
                        artwork: service.artwork,
                        sleeves: settings.showShelf ? model.deskSleeves() : [],
                        onToggle: { service.send(.playPause) },
                        onPlaySleeve: { service.play($0) },
                        onSeek: { service.seek(to: $0) },
                        onSpeedToggle: { settings.cycleSpeed() },
                        menuProvider: { model.makeContextMenu() }
                    )
                } else {
                    TurntableRepresentable(
                        nowPlaying: service.nowPlaying,
                        artwork: service.artwork,
                        style: .init(
                            theme: settings.theme,
                            showTonearm: settings.showTonearm,
                            showPlinth: settings.showPlinth,
                            perspective: false,
                            rpm: settings.speed.rpm
                        ),
                        onClick: { service.send(.playPause) },
                        menuProvider: { model.makeContextMenu() }
                    )
                }
            }
            .frame(width: size.width, height: size.height)

            if settings.showCaption {
                CaptionView(nowPlaying: service.nowPlaying, theme: settings.theme,
                            deskNote: settings.perspective && settings.showShelf ? model.deskNote() : nil)
                    .frame(width: size.width, height: WidgetMetrics.captionHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct CaptionView: View {
    let nowPlaying: NowPlaying?
    let theme: Settings.Theme
    var deskNote: String?

    var body: some View {
        let primary: Color = theme == .light ? Color(white: 0.08) : .white
        let shadow: Color = theme == .light ? .white.opacity(0.7) : .black.opacity(0.6)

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
            if let deskNote {
                Text(deskNote)
                    .font(.system(size: 10.5, weight: .medium))
                    .opacity(0.55)
                    .padding(.top, 2)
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

struct SceneTurntableRepresentable: NSViewRepresentable {
    var style: SceneTurntableView.Style
    var nowPlaying: NowPlaying?
    var artwork: NSImage?
    var sleeves: [DeskSleeve]
    var onToggle: () -> Void
    var onPlaySleeve: (PlayedTrack) -> Void
    var onSeek: (TimeInterval) -> Void
    var onSpeedToggle: () -> Void
    var menuProvider: () -> NSMenu?

    func makeNSView(context: Context) -> SceneTurntableView {
        SceneTurntableView()
    }

    func updateNSView(_ view: SceneTurntableView, context: Context) {
        view.onToggle = onToggle
        view.onPlaySleeve = onPlaySleeve
        view.onSeek = onSeek
        view.onSpeedToggle = onSpeedToggle
        view.menuProvider = menuProvider
        view.update(style: style, nowPlaying: nowPlaying, artwork: artwork, sleeves: sleeves)
    }
}
