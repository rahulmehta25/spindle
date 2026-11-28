import Foundation
import Testing
@testable import SpindleCore

private func snapshot(_ title: String, album: String = "Album", artist: String = "Artist",
                      state: PlaybackState = .playing, duration: TimeInterval? = 200) -> NowPlaying {
    NowPlaying(source: .spotify, state: state, title: title, artist: artist, album: album,
               duration: duration, position: nil, trackID: "spotify:track:\(title)")
}

/// Plays `track` for `seconds`, observing every 3 s like the app's poll.
private func play(_ log: inout SessionLog, _ track: NowPlaying, from start: Date, seconds: Int) -> Date {
    var t = start
    log.record(track, at: t)
    var elapsed = 0
    while elapsed < seconds {
        let step = min(3, seconds - elapsed)
        t = t.addingTimeInterval(TimeInterval(step))
        log.record(track, at: t)
        elapsed += step
    }
    return t
}

@Suite("Listening sessions")
struct SessionLogTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func countsOnlyTracksHeardLongEnough() {
        var log = SessionLog()
        var t = play(&log, snapshot("Skipped"), from: start, seconds: 9)
        t = play(&log, snapshot("Kept"), from: t, seconds: 45)
        #expect(log.sessions.count == 1)
        #expect(log.sessions[0].playedTracks.map(\.title) == ["Kept"])
        #expect(abs(log.sessions[0].playedTracks[0].listened - 45) < 0.001)
        _ = t
    }

    @Test func shortTracksNeedHalfTheirLength() {
        var log = SessionLog()
        _ = play(&log, snapshot("Interlude", duration: 40), from: start, seconds: 21)
        #expect(log.sessions[0].playedTracks.count == 1)
    }

    @Test func pausedTimeDoesNotCount() {
        var log = SessionLog()
        var t = play(&log, snapshot("Song"), from: start, seconds: 20)
        for _ in 0..<20 { // paused for a minute
            t = t.addingTimeInterval(3)
            log.record(snapshot("Song", state: .paused), at: t)
        }
        t = play(&log, snapshot("Song"), from: t, seconds: 5)
        #expect(abs(log.sessions[0].tracks[0].listened - 25) < 0.001)
    }

    @Test func aLongSilenceStartsANewSession() {
        var log = SessionLog()
        var t = play(&log, snapshot("Night"), from: start, seconds: 60)
        t = t.addingTimeInterval(SessionLog.idleGap + 60)
        _ = play(&log, snapshot("Morning"), from: t, seconds: 60)
        #expect(log.sessions.count == 2)
        #expect(log.visibleSessions.first?.playedTracks.first?.title == "Morning")
    }

    @Test func aMissedPollCannotCreditHoursWithoutAPosition() {
        var log = SessionLog()
        var song = snapshot("Song")
        song.position = nil
        log.record(song, at: start)
        log.record(song, at: start.addingTimeInterval(600)) // e.g. the Mac slept
        #expect(log.sessions[0].tracks[0].listened == SessionLog.maxStep)
    }

    @Test func throttledPollsStillCountFullyFromThePlayerPosition() {
        var log = SessionLog()
        var song = snapshot("Song")
        song.capturedAt = start
        song.position = 0
        log.record(song, at: start)
        song.capturedAt = start.addingTimeInterval(25)
        song.position = 25 // one poll 25 s later, as under App Nap
        log.record(song, at: start.addingTimeInterval(25))
        #expect(abs(log.sessions[0].tracks[0].listened - 25) < 0.001)
    }

    @Test func aForwardSeekIsNotCountedAsListening() {
        var log = SessionLog()
        var song = snapshot("Song")
        song.capturedAt = start
        song.position = 10
        log.record(song, at: start)
        song.capturedAt = start.addingTimeInterval(3)
        song.position = 150 // scrubbed ahead
        log.record(song, at: start.addingTimeInterval(3))
        #expect(log.sessions[0].tracks[0].listened <= 4)
    }

    @Test func groupsTracksByAlbumInListeningOrder() {
        var log = SessionLog()
        var t = play(&log, snapshot("A1", album: "First"), from: start, seconds: 40)
        t = play(&log, snapshot("B1", album: "Second"), from: t, seconds: 40)
        t = play(&log, snapshot("A2", album: "First"), from: t, seconds: 40)
        let albums = log.sessions[0].albums
        #expect(albums.map(\.album) == ["First", "Second"])
        #expect(albums[0].tracks.map(\.title) == ["A1", "A2"])
        _ = t
    }

    @Test func forgetsSessionsAfterTheRetentionWindow() {
        var log = SessionLog()
        let end = play(&log, snapshot("Old"), from: start, seconds: 60)
        let earlyPrune = log.prune(retention: 86_400, now: end.addingTimeInterval(3_600))
        #expect(!earlyPrune)
        let latePrune = log.prune(retention: 86_400, now: end.addingTimeInterval(86_401))
        #expect(latePrune)
        #expect(log.sessions.isEmpty)
    }

    @Test func dropsEndedSessionsWhereNothingCounted() {
        var log = SessionLog()
        let end = play(&log, snapshot("Skip"), from: start, seconds: 6)
        let whileLive = log.prune(retention: 86_400, now: end.addingTimeInterval(60))
        #expect(!whileLive)
        let afterEnd = log.prune(retention: 86_400, now: end.addingTimeInterval(SessionLog.idleGap + 1))
        #expect(afterEnd)
    }

    @Test func survivesAJSONRoundTrip() throws {
        var log = SessionLog()
        _ = play(&log, snapshot("Song"), from: start, seconds: 60)
        let data = try JSONEncoder().encode(log)
        let decoded = try JSONDecoder().decode(SessionLog.self, from: data)
        #expect(decoded.sessions == log.sessions)
    }

    @Test func namesSessionsByTimeOfDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let locale = Locale(identifier: "en_US")
        func session(_ hour: Int, day: Int = 28) throws -> ListeningSession {
            let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)))
            return ListeningSession(startedAt: date, lastActiveAt: date)
        }
        #expect(try session(9).title(calendar: calendar, locale: locale) == "Saturday morning")
        #expect(try session(19).title(calendar: calendar, locale: locale) == "Saturday evening")
        // 1 AM Sunday is still Saturday night.
        #expect(try session(1, day: 29).title(calendar: calendar, locale: locale) == "Saturday late night")
    }
}

