import AppKit
import Observation
import SwiftUI

/// Builds the transparent, borderless windows Spindle puts on the desktop:
/// above the wallpaper and icons, below every app window, on every Space.
@MainActor
enum DesktopWindow {
    static func make(size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        return window
    }

    static func isVisibleOnSomeScreen(_ frame: NSRect) -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.intersects(frame.insetBy(dx: 40, dy: 40)) }
    }
}

/// The session shelf: its own desktop window, so it can sit anywhere.
@MainActor
final class ShelfWindowController {
    private let model: AppModel
    private let window: NSWindow
    private let anchorFrame: () -> NSRect
    private var moveObserver: NSObjectProtocol?
    private static let originKey = "shelfTopLeft"

    init(model: AppModel, anchorFrame: @escaping () -> NSRect) {
        self.model = model
        self.anchorFrame = anchorFrame
        window = DesktopWindow.make(size: ShelfMetrics.size(for: model.sessions.sessions))
        window.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: ShelfView(model: model))
        host.sizingOptions = []
        window.contentView = host

        window.setFrameTopLeftPoint(restoredTopLeft())
        apply()
        track()
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveTopLeft() }
        }
    }

    private func track() {
        withObservationTracking {
            _ = model.sessions.sessions
            _ = (model.settings.showShelf, model.settings.locked, model.settings.perspective)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.apply()
                self?.track()
            }
        }
    }

    private func apply() {
        let sessions = model.sessions.sessions
        let size = ShelfMetrics.size(for: sessions)
        if window.frame.size != size {
            let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
            window.setContentSize(size)
            window.setFrameTopLeftPoint(topLeft)
        }
        window.ignoresMouseEvents = model.settings.locked
        // In 3D the sleeves lie on the desk inside the turntable scene instead.
        let show = model.settings.showShelf && !model.settings.perspective && !sessions.isEmpty
        if show, !window.isVisible {
            // Never open on top of the turntable (it may have grown since).
            if window.frame.intersects(anchorFrame()) { window.setFrameTopLeftPoint(defaultTopLeft()) }
            window.orderFront(nil)
        }
        if !show, window.isVisible { window.orderOut(nil) }
    }

    private func restoredTopLeft() -> NSPoint {
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            let point = NSPointFromString(saved)
            let size = window.frame.size
            if DesktopWindow.isVisibleOnSomeScreen(NSRect(x: point.x, y: point.y - size.height,
                                                          width: max(size.width, 200), height: max(size.height, 100))) {
                return point
            }
        }
        return defaultTopLeft()
    }

    /// Just right of the turntable, top edges aligned.
    private func defaultTopLeft() -> NSPoint {
        let anchor = anchorFrame()
        return NSPoint(x: anchor.maxX + 24, y: anchor.maxY - 8)
    }

    private func saveTopLeft() {
        UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: window.frame.minX, y: window.frame.maxY)),
                                  forKey: Self.originKey)
    }

    func resetPosition() {
        window.setFrameTopLeftPoint(defaultTopLeft())
    }
}
