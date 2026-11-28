import Foundation
import Testing
@testable import SpindleCore

private let sep = String(NowPlayingParser.separator)

private func line(_ fields: String...) -> String { fields.joined(separator: sep) }

@Suite("Parsing player output")
struct ParserTests {
    @Test func parsesSpotifyAndConvertsMilliseconds() throws {
        let output = line("playing", "Pink + White", "Frank Ocean", "Blonde", "184516", "12.5",
                          "https://i.scdn.co/image/abc", "spotify:track:3xKsf9qdS1CyvXSMEid6g8")
        let np = try #require(NowPlayingParser.parse(output, source: .spotify))
        #expect(np.state == .playing)
        #expect(np.title == "Pink + White")
        #expect(np.artist == "Frank Ocean")
        #expect(np.album == "Blonde")
        #expect(np.duration == 184.516)
        #expect(np.position == 12.5)
        #expect(np.artworkURL?.host == "i.scdn.co")
        #expect(np.trackKey == "spotify:spotify:track:3xKsf9qdS1CyvXSMEid6g8")
    }

    @Test func parsesMusicSecondsAndCommaDecimals() throws {
        let output = line("paused", "Teardrop", "Massive Attack", "Mezzanine", "330,6", "61,25", "", "8F3A2B")
        let np = try #require(NowPlayingParser.parse(output, source: .music))
        #expect(np.state == .paused)
        #expect(np.duration == 330.6)
        #expect(np.position == 61.25)
        #expect(np.artworkURL == nil)
    }

    @Test func keepsSeparatorFreeCharactersInTitles() throws {
        let output = line("playing", "A | B\tC", "Artist", "Album", "200", "1", "", "id")
        let np = try #require(NowPlayingParser.parse(output, source: .music))
        #expect(np.title == "A | B\tC")
    }

    @Test(arguments: ["stopped", "", "playing", "playing\(sep)only-two"])
    func rejectsStoppedOrTruncatedOutput(_ output: String) {
        #expect(NowPlayingParser.parse(output, source: .spotify) == nil)
    }

    @Test func rejectsTrackWithNoTitleAndNoID() {
        let output = line("playing", "", "", "", "", "", "", "")
        #expect(NowPlayingParser.parse(output, source: .music) == nil)
    }

    @Test func treatsZeroDurationAsUnknown() throws {
        let output = line("playing", "Live Radio", "", "", "0", "", "", "stream")
        let np = try #require(NowPlayingParser.parse(output, source: .music))
        #expect(np.duration == nil)
        #expect(np.progress(at: Date()) == nil)
    }

    @Test func rejectsNonWebArtworkURLs() {
        #expect(NowPlayingParser.artworkURL("file:///etc/passwd") == nil)
        #expect(NowPlayingParser.artworkURL("not a url") == nil)
        #expect(NowPlayingParser.artworkURL("https://example.com/a.jpg") != nil)
    }

    @Test(arguments: [
        ("playing", PlaybackState.playing),
        ("paused", .paused),
        ("stopped", .stopped),
        ("fast forwarding", .playing),
        ("«constant ****kPSP»", .playing),
        ("«constant ****kPSp»", .paused),
        ("«constant ****kPSS»", .stopped),
    ])
    func mapsPlaybackStates(raw: String, expected: PlaybackState) {
        #expect(PlaybackState(appleScript: raw) == expected)
    }
}

@Suite("Choosing between players")
struct ArbiterTests {
    let spotifyPaused = NowPlaying(source: .spotify, state: .paused, title: "S", artist: "", album: "")
    let spotifyPlaying = NowPlaying(source: .spotify, state: .playing, title: "S", artist: "", album: "")
    let musicPaused = NowPlaying(source: .music, state: .paused, title: "M", artist: "", album: "")
    let musicPlaying = NowPlaying(source: .music, state: .playing, title: "M", artist: "", album: "")

