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
        case dark, light
        var id: Self { self }
        var label: String { rawValue.capitalized }
    }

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
    /// Locked means click-through: the widget ignores the mouse like wallpaper.
    var locked: Bool { didSet { save(locked, "locked") } }

    private(set) var launchAtLogin: Bool
    private(set) var launchAtLoginError: String?

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        size = Size(rawValue: defaults.string(forKey: "size") ?? "") ?? .medium
        theme = Theme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .dark
        speed = Speed(rawValue: defaults.string(forKey: "speed") ?? "") ?? .rpm33
        showTonearm = defaults.object(forKey: "showTonearm") as? Bool ?? true
        showPlinth = defaults.object(forKey: "showPlinth") as? Bool ?? true
        showCaption = defaults.object(forKey: "showCaption") as? Bool ?? true
        hideWhenIdle = defaults.object(forKey: "hideWhenIdle") as? Bool ?? false
        locked = defaults.object(forKey: "locked") as? Bool ?? false
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    var layout: TurntableLayout {
        TurntableLayout(showTonearm: showTonearm, showPlinth: showPlinth)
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
