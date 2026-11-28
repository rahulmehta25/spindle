import AppKit
import Observation
import SpindleCore

/// Watches Spotify and Music and publishes what is playing.
///
/// Updates are push-first: both players post a distributed notification on
/// every play, pause and track change. A slow poll backs that up and keeps the
/// playback position honest for the tonearm.
@MainActor
@Observable
final class NowPlayingService {
    private(set) var nowPlaying: NowPlaying?
    private(set) var artwork: NSImage?
    /// A player that is running but that Spindle is not allowed to script.
    private(set) var needsPermission: PlayerSource?

    /// Called after every refresh with what is on screen, for the session log.
    @ObservationIgnored var onRefresh: ((NowPlaying?) -> Void)?
    /// Called when artwork for a track arrives.
    @ObservationIgnored var onArtwork: ((NSImage, String) -> Void)?

    @ObservationIgnored private let runner = ScriptRunner()
    @ObservationIgnored private var lastActive: PlayerSource?
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var artworkKey: String?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private let artworkCache = NSCache<NSString, NSImage>()
    /// Players that just reported "stopped". Spotify posts that while quitting,
    /// and scripting it at that moment would relaunch it.
    @ObservationIgnored private var quietUntil: [PlayerSource: Date] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    static let pollInterval: TimeInterval = 3

    init() {
        artworkCache.countLimit = 24
    }