    @Test func playingBeatsPaused() {
        #expect(SourceArbiter.choose([spotifyPaused, musicPlaying], preferred: .spotify)?.source == .music)
    }

    @Test func pausedTieGoesToMostRecentlyActive() {
        #expect(SourceArbiter.choose([spotifyPaused, musicPaused], preferred: .music)?.source == .music)
        #expect(SourceArbiter.choose([spotifyPaused, musicPaused], preferred: .spotify)?.source == .spotify)
    }

    @Test func playingTieGoesToPreferred() {
        #expect(SourceArbiter.choose([spotifyPlaying, musicPlaying], preferred: .music)?.source == .music)
    }

    @Test func emptyMeansNothingPlaying() {
        #expect(SourceArbiter.choose([], preferred: .spotify) == nil)
    }
}

@Suite("Playback clock")
struct ClockTests {
    let start = Date(timeIntervalSince1970: 1_000)

    @Test func extrapolatesWhilePlayingAndClamps() {
        let np = NowPlaying(source: .music, state: .playing, title: "T", artist: "", album: "",
                            duration: 100, position: 90, capturedAt: start)
        #expect(np.position(at: start.addingTimeInterval(5)) == 95)
        #expect(np.position(at: start.addingTimeInterval(60)) == 100)
        #expect(np.progress(at: start.addingTimeInterval(5)) == 0.95)
    }

    @Test func freezesWhilePaused() {
        let np = NowPlaying(source: .music, state: .paused, title: "T", artist: "", album: "",
                            duration: 100, position: 40, capturedAt: start)
        #expect(np.position(at: start.addingTimeInterval(30)) == 40)
    }

    @Test func ignoresPollJitterButNotSeeks() {
        let a = NowPlaying(source: .spotify, state: .playing, title: "T", artist: "", album: "",
                           duration: 200, position: 10, trackID: "x", capturedAt: start)
        var b = a
        b.capturedAt = start.addingTimeInterval(3)
        b.position = 13.4 // a normal poll, 0.4 s of drift
        #expect(!b.differsMeaningfully(from: a, at: start.addingTimeInterval(3)))

        b.position = 60 // the user scrubbed
        #expect(b.differsMeaningfully(from: a, at: start.addingTimeInterval(3)))

        var paused = a
        paused.state = .paused
        #expect(paused.differsMeaningfully(from: a, at: start))
        #expect(a.differsMeaningfully(from: nil))
    }
}

@Suite("Spin physics")
struct SpinPhysicsTests {
    let target = SpinPhysics.angularVelocity(rpm: 100.0 / 3.0)

    @Test func thirtyThreeRpmIsTwoHundredDegreesPerSecond() {
        #expect(abs(target - 200 * .pi / 180) < 1e-12)
    }

    @Test func spinsUpSmoothlyThenHoldsSpeed() {
        var physics = SpinPhysics()
        physics.step(dt: 1.0 / 60, targetVelocity: target)
        #expect(physics.velocity > 0 && physics.velocity < target * 0.1)

        for _ in 0..<(60 * 3) { physics.step(dt: 1.0 / 60, targetVelocity: target) }
        #expect(physics.isSettled(at: target, tolerance: target * 0.001))
    }

    @Test func coastsToAFullStop() {
        var physics = SpinPhysics()
        for _ in 0..<(60 * 3) { physics.step(dt: 1.0 / 60, targetVelocity: target) }
        physics.step(dt: 1.0 / 60, targetVelocity: 0)
        #expect(physics.velocity > target * 0.9) // still coasting right after pause
        for _ in 0..<(60 * 6) { physics.step(dt: 1.0 / 60, targetVelocity: 0) }
        #expect(physics.isAtRest)
    }

    @Test func angleStaysWrapped() {
        var physics = SpinPhysics()
        for _ in 0..<(60 * 20) { physics.step(dt: 1.0 / 60, targetVelocity: target) }
        #expect(physics.angle >= 0 && physics.angle < 2 * .pi)
    }

