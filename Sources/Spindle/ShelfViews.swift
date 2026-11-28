import AppKit
import SpindleCore
import SwiftUI

enum ShelfMetrics {
    static let sleeve: CGFloat = 76
    /// How far the record peeks out of its sleeve.
    static let peek: CGFloat = 24
    static let itemSpacing: CGFloat = 12
    static let maxItems = 6
    static let maxRows = 3
    static let headerHeight: CGFloat = 18
    static let captionHeight: CGFloat = 28
    static let rowSpacing: CGFloat = 18
    static let padding: CGFloat = 14

    static var itemWidth: CGFloat { sleeve + peek }
    static var rowHeight: CGFloat { headerHeight + 8 + sleeve + 6 + captionHeight }

    static func size(for sessions: [ListeningSession]) -> CGSize {
        let rows = Array(sessions.prefix(maxRows))
        guard !rows.isEmpty else { return CGSize(width: 1, height: 1) }
        let widest = rows.map { min($0.albums.count, maxItems) + ($0.albums.count > maxItems ? 1 : 0) }.max() ?? 1
        let items = max(widest, 3)
        let width = padding * 2 + CGFloat(items) * itemWidth + CGFloat(items - 1) * itemSpacing
        let height = padding * 2 + CGFloat(rows.count) * rowHeight + CGFloat(rows.count - 1) * rowSpacing
        return CGSize(width: width.rounded(.up), height: height.rounded(.up))
    }
}

/// Recent listening sessions, each laid out as a row of record sleeves.
struct ShelfView: View {
    let model: AppModel

    var body: some View {
        let store = model.sessions
        let theme = model.settings.theme
        let _ = store.artworkRevision

        VStack(alignment: .leading, spacing: ShelfMetrics.rowSpacing) {
            ForEach(Array(store.sessions.prefix(ShelfMetrics.maxRows))) { session in
                SessionRow(session: session, live: store.isLive(session), theme: theme, model: model)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(ShelfMetrics.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.spring(duration: 0.5), value: store.sessions.map(\.id))
    }
}

private struct SessionRow: View {
    let session: ListeningSession
    let live: Bool
    let theme: Settings.Theme
    let model: AppModel

    var body: some View {
        let albums = session.albums
        let primary: Color = theme == .light ? Color(white: 0.08) : .white
        let shadow: Color = theme == .light ? .white.opacity(0.7) : .black.opacity(0.65)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if live {
                    Circle().fill(Color.orange).frame(width: 7, height: 7)
                }
                Text(session.title().capitalizedFirst)
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle(albums: albums))
                    .font(.system(size: 11, weight: .medium))
                    .opacity(0.7)
            }
            .frame(height: ShelfMetrics.headerHeight)
            .foregroundStyle(primary)
            .shadow(color: shadow, radius: 3, y: 1)

            HStack(alignment: .top, spacing: ShelfMetrics.itemSpacing) {
                ForEach(albums.prefix(ShelfMetrics.maxItems)) { album in
                    SleeveView(album: album, model: model, primary: primary, shadow: shadow)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                if albums.count > ShelfMetrics.maxItems {
                    Text("+\(albums.count - ShelfMetrics.maxItems)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(primary)
                        .shadow(color: shadow, radius: 3, y: 1)
                        .frame(width: ShelfMetrics.itemWidth, height: ShelfMetrics.sleeve)
                }
            }
            .animation(.spring(duration: 0.45), value: albums.map(\.id))
        }
    }

    private func subtitle(albums: [AlbumGroup]) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        let songs = session.playedTracks.count
        let minutes = Int((session.totalListened / 60).rounded())
        let span = live
            ? "since \(formatter.string(from: session.startedAt))"
            : "\(formatter.string(from: session.startedAt))–\(formatter.string(from: session.lastActiveAt))"
        return "· \(span) · \(songs) song\(songs == 1 ? "" : "s") · \(minutes) min"
    }
}

/// An album sleeve with its record half pulled out. Hover slides the record
/// further out; clicking plays the first track you heard from it again.
private struct SleeveView: View {
    let album: AlbumGroup
    let model: AppModel
    let primary: Color
    let shadow: Color
    @State private var hovering = false

    var body: some View {
        let store = model.sessions
        let cover = store.artwork(for: album.coverTrack.trackKey)
        let size = ShelfMetrics.sleeve

        VStack(alignment: .leading, spacing: 6) {
            Button {
                model.service.play(album.coverTrack)
            } label: {
                ZStack(alignment: .leading) {
                    if let record = store.recordImage(for: album.coverTrack.trackKey) {
                        Image(nsImage: record)
                            .resizable()
                            .frame(width: size * 0.94, height: size * 0.94)
                            .rotationEffect(.degrees(hovering ? 40 : 0))
                            .offset(x: hovering ? ShelfMetrics.peek + 4 : ShelfMetrics.peek - 2)
                            .shadow(color: .black.opacity(0.35), radius: 2, x: 1, y: 1)
                    }
                    SleeveCover(image: cover, size: size)
                }
                .frame(width: ShelfMetrics.itemWidth, height: size, alignment: .leading)
                .scaleEffect(hovering ? 1.04 : 1, anchor: .bottom)
                .animation(.spring(duration: 0.35), value: hovering)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(tooltip)

            VStack(alignment: .leading, spacing: 1) {
                Text(album.album).font(.system(size: 10.5, weight: .semibold))
                Text(album.artist).font(.system(size: 10)).opacity(0.7)
            }
            .lineLimit(1)
            .frame(width: size, height: ShelfMetrics.captionHeight, alignment: .topLeading)
            .foregroundStyle(primary)
            .shadow(color: shadow, radius: 2, y: 1)
        }
    }

    private var tooltip: String {
        let lines = album.tracks.map { "• \($0.title)" }
        return ([album.album + " — " + album.artist] + lines + ["", "Click to play again"]).joined(separator: "\n")
    }
}

private struct SleeveCover: View {
    let image: NSImage?
    let size: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [Color(white: 0.3), Color(white: 0.15)], startPoint: .top, endPoint: .bottom)
                Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.white.opacity(0.6))
            }
            // Cardboard: a soft highlight and a worn edge.
            LinearGradient(colors: [.white.opacity(0.18), .clear, .black.opacity(0.18)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RoundedRectangle(cornerRadius: 1.5).strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 1.5))
        .shadow(color: .black.opacity(0.45), radius: 5, x: 0, y: 3)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
