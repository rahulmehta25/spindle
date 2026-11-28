import Foundation

/// One track heard during a listening session.
public struct PlayedTrack: Codable, Equatable, Sendable, Identifiable {
    public var trackKey: String
    public var source: PlayerSource
    public var title: String
    public var artist: String
    public var album: String
    public var trackID: String
    public var duration: TimeInterval?
    public var artworkURL: URL?
    public var firstPlayedAt: Date
    /// Seconds actually heard (paused time does not count).
    public var listened: TimeInterval

    public var id: String { trackKey }

    public init(trackKey: String, source: PlayerSource, title: String, artist: String, album: String,
                trackID: String, duration: TimeInterval?, artworkURL: URL?, firstPlayedAt: Date,
                listened: TimeInterval) {
        self.trackKey = trackKey
        self.source = source
        self.title = title
        self.artist = artist
        self.album = album
        self.trackID = trackID
        self.duration = duration
        self.artworkURL = artworkURL
        self.firstPlayedAt = firstPlayedAt
        self.listened = listened
    }

    /// A track counts once it has been heard for 30 seconds, or half its
    /// length if it is shorter than a minute. Skipped tracks do not count.
    public var qualifies: Bool {
        let threshold = min(30, (duration ?? 60) / 2)
        return listened >= threshold
    }

    /// Groups tracks from the same record together.
    public var albumKey: String {
        let name = album.isEmpty ? title : album
        return "\(source.rawValue)|\(artist.lowercased())|\(name.lowercased())"
    }
}

/// All tracks from one album heard in a session, in the order first heard.
public struct AlbumGroup: Equatable, Sendable, Identifiable {
    public var id: String
    public var album: String
    public var artist: String
    public var tracks: [PlayedTrack]

    /// The track whose artwork represents the album.
    public var coverTrack: PlayedTrack { tracks[0] }
}

/// A stretch of listening with no gap longer than `SessionLog.idleGap`.
public struct ListeningSession: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var startedAt: Date
    public var lastActiveAt: Date
    public var tracks: [PlayedTrack]

    public init(id: UUID = UUID(), startedAt: Date, lastActiveAt: Date, tracks: [PlayedTrack] = []) {
        self.id = id
        self.startedAt = startedAt
        self.lastActiveAt = lastActiveAt
        self.tracks = tracks
    }

    public var playedTracks: [PlayedTrack] { tracks.filter(\.qualifies) }

    public var albums: [AlbumGroup] {
        var order: [String] = []
        var groups: [String: AlbumGroup] = [:]
        for track in playedTracks {
            let key = track.albumKey
            if groups[key] == nil {
                order.append(key)
                groups[key] = AlbumGroup(id: key, album: track.album.isEmpty ? track.title : track.album,
                                         artist: track.artist, tracks: [])
            }
            groups[key]?.tracks.append(track)
        }
        return order.compactMap { groups[$0] }
    }

    public var totalListened: TimeInterval { playedTracks.reduce(0) { $0 + $1.listened } }

    /// "Saturday late night", "Sunday morning" and so on, from when it started.
    public func title(calendar: Calendar = .current, locale: Locale = .current) -> String {
        let hour = calendar.component(.hour, from: startedAt)
        let part: String
        switch hour {
        case 5..<12: part = "morning"
        case 12..<17: part = "afternoon"
        case 17..<22: part = "evening"
        default: part = "late night"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEE")
        // Listening at 1 AM still belongs to the night before.
        let day = hour < 5 ? startedAt.addingTimeInterval(-6 * 3600) : startedAt
        return "\(formatter.string(from: day)) \(part)"
    }
}

/// Turns the stream of now-playing snapshots into listening sessions, and
/// forgets them after `retention`.
public struct SessionLog: Codable, Equatable, Sendable {
    public private(set) var sessions: [ListeningSession] = []
    /// Silence longer than this ends a session.
    public static let idleGap: TimeInterval = 20 * 60
    /// The most wall-clock time one observation can add when the player gives
    /// no position, so a missed poll or a sleep does not credit hours.
    public static let maxStep: TimeInterval = 10

