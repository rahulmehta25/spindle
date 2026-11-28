import Foundation
import Observation
import ServiceManagement
import SpindleCore

@MainActor
@Observable
final class Settings {
    enum Size: String, CaseIterable, Identifiable {
        case small, medium, large
        var id: Self { self }
        var label: String { rawValue.capitalized }
        var recordRadius: Double {
            switch self {
            case .small: 90
            case .medium: 125
            case .large: 170
            }
        }
    }

    enum Theme: String, CaseIterable, Identifiable {
        case dark, light, walnut
        var id: Self { self }
        var label: String { rawValue.capitalized }
    }

    enum Retention: String, CaseIterable, Identifiable {
        case halfDay, day, threeDays
        var id: Self { self }
        var label: String {
            switch self {
            case .halfDay: "12 hours"
            case .day: "1 day"
            case .threeDays: "3 days"
            }
        }
        var interval: TimeInterval {
            switch self {
            case .halfDay: 12 * 3600
            case .day: 24 * 3600
            case .threeDays: 72 * 3600
            }
        }
    }

    /// How far the deck leans back in 3D mode.
    nonisolated static let tilt: Double = 30 * .pi / 180

    enum Speed: String, CaseIterable, Identifiable {
        case slow, rpm33, rpm45
        var id: Self { self }
        var label: String {
            switch self {
            case .slow: "Slow"
            case .rpm33: "33⅓"
            case .rpm45: "45"
            }
        }
        var rpm: Double {
            switch self {
            case .slow: 16
            case .rpm33: 100.0 / 3.0
            case .rpm45: 45
            }
        }
    }

    var size: Size { didSet { save(size.rawValue, "size") } }
    var theme: Theme { didSet { save(theme.rawValue, "theme") } }
    var speed: Speed { didSet { save(speed.rawValue, "speed") } }
    var showTonearm: Bool { didSet { save(showTonearm, "showTonearm") } }
    var showPlinth: Bool { didSet { save(showPlinth, "showPlinth") } }
    var showCaption: Bool { didSet { save(showCaption, "showCaption") } }
    var hideWhenIdle: Bool { didSet { save(hideWhenIdle, "hideWhenIdle") } }
    var perspective: Bool { didSet { save(perspective, "perspective") } }
    var showShelf: Bool { didSet { save(showShelf, "showShelf") } }
    var retention: Retention { didSet { save(retention.rawValue, "retention") } }
    /// Locked means click-through: the widget ignores the mouse like wallpaper.
    var locked: Bool { didSet { save(locked, "locked") } }

    private(set) var launchAtLogin: Bool
    private(set) var launchAtLoginError: String?

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        size = Size(rawValue: defaults.string(forKey: "size") ?? "") ?? .medium
        theme = Theme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .walnut
        speed = Speed(rawValue: defaults.string(forKey: "speed") ?? "") ?? .rpm33
        showTonearm = defaults.object(forKey: "showTonearm") as? Bool ?? true
        showPlinth = defaults.object(forKey: "showPlinth") as? Bool ?? true
        showCaption = defaults.object(forKey: "showCaption") as? Bool ?? true
        hideWhenIdle = defaults.object(forKey: "hideWhenIdle") as? Bool ?? false
        locked = defaults.object(forKey: "locked") as? Bool ?? false
        perspective = defaults.object(forKey: "perspective") as? Bool ?? true
        showShelf = defaults.object(forKey: "showShelf") as? Bool ?? true
        retention = Retention(rawValue: defaults.string(forKey: "retention") ?? "") ?? .day
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    var layout: TurntableLayout {
        TurntableLayout(showTonearm: showTonearm, showPlinth: showPlinth)
    }

    /// The speed knob on the 3D deck: slow → 33⅓ → 45 → slow.
    func cycleSpeed() {
        let all = Speed.allCases
        speed = all[(all.firstIndex(of: speed)! + 1) % all.count]
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }
}