@Suite("Perspective layout")
struct PerspectiveTests {
    let flat = TurntableLayout(showTonearm: true, showPlinth: true)
    let tilted = TurntableLayout(showTonearm: true, showPlinth: true, tilt: 28 * .pi / 180)

    @Test func flatProjectionIsIdentity() {
        let p = flat.project(x: 0.3, y: -0.7, z: 0.2)
        #expect(p.x == 0.3 && p.y == -0.7)
    }

    @Test func tiltForeshortensAndPutsTheFrontCloser() {
        let back = tilted.project(x: 1, y: 1, z: 0)
        let front = tilted.project(x: 1, y: -1, z: 0)
        #expect(back.y < 1 && front.y > -1)        // foreshortened vertically
        #expect(abs(front.x) > abs(back.x))        // nearer edge looks wider
        #expect(tilted.size(forRecordRadius: 100).height < flat.size(forRecordRadius: 100).height)
    }

    @Test func raisedPartsMoveUpTheScreen() {
        let onDeck = tilted.project(x: 0, y: 0, z: 0)
        let raised = tilted.project(x: 0, y: 0, z: 0.1)
        #expect(raised.y > onDeck.y)
    }

    @Test func fittingCentresTheProjectedDrawing() {
        let size = tilted.size(forRecordRadius: 120)
        let r = tilted.recordRadius(fittingWidth: size.width, height: size.height)
        #expect(abs(r - 120) < 1e-9)
        let origin = tilted.deckOrigin(fittingWidth: size.width, height: size.height)
        let b = tilted.projectedBounds
        #expect(abs(origin.x + b.minX * r) < 1e-9)
        #expect(abs(origin.y + b.minY * r) < 1e-9)
    }
}
