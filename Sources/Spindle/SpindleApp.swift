import AppKit
import Observation
import SpindleCore
import SwiftUI

@main
struct SpindleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuPanelView(model: .shared)
        } label: {
            MenuBarIcon(service: AppModel.shared.service)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarIcon: View {
    let service: NowPlayingService

    var body: some View {
        Image(systemName: service.nowPlaying?.isPlaying == true ? "record.circle.fill" : "record.circle")
            .accessibilityLabel("Spindle")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.stop()
    }
}

/// Owns the long-lived objects. A singleton because SwiftUI builds the menu bar
/// scene before the app delegate finishes launching.
@MainActor
final class AppModel {
    static let shared = AppModel()

    let settings: Settings
    let service = NowPlayingService()
    let sessions: SessionStore
    private var widget: DesktopWidgetController?
    private var shelf: ShelfWindowController?
    private let isDemo = ProcessInfo.processInfo.environment["SPINDLE_DEMO"] != nil

    init() {
        // Demo runs (screenshots, the scripted walkthrough) get their own
        // throwaway settings, so clicking the speed knob there changes nothing real.
        if isDemo, let scratch = UserDefaults(suiteName: "io.github.rahulmehta25.spindle.demo") {
            scratch.removePersistentDomain(forName: "io.github.rahulmehta25.spindle.demo")
            settings = Settings(defaults: scratch)
        } else {
            settings = Settings()
        }
        sessions = SessionStore(retention: settings.retention.interval, persist: !isDemo)
    }

    func start() {
        guard widget == nil else { return }
        service.onRefresh = { [sessions] snapshot in sessions.record(snapshot) }
        service.onArtwork = { [sessions] image, key in sessions.storeArtwork(image, for: key) }
        service.start()
        if isDemo { sessions.seedDemo() }
        sessions.start()
        let widget = DesktopWidgetController(model: self)
        self.widget = widget
        shelf = ShelfWindowController(model: self) { [weak widget] in widget?.frame ?? .zero }
        trackRetention()
    }

    func stop() {
        sessions.saveIfNeeded()
    }

    private func trackRetention() {
        withObservationTracking {
            _ = settings.retention
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.sessions.setRetention(self.settings.retention.interval)
                self.trackRetention()
            }
        }
    }

    func resetWidgetPosition() {
        widget?.resetPosition()
        shelf?.resetPosition()
    }

    /// Albums from the most recent session, for the sleeves on the 3D desk.
    func deskSleeves() -> [DeskSleeve] {
        _ = sessions.artworkRevision
        guard let session = sessions.sessions.first else { return [] }
        return session.albums.prefix(6).map { album in
            DeskSleeve(id: album.id, image: sessions.artwork(for: album.coverTrack.trackKey), track: album.coverTrack,
                       tracks: album.tracks.map(\.title))
        }
    }

    /// "On the desk: Friday late night · 6 songs", under the now-playing line.
    func deskNote() -> String? {
        guard let session = sessions.sessions.first else { return nil }
        let songs = session.playedTracks.count
        let prefix = sessions.isLive(session) ? "This session" : "On the desk"
        return "\(prefix): \(session.title()) · \(songs) song\(songs == 1 ? "" : "s")"
    }

    /// Right-click menu on the widget itself.
    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let hasTrack = service.nowPlaying != nil
        let playing = service.nowPlaying?.isPlaying == true
        menu.addItem(ActionMenuItem(title: playing ? "Pause" : "Play", enabled: hasTrack) { [service] in
            service.send(.playPause)
        })
        menu.addItem(ActionMenuItem(title: "Next Track", enabled: hasTrack) { [service] in service.send(.next) })
        menu.addItem(ActionMenuItem(title: "Previous Track", enabled: hasTrack) { [service] in service.send(.previous) })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: "Lock Position (click-through)") { [settings] in settings.locked = true })
        menu.addItem(ActionMenuItem(title: "Quit Spindle") { NSApp.terminate(nil) })
        return menu
    }
}

@MainActor
final class ActionMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, enabled: Bool = true, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() {
        MainActor.assumeIsolated { handler() }
    }
}
