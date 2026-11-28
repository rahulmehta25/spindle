import AppKit
import Observation
import SwiftUI

/// A borderless, transparent window that lives on the desktop: above the
/// wallpaper and desktop icons, below every app window, on every Space, and
/// left alone by Mission Control and Cmd-Tab.
@MainActor
final class DesktopWidgetController {
    private let model: AppModel
    private let window: NSWindow
    private var moveObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private static let originKey = "widgetTopLeft"

    init(model: AppModel) {
        self.model = model
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: WidgetMetrics.windowSize(for: model.settings)),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]

        let host = NSHostingView(rootView: WidgetRootView(model: model))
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
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepOnScreen() }
        }
    }

    /// Re-applies window state whenever a setting or the playback state it
    /// depends on changes.
    private func track() {
        withObservationTracking {
            let settings = model.settings
            _ = (settings.size, settings.showTonearm, settings.showPlinth, settings.showCaption,
                 settings.locked, settings.hideWhenIdle)
            _ = model.service.nowPlaying == nil
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.apply()
                self?.track()
            }
        }
    }

    private func apply() {
        let settings = model.settings
        let size = WidgetMetrics.windowSize(for: settings)
        if window.frame.size != size {
            let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
            window.setContentSize(size)
            window.setFrameTopLeftPoint(topLeft)
        }
        window.ignoresMouseEvents = settings.locked

        let shouldShow = !(settings.hideWhenIdle && model.service.nowPlaying == nil)
        if shouldShow, !window.isVisible {
            window.orderFront(nil)
        } else if !shouldShow, window.isVisible {
            window.orderOut(nil)
        }
    }

    // MARK: - Position

    private func restoredTopLeft() -> NSPoint {
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            let point = NSPointFromString(saved)
            if isVisibleOnSomeScreen(topLeft: point) { return point }
        }
        return defaultTopLeft()
    }

    private func defaultTopLeft() -> NSPoint {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        let size = WidgetMetrics.windowSize(for: model.settings)
        return NSPoint(x: visible.minX + 48, y: visible.minY + 48 + size.height)
    }

    private func isVisibleOnSomeScreen(topLeft: NSPoint) -> Bool {
        let size = WidgetMetrics.windowSize(for: model.settings)
        let frame = NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        return NSScreen.screens.contains { $0.visibleFrame.intersects(frame.insetBy(dx: 40, dy: 40)) }
    }

    private func saveTopLeft() {
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(topLeft), forKey: Self.originKey)
    }

    private func keepOnScreen() {
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        if !isVisibleOnSomeScreen(topLeft: topLeft) {
            window.setFrameTopLeftPoint(defaultTopLeft())
        }
    }

    func resetPosition() {
        window.setFrameTopLeftPoint(defaultTopLeft())
    }
}
