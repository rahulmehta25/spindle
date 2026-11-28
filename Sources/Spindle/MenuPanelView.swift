import AppKit
import SpindleCore
import SwiftUI

/// The panel that opens from the menu bar icon.
struct MenuPanelView: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        let service = model.service

        VStack(alignment: .leading, spacing: 14) {
            NowPlayingHeader(nowPlaying: service.nowPlaying, artwork: service.artwork)

            if let blocked = service.needsPermission {
                PermissionBanner(source: blocked, open: service.openAutomationSettings)
            }

            TransportControls(service: service)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                LabeledPicker(title: "Size", selection: $settings.size, options: Settings.Size.allCases) { $0.label }
                LabeledPicker(title: "Theme", selection: $settings.theme, options: Settings.Theme.allCases) { $0.label }
                LabeledPicker(title: "Speed", selection: $settings.speed, options: Settings.Speed.allCases) { $0.label }
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("3D desk view", isOn: $settings.perspective)
                Toggle("Tonearm", isOn: $settings.showTonearm)
                Toggle("Turntable base", isOn: $settings.showPlinth)
                Toggle("Track title under the record", isOn: $settings.showCaption)
                Toggle("Hide when nothing is playing", isOn: $settings.hideWhenIdle)
                Toggle("Lock position (click-through)", isOn: $settings.locked)
                Toggle("Open at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
                if let error = settings.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Session shelf", isOn: $settings.showShelf)
                    .toggleStyle(.checkbox)
                Text("The albums you played lie next to the turntable as sleeves, and clear out after the time below.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LabeledPicker(title: "Keep", selection: $settings.retention, options: Settings.Retention.allCases) { $0.label }
                Button("Clear listening history", role: .destructive) { model.sessions.clear() }
                    .buttonStyle(.borderless)
                    .font(.callout)
                    .disabled(model.sessions.sessions.isEmpty)
            }

            Divider()

            HStack {
                Button("Reset widget positions") { model.resetWidgetPosition() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(16)
        .frame(width: 320)
    }
}

private struct NowPlayingHeader: View {
    let nowPlaying: NowPlaying?
    let artwork: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let artwork {
                    Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color.secondary.opacity(0.15)
                        Image(systemName: "music.note").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                if let nowPlaying {
                    Text(nowPlaying.title).font(.headline).lineLimit(1)
                    Text(nowPlaying.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Text("\(nowPlaying.source.displayName) · \(nowPlaying.isPlaying ? "Playing" : "Paused")")
                        .font(.caption).foregroundStyle(.tertiary)
                } else {
                    Text("Nothing playing").font(.headline)
                    Text("Play something in Spotify or Music.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct TransportControls: View {
    let service: NowPlayingService

    var body: some View {
        let enabled = service.nowPlaying != nil
        HStack(spacing: 28) {
            Spacer()
            control("backward.fill", label: "Previous track") { service.send(.previous) }
            control(service.nowPlaying?.isPlaying == true ? "pause.fill" : "play.fill", label: "Play or pause", size: 22) {
                service.send(.playPause)
            }
            control("forward.fill", label: "Next track") { service.send(.next) }
            Spacer()
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    private func control(_ symbol: String, label: String, size: CGFloat = 16, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).frame(width: 32, height: 28)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

private struct PermissionBanner: View {
    let source: PlayerSource
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Spindle can't read \(source.displayName)", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold))
            Text("Allow Spindle to control \(source.displayName) in System Settings › Privacy & Security › Automation.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Open Automation Settings", action: open).controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct LabeledPicker<Option: Hashable & Identifiable>: View {
    let title: String
    @Binding var selection: Option
    let options: [Option]
    let label: (Option) -> String

    var body: some View {
        HStack {
            Text(title).frame(width: 52, alignment: .leading)
            Picker(title, selection: $selection) {
                ForEach(options) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}