    @Test func clampsLongStalls() {
        var physics = SpinPhysics()
        physics.step(dt: 30, targetVelocity: target) // e.g. waking from sleep
        #expect(physics.angle < target * 0.1 + 1e-9)
    }
}

@Suite("Hands-on controls")
struct HandsOnTests {
    let arm = TonearmGeometry()

    @Test func holdingTheRecordStopsItWhereItIs() {
        var physics = SpinPhysics()
        for _ in 0..<120 { physics.step(dt: 1.0 / 60, targetVelocity: 3.49) }
        physics.hold(at: -0.5)
        #expect(physics.velocity == 0)
        #expect(abs(physics.angle - (2 * .pi - 0.5)) < 1e-9)
        physics.step(dt: 1.0 / 60, targetVelocity: 3.49)
        #expect(physics.velocity > 0) // the platter picks it back up
    }

    @Test func oneTurnAt33IsAboutOnePointEightSeconds() {
        #expect(abs(SpinPhysics.seconds(forRotation: 2 * .pi, rpm: 100.0 / 3.0) - 1.8) < 1e-9)
        #expect(SpinPhysics.seconds(forRotation: -.pi, rpm: 100.0 / 3.0) < 0)
    }

    @Test(arguments: [0.0, 0.25, 0.5, 0.9, 1.0])
    func draggingTheArmRoundTripsToProgress(progress: Double) throws {
        let angle = arm.playingAngle(progress: progress)
        let stylus = arm.stylus(at: angle)
        let pointed = arm.angle(towardX: stylus.x, y: stylus.y)
        #expect(abs(pointed - angle) < 1e-9)
        let back = try #require(arm.progress(atAngle: pointed))
        #expect(abs(back - progress) < 1e-6)
    }

    @Test func armOnTheRestIsNotASeek() {
        #expect(arm.progress(atAngle: arm.restAngle) == nil)
    }

    @Test func seekScriptUsesADotDecimalSeparator() {
        let script = PlayerScripts.seek(to: 83.456, for: .spotify)
        #expect(script == "tell application \"Spotify\" to set player position to 83.46")
        #expect(PlayerScripts.seek(to: -4, for: .music).hasSuffix("to 0.00"))
    }
}

@Suite("Tonearm and layout geometry")
struct GeometryTests {
    let arm = TonearmGeometry()

    @Test func restsOffTheRecord() {
        #expect(arm.distanceFromCenter(at: arm.restAngle) > 1.0)
    }

    @Test(arguments: [0.93, 0.8, 0.6, 0.47])
    func landsOnTheRequestedGroove(radius: Double) throws {
        let angle = try #require(arm.angle(forRadius: radius))
        #expect(abs(arm.distanceFromCenter(at: angle) - radius) < 1e-6)
        #expect(angle < arm.restAngle) // swings clockwise onto the record
    }

    @Test func tracksInwardAsTheSongPlays() {
        let start = arm.playingAngle(progress: 0)
        let middle = arm.playingAngle(progress: 0.5)
        let end = arm.playingAngle(progress: 1)
        #expect(start > middle && middle > end)
        #expect(arm.playingAngle(progress: nil) == start)
        #expect(arm.playingAngle(progress: 4) == end)
    }

    @Test func layoutFitsAndCentres() {
        let layout = TurntableLayout(showTonearm: true, showPlinth: true)
        let size = layout.size(forRecordRadius: 150)
        #expect(abs(layout.recordRadius(fittingWidth: size.width, height: size.height) - 150) < 1e-9)
        let centre = layout.recordCenter(fittingWidth: size.width, height: size.height)
        #expect(abs(centre.x - 1.2 * 150) < 1e-9)
        #expect(abs(centre.y - size.height / 2) < 1e-9)
    }

    @Test func recordOnlyLayoutIsCircular() {
        let layout = TurntableLayout(showTonearm: false, showPlinth: false)
        let size = layout.size(forRecordRadius: 100)
        #expect(size.width == size.height)
    }
}
