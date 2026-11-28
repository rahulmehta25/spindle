import Foundation

/// A music player Spindle knows how to read.
public enum PlayerSource: String, CaseIterable, Sendable, Codable {
    case spotify
    case music

    public var bundleIdentifier: String {
        switch self {
        case .spotify: "com.spotify.client"
        case .music: "com.apple.Music"
        }
    }

    public var displayName: String {
        switch self {
        case .spotify: "Spotify"
        case .music: "Music"
        }
    }

    /// The distributed notification each player posts when playback changes.
    public var playbackNotificationName: String {
        switch self {
        case .spotify: "com.spotify.client.PlaybackStateChanged"
        case .music: "com.apple.Music.playerInfo"
        }
    }
}

public enum PlaybackState: String, Sendable, Equatable {
    case playing
    case paused
    case stopped

    /// Accepts both the human readable form ("playing") and the raw four-char
    /// constants AppleScript sometimes returns when terminology is not loaded
    /// (kPSP = playing, kPSp = paused, kPSS = stopped, kPSF/kPSR = seeking).
    public init(appleScript raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("kPSP") || trimmed.contains("kPSF") || trimmed.contains("kPSR") {
            self = .playing
            return
        }
        if trimmed.contains("kPSp") {
            self = .paused
            return
        }
        switch trimmed.lowercased() {
        case "playing", "fast forwarding", "rewinding":
            self = .playing
        case "paused":
            self = .paused
        default:
            self = .stopped
        }
    }
}

/// A snapshot of what one player is doing at `capturedAt`.
public struct NowPlaying: Equatable, Sendable {
    public var source: PlayerSource
    public var state: PlaybackState
    public var title: String
    public var artist: String
    public var album: String
    /// Track length in seconds, if the player reports one.
    public var duration: TimeInterval?
    /// Playback position in seconds at `capturedAt`.
    public var position: TimeInterval?
    /// Remote artwork (Spotify). Music hands back artwork bytes instead.
    public var artworkURL: URL?
    public var trackID: String
    public var capturedAt: Date

    public init(
        source: PlayerSource,
        state: PlaybackState,
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval? = nil,
        position: TimeInterval? = nil,
        artworkURL: URL? = nil,
        trackID: String = "",
        capturedAt: Date = Date()
    ) {
        self.source = source
        self.state = state
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.position = position
        self.artworkURL = artworkURL
        self.trackID = trackID
        self.capturedAt = capturedAt
    }

    public var isPlaying: Bool { state == .playing }

    /// Stable identity for "the same track", used to decide when to refetch artwork.
    public var trackKey: String {
        let id = trackID.isEmpty ? "\(title)|\(artist)|\(album)" : trackID
        return "\(source.rawValue):\(id)"
    }

    /// Position extrapolated to `date`, so the UI can move between polls.
    public func position(at date: Date) -> TimeInterval? {
        guard let position else { return nil }
        let live = isPlaying ? position + date.timeIntervalSince(capturedAt) : position
        if let duration, duration > 0 {
            return min(max(0, live), duration)
        }
        return max(0, live)
    }

    /// 0...1 through the track, or nil when the length is unknown (streams, radio).
    public func progress(at date: Date) -> Double? {
        guard let duration, duration > 0, let current = position(at: date) else { return nil }
        return current / duration
    }

    /// True when the change is worth pushing to the UI. Every poll produces a new
    /// `capturedAt`, so plain equality would redraw on every tick.
    public func differsMeaningfully(
        from other: NowPlaying?,
        at date: Date = Date(),
        positionTolerance: TimeInterval = 1.5
    ) -> Bool {
        guard let other else { return true }
        if trackKey != other.trackKey || state != other.state { return true }
        if title != other.title || artist != other.artist || album != other.album { return true }
        if artworkURL != other.artworkURL || duration != other.duration { return true }
        switch (position(at: date), other.position(at: date)) {
        case let (a?, b?):
            return abs(a - b) > positionTolerance
        case (nil, nil):
            return false
        default:
            return true
        }
    }
}
