import Foundation

public enum PlayerCommand: String, Sendable, CaseIterable {
    case playPause = "playpause"
    case next = "next track"
    case previous = "previous track"
}

/// AppleScript sources for each player.
///
/// Status scripts return one string with fields joined by ASCII 31 (unit
/// separator), which never appears in track metadata, so titles containing
/// "|" or tabs survive:
///
///     state, title, artist, album, duration, position, artworkURL, trackID
///
/// Only run these while the player is already running: compiling or sending a
/// `tell application` to a closed app launches it.
public enum PlayerScripts {
    private static let helpers = """
    on str(x)
        try
            if x is missing value then return ""
            return x as string
        on error
            return ""
        end try
    end str
    set sep to character id 31
    """

    public static func status(for source: PlayerSource) -> String {
        switch source {
        case .spotify:
            return helpers + """

            tell application "Spotify"
                set s to player state as string
                if s is "stopped" then return s
                try
                    set t to current track
                    return s & sep & my str(name of t) & sep & my str(artist of t) & sep & my str(album of t) & sep & my str(duration of t) & sep & my str(player position) & sep & my str(artwork url of t) & sep & my str(id of t)
                on error
                    return s
                end try
            end tell
            """
        case .music:
            return helpers + """

            tell application "Music"
                set s to player state as string
                if s is "stopped" then return s
                try
                    set t to current track
                    return s & sep & my str(name of t) & sep & my str(artist of t) & sep & my str(album of t) & sep & my str(duration of t) & sep & my str(player position) & sep & "" & sep & my str(persistent ID of t)
                on error
                    set st to ""
                    try
                        set st to my str(current stream title)
                    end try
                    return s & sep & st & sep & "" & sep & "" & sep & "" & sep & "" & sep & "" & sep & "stream"
                end try
            end tell
            """
        }
    }

    /// Music exposes artwork as raw image bytes on the current track.
    public static let musicArtwork = """
    tell application "Music"
        try
            return raw data of artwork 1 of current track
        on error
            return ""
        end try
    end tell
    """

    /// Jumps to `seconds` into the current track. Formatted with a "." decimal
    /// separator whatever the user's locale, since AppleScript source expects it.
    public static func seek(to seconds: Double, for source: PlayerSource) -> String {
        let app = source == .spotify ? "Spotify" : "Music"
        let value = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), max(0, seconds))
        return "tell application \"\(app)\" to set player position to \(value)"
    }

    public static func command(_ command: PlayerCommand, for source: PlayerSource) -> String {
        let app = source == .spotify ? "Spotify" : "Music"
        return "tell application \"\(app)\" to \(command.rawValue)"
    }
}
