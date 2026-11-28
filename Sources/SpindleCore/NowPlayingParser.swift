import Foundation

public enum NowPlayingParser {
    public static let separator: Character = "\u{1F}"
    static let fieldCount = 8

    /// Parses the output of `PlayerScripts.status(for:)`.
    /// Returns nil when the player is stopped or the output is unusable.
    public static func parse(_ output: String, source: PlayerSource, capturedAt: Date = Date()) -> NowPlaying? {
        let fields = output.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        guard let rawState = fields.first else { return nil }
        let state = PlaybackState(appleScript: rawState)
        guard state != .stopped, fields.count >= fieldCount else { return nil }

        let title = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let trackID = fields[7].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty || !trackID.isEmpty else { return nil }

        var duration = number(fields[4])
        // Spotify reports duration in milliseconds, Music in seconds.
        if source == .spotify, let ms = duration { duration = ms / 1000 }

        return NowPlaying(
            source: source,
            state: state,
            title: title,
            artist: fields[2].trimmingCharacters(in: .whitespacesAndNewlines),
            album: fields[3].trimmingCharacters(in: .whitespacesAndNewlines),
            duration: duration.flatMap { $0 > 0 ? $0 : nil },
            position: number(fields[5]).map { max(0, $0) },
            artworkURL: artworkURL(fields[6]),
            trackID: trackID,
            capturedAt: capturedAt
        )
    }

    /// AppleScript formats reals with the user's locale, so "215,5" is possible.
    static func number(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    static func artworkURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}

public enum SourceArbiter {
    /// Picks the snapshot to show when more than one player is running.
    /// A playing source beats a paused one. Ties go to `preferred`, the source
    /// that was most recently playing, so pausing Spotify while Music sits
    /// paused in the background keeps Spotify on screen.
    public static func choose(_ candidates: [NowPlaying], preferred: PlayerSource?) -> NowPlaying? {
        let playing = candidates.filter(\.isPlaying)
        if let pick = pick(from: playing, preferred: preferred) { return pick }
        return pick(from: candidates, preferred: preferred)
    }

    private static func pick(from list: [NowPlaying], preferred: PlayerSource?) -> NowPlaying? {
        if let preferred, let match = list.first(where: { $0.source == preferred }) { return match }
        return list.first
    }
}