    private var lastObservation: Date?
    private var lastPosition: PositionMark?

    private struct PositionMark: Equatable, Sendable {
        var trackKey: String
        var position: TimeInterval
    }

    enum CodingKeys: String, CodingKey { case sessions }

    public init(sessions: [ListeningSession] = []) {
        self.sessions = sessions
    }

    /// Feed every now-playing snapshot. Returns true when anything a viewer
    /// would see changed (a track started counting, or a new session began).
    @discardableResult
    public mutating func record(_ snapshot: NowPlaying?, at now: Date) -> Bool {
        guard let snapshot, snapshot.isPlaying else {
            lastObservation = nil
            lastPosition = nil
            return false
        }
        // Prefer the player's own clock: background apps get their timers
        // throttled (App Nap), so polls can be 10+ seconds apart while music
        // plays. The position delta is right regardless; it is capped by the
        // wall-clock gap so a forward seek is not counted as listening.
        let wall = lastObservation.map { max(0, now.timeIntervalSince($0)) }
        let position = snapshot.position(at: now)
        var step: TimeInterval = 0
        if let wall {
            if let position, let last = lastPosition, last.trackKey == snapshot.trackKey {
                step = min(max(0, position - last.position), wall + 1)
            } else {
                step = min(wall, Self.maxStep)
            }
        }
        lastObservation = now
        lastPosition = position.map { PositionMark(trackKey: snapshot.trackKey, position: $0) }

        var visibleChange = false
        if sessions.isEmpty || now.timeIntervalSince(sessions[sessions.count - 1].lastActiveAt) > Self.idleGap {
            sessions.append(ListeningSession(startedAt: now, lastActiveAt: now))
        }
        let index = sessions.count - 1
        sessions[index].lastActiveAt = now

        if let trackIndex = sessions[index].tracks.firstIndex(where: { $0.trackKey == snapshot.trackKey }) {
            let before = sessions[index].tracks[trackIndex].qualifies
            sessions[index].tracks[trackIndex].listened += step
            visibleChange = !before && sessions[index].tracks[trackIndex].qualifies
        } else {
            sessions[index].tracks.append(PlayedTrack(
                trackKey: snapshot.trackKey, source: snapshot.source, title: snapshot.title,
                artist: snapshot.artist, album: snapshot.album, trackID: snapshot.trackID,
                duration: snapshot.duration, artworkURL: snapshot.artworkURL,
                firstPlayedAt: now, listened: 0
            ))
        }
        return visibleChange
    }

    /// Drops sessions that ended more than `retention` ago, and sessions in
    /// which nothing played long enough to count. Returns true if any went.
    @discardableResult
    public mutating func prune(retention: TimeInterval, now: Date) -> Bool {
        let before = sessions.count
        sessions.removeAll { session in
            let expired = now.timeIntervalSince(session.lastActiveAt) > retention
            let ended = now.timeIntervalSince(session.lastActiveAt) > Self.idleGap
            let empty = session.playedTracks.isEmpty && ended
            return expired || empty
        }
        return sessions.count != before
    }

    public mutating func clear() {
        sessions.removeAll()
        lastObservation = nil
        lastPosition = nil
    }

    public func isEnded(_ session: ListeningSession, at now: Date) -> Bool {
        now.timeIntervalSince(session.lastActiveAt) > Self.idleGap
    }

    /// Sessions worth showing, newest first.
    public var visibleSessions: [ListeningSession] {
        sessions.filter { !$0.playedTracks.isEmpty }.reversed()
    }

    /// Track keys still referenced, so cached artwork for anything else can go.
    public var referencedTrackKeys: Set<String> {
        Set(sessions.flatMap { $0.tracks.map(\.trackKey) })
    }
}
