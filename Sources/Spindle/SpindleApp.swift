import AppKit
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
}

/// Owns the long-lived objects. A singleton because SwiftUI builds the menu bar
/// scene before the app delegate finishes launching.
@MainActor
final class AppModel {
    static let shared = AppModel()

    let settings = Settings()
    let service = NowPlayingService()
    private var widget: DesktopWidgetController?

    func start() {
        guard widget == nil else { return }
        service.start()
        widget = DesktopWidgetController(model: self)
    }

    func resetWidgetPosition() {
        widget?.resetPosition()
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