    func start() {
        if ProcessInfo.processInfo.environment["SPINDLE_DEMO"] != nil {
            startDemo()
            return
        }
        let distributed = DistributedNotificationCenter.default()
        for source in PlayerSource.allCases {
            let token = distributed.addObserver(
                forName: Notification.Name(source.playbackNotificationName),
                object: nil,
                queue: .main
            ) { [weak self] note in
                let state = (note.userInfo?["Player State"] as? String)?.lowercased()
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if state == "stopped" {
                        self.quietUntil[source] = Date().addingTimeInterval(2)
                    } else {
                        self.quietUntil[source] = nil
                    }
                    self.refresh()
                }
            }
            observers.append(token)
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            observers.append(token)
        }

        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        refresh()
    }

    // MARK: - Reading

    func refresh() {
        let now = Date()
        var candidates: [NowPlaying] = []
        var blocked: PlayerSource?

        for source in PlayerSource.allCases where isRunning(source) {
            if let quiet = quietUntil[source], quiet > now { continue }
            do {
                let result = try runner.run(PlayerScripts.status(for: source))
                if let text = result.stringValue,
                   let snapshot = NowPlayingParser.parse(text, source: source, capturedAt: now) {
                    candidates.append(snapshot)
                }
            } catch let error as ScriptError where error.isNotAuthorized {
                blocked = source
            } catch {
                // The player is launching or quitting. The next poll will catch up.
            }
        }

        if needsPermission != blocked { needsPermission = blocked }

        let chosen = SourceArbiter.choose(candidates, preferred: lastActive)
        if let chosen, chosen.isPlaying { lastActive = chosen.source }
        apply(chosen, at: now)
        onRefresh?(nowPlaying)
    }

    private func apply(_ snapshot: NowPlaying?, at date: Date) {
        guard let snapshot else {
            if nowPlaying != nil { nowPlaying = nil }
            return
        }
        if snapshot.differsMeaningfully(from: nowPlaying, at: date) {
            nowPlaying = snapshot
        }
        if snapshot.trackKey != artworkKey {
            loadArtwork(for: snapshot)
        }
    }

    private func isRunning(_ source: PlayerSource) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleIdentifier)
            .contains { !$0.isTerminated }
    }

    // MARK: - Artwork

    private func loadArtwork(for snapshot: NowPlaying) {
        let key = snapshot.trackKey
        artworkKey = key
        artworkTask?.cancel()

        if let cached = artworkCache.object(forKey: key as NSString) {
            artwork = cached
            onArtwork?(cached, key)
            return
        }

        switch snapshot.source {
        case .music:
            // Music hands back the bytes directly.
            let image = (try? runner.run(PlayerScripts.musicArtwork))
                .flatMap { $0.data.isEmpty ? nil : NSImage(data: $0.data) }
            store(image, for: key)
        case .spotify:
            guard let url = snapshot.artworkURL else {
                store(nil, for: key)
                return
            }
            artworkTask = Task { [weak self] in
                let data = try? await URLSession.shared.data(from: url).0
                guard !Task.isCancelled, let self, self.artworkKey == key else { return }
                self.store(data.flatMap(NSImage.init(data:)), for: key)
            }
        }
    }

    private func store(_ image: NSImage?, for key: String) {
        if let image {
            artworkCache.setObject(image, forKey: key as NSString)
            onArtwork?(image, key)
        }
        artwork = image
    }

    // MARK: - Controls

    func send(_ command: PlayerCommand) {
        if isDemo {
            if command == .playPause { toggleDemo() }
            return
        }
        guard let source = nowPlaying?.source ?? lastActive, isRunning(source) else { return }
        _ = try? runner.run(PlayerScripts.command(command, for: source))
        // Players post their notification a beat later; refresh sooner for a snappy UI.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            self?.refresh()
        }
    }

    /// Jumps to a point in the current track (tonearm drag, record scratch).
    func seek(to seconds: TimeInterval) {
        guard !isDemo else {
            if var np = nowPlaying {
                np.position = max(0, min(seconds, np.duration ?? seconds))
                np.capturedAt = Date()
                nowPlaying = np
            }
            return
        }
        guard let source = nowPlaying?.source, isRunning(source) else { return }
        _ = try? runner.run(PlayerScripts.seek(to: seconds, for: source))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            self?.refresh()
        }
    }

    /// Plays a track from the session shelf again. This may launch the player,
    /// which is fine here: the user clicked a sleeve to ask for it.
    func play(_ track: PlayedTrack) {
        guard !isDemo else { return }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ":"))
        guard !track.trackID.isEmpty, track.trackID.unicodeScalars.allSatisfy(allowed.contains) else { return }
        let script: String
        switch track.source {
        case .spotify:
            script = "tell application \"Spotify\" to play track \"\(track.trackID)\""
        case .music:
            script = "tell application \"Music\" to play (first track of library playlist 1 whose persistent ID is \"\(track.trackID)\")"
        }
        _ = try? runner.run(script)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.refresh()
        }
    }

    // MARK: - Demo mode

    /// `SPINDLE_DEMO=1` fakes a playing track with generated artwork, for
    /// screenshots and for trying the widget without a player open.
    /// `SPINDLE_DEMO=paused` starts it paused. Clicking the record toggles it.
    @ObservationIgnored private var isDemo = false

    private func startDemo() {
        isDemo = true
        let paused = ProcessInfo.processInfo.environment["SPINDLE_DEMO"] == "paused"
        nowPlaying = NowPlaying(
            source: .music, state: paused ? .paused : .playing,
            title: "Night Drive", artist: "Spindle Demo", album: "Side A",
            duration: 240, position: 72, trackID: "demo"
        )
        artwork = Self.demoArtwork()
    }

    private func toggleDemo() {
        guard var np = nowPlaying else { return }
        np.position = np.position(at: Date())
        np.capturedAt = Date()
        np.state = np.isPlaying ? .paused : .playing
        nowPlaying = np
    }

    private static func demoArtwork() -> NSImage {
        let size = NSSize(width: 600, height: 600)
        return NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [
                NSColor(srgbRed: 0.98, green: 0.55, blue: 0.25, alpha: 1),
                NSColor(srgbRed: 0.85, green: 0.22, blue: 0.45, alpha: 1),
                NSColor(srgbRed: 0.25, green: 0.12, blue: 0.45, alpha: 1),
            ])?.draw(in: rect, angle: -60)
            NSColor.white.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: 360, y: 330, width: 120, height: 120)).fill()
            NSColor.black.withAlphaComponent(0.35).setFill()
            for i in 0..<6 {
                NSBezierPath(rect: NSRect(x: 0, y: 60 + i * 34, width: 600, height: 10 + i * 2)).fill()
            }
            return true
        }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
