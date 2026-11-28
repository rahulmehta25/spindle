import AppKit
import CryptoKit
import Observation
import SpindleCore

/// Keeps the listening history the shelf shows: sessions, plus a small JPEG of
/// each track's artwork so sleeves still render after a relaunch. Everything
/// lives in ~/Library/Application Support/Spindle and is deleted once it falls
/// outside the retention window.
@MainActor
@Observable
final class SessionStore {
    /// Sessions with at least one counted track, newest first.
    private(set) var sessions: [ListeningSession] = []
    /// Bumped whenever artwork lands, so sleeves redraw.
    private(set) var artworkRevision = 0

    @ObservationIgnored private var log = SessionLog()
    @ObservationIgnored private var retention: TimeInterval
    @ObservationIgnored private let persist: Bool
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var timers: [Timer] = []
    @ObservationIgnored private let images = NSCache<NSString, NSImage>()
    @ObservationIgnored private let records = NSCache<NSString, NSImage>()

    private let directory: URL
    private var logURL: URL { directory.appendingPathComponent("sessions.json") }
    private var artworkDirectory: URL { directory.appendingPathComponent("Artwork", isDirectory: true) }

    init(retention: TimeInterval, persist: Bool = true) {
        self.retention = retention
        self.persist = persist
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = support.appendingPathComponent("Spindle", isDirectory: true)
        if persist { load() }
        prune()
    }

    func start() {
        let save = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveIfNeeded() }
        }
        let prune = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        for timer in [save, prune] {
            timer.tolerance = 10
            RunLoop.main.add(timer, forMode: .common)
        }
        timers = [save, prune]
    }

    // MARK: - Recording

    func record(_ snapshot: NowPlaying?) {
        let sessionCountBefore = log.sessions.count
        let changed = log.record(snapshot, at: Date())
        if snapshot?.isPlaying == true { dirty = true }
        if changed || log.sessions.count != sessionCountBefore { publish() }
    }

    func storeArtwork(_ image: NSImage, for trackKey: String) {
        let key = trackKey as NSString
        guard images.object(forKey: key) == nil else { return }
        images.setObject(image, forKey: key)
        artworkRevision += 1
        guard persist else { return }
        let url = artworkURL(for: trackKey)
        guard !FileManager.default.fileExists(atPath: url.path), let jpeg = Self.thumbnailJPEG(image) else { return }
        try? FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
        try? jpeg.write(to: url, options: .atomic)
    }

    func artwork(for trackKey: String) -> NSImage? {
        let key = trackKey as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard persist, let image = NSImage(contentsOf: artworkURL(for: trackKey)) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }

    /// A small rendered record with the album art as its label, for the sleeve.
    func recordImage(for trackKey: String) -> NSImage? {
        let key = "\(trackKey)#\(artworkRevision)" as NSString
        if let cached = records.object(forKey: key) { return cached }
        guard let cg = RecordRenderer.makeImage(diameterPixels: 200, artwork: artwork(for: trackKey)) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: 100, height: 100))
        records.setObject(image, forKey: key)
        return image
    }

    // MARK: - Housekeeping

    func setRetention(_ interval: TimeInterval) {
        retention = interval
        prune()
    }

    func prune() {
        if log.prune(retention: retention, now: Date()) {
            dirty = true
            removeUnreferencedArtwork()
        }
        publish()
    }

    func clear() {
        log.clear()
        images.removeAllObjects()
        records.removeAllObjects()
        if persist { try? FileManager.default.removeItem(at: artworkDirectory) }
        dirty = true
        saveIfNeeded()
        publish()
    }

    func saveIfNeeded() {
        guard persist, dirty else { return }
        dirty = false
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(log)
            try data.write(to: logURL, options: .atomic)
        } catch {
            dirty = true
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: logURL),
              let decoded = try? JSONDecoder().decode(SessionLog.self, from: data) else { return }
        log = decoded
    }

    private func publish() {
        let visible = log.visibleSessions
        if visible != sessions { sessions = visible }
    }

    private func removeUnreferencedArtwork() {
        guard persist else { return }
        let keep = Set(log.referencedTrackKeys.map { Self.fileName(for: $0) })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: artworkDirectory.path)) ?? []
        for file in files where !keep.contains(file) {
            try? FileManager.default.removeItem(at: artworkDirectory.appendingPathComponent(file))
        }
    }

    func isLive(_ session: ListeningSession) -> Bool {
        !log.isEnded(session, at: Date())
    }

    // MARK: - Files

    private func artworkURL(for trackKey: String) -> URL {
        artworkDirectory.appendingPathComponent(Self.fileName(for: trackKey))
    }

    private static func fileName(for trackKey: String) -> String {
        let digest = SHA256.hash(data: Data(trackKey.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    private static func thumbnailJPEG(_ image: NSImage, side: Int = 240) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    // MARK: - Demo

    /// Two made-up sessions with generated covers, for screenshots.
    func seedDemo() {
        let now = Date()
        let palettes: [(String, String, [NSColor])] = [
            ("Low Tide", "Harbor Lights", [.systemTeal, .systemBlue]),
            ("Glass Hours", "Mira Vale", [.systemPink, .systemPurple]),
            ("Copper Sun", "The Long Roads", [.systemOrange, .systemRed]),
            ("Paper Moons", "Juniper", [.systemYellow, .systemGreen]),
            ("Static Bloom", "Neon Choir", [.systemIndigo, .systemMint]),
            ("Fieldnotes", "Ada Rowe", [.systemBrown, .systemOrange]),
        ]
        func tracks(_ range: Range<Int>, start: Date) -> [PlayedTrack] {
            var result: [PlayedTrack] = []
            for (offset, index) in range.enumerated() {
                let (album, artist, colors) = palettes[index]
                for n in 1...2 {
                    let key = "demo:\(album):\(n)"
                    storeArtwork(Self.demoCover(colors), for: key)
                    let played = start.addingTimeInterval(Double(offset * 400 + n * 200))
                    result.append(PlayedTrack(
                        trackKey: key, source: .spotify, title: "\(album) \(n)", artist: artist,
                        album: album, trackID: "", duration: 200, artworkURL: nil,
                        firstPlayedAt: played, listened: 190))
                }
            }
            return result
        }
        let earlier = now.addingTimeInterval(-9 * 3600)
        log = SessionLog(sessions: [
            ListeningSession(startedAt: earlier, lastActiveAt: earlier.addingTimeInterval(5400),
                             tracks: tracks(2..<6, start: earlier)),
            ListeningSession(startedAt: now.addingTimeInterval(-2400), lastActiveAt: now,
                             tracks: tracks(0..<3, start: now.addingTimeInterval(-2400))),
        ])
        publish()
    }

    private static func demoCover(_ colors: [NSColor]) -> NSImage {
        NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            NSGradient(colors: colors)?.draw(in: rect, angle: -50)
            NSColor.white.withAlphaComponent(0.85).setStroke()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 90, dy: 90))
            ring.lineWidth = 6
            ring.stroke()
            return true
        }
    }
}
