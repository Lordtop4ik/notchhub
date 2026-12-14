import AppKit
import Foundation
import Testing
@testable import NotchHub

private func decodeSession(_ line: String) -> MediaRemoteSnapshot? {
    NowPlayingFrame.decode(line)?.snapshot
}

@Test func sessionKeepsTrackAndArtworkTogether() throws {
    let item = try #require(decodeSession(
        #"{"bundle":"org.example.player","title":"Трек","artist":"Artist","album":"Album","duration":180.5,"elapsedTime":5,"timestamp":1700000000000,"playbackRate":1,"artworkData":"AQID"}"#
    ))
    #expect(item.title == "Трек")
    #expect(item.artist == "Artist")
    #expect(item.album == "Album")
    #expect(item.artworkData == Data([1, 2, 3]))
    #expect(item.currentPosition(at: Date(timeIntervalSince1970: 1700000010)) == 15)
    #expect(item.currentPosition(at: Date(timeIntervalSince1970: 1700000200)) == 180.5)
}

@Test func pauseAndLostSession() throws {
    let item = try #require(decodeSession(
        #"{"bundle":"org.example.player","title":"Song","elapsedTime":12,"timestamp":1000,"playbackRate":0}"#
    ))
    #expect(!item.isPlaying)
    #expect(item.currentPosition() == 12)
    #expect(item.artworkData == nil)
    #expect(decodeSession("{}") == nil)
    #expect(decodeSession(#"{"bundle":"org.example.player","title":"  ","playbackRate":1}"#) == nil)
}

@MainActor
@Test func identicalTitlesStillResetProgressAndCover() throws {
    let media = MediaController(observePlayback: false)
    let cover = try #require(NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?.tiffRepresentation)
    func song(_ artist: String, _ album: String, _ position: Double) -> MediaRemoteSnapshot {
        MediaRemoteSnapshot(title: "Home", artist: artist, album: album, duration: 230,
                            elapsedTime: position, timestamp: nil, playbackRate: 1, isPlaying: true,
                            artworkData: cover, bundleIdentifier: "ru.yandex.desktop.music", displayName: "Yandex Music")
    }
    media.applyMediaRemoteSnapshot(song("A", "Live", 90))
    let token = media.trackChangeToken
    media.applyMediaRemoteSnapshot(song("B", "Studio", 0))
    #expect(media.position == 0)
    #expect(media.artist == "B")
    #expect(media.trackChangeToken == token + 1)
    #expect(media.artworkFlipToken == 1)
    media.applyMediaRemoteSnapshot(song("B", "Studio", 25))
    media.applyMediaRemoteSnapshot(song("B", "Acoustic", 0))
    #expect(media.position == 0)
    #expect(media.trackChangeToken == token + 2)
    #expect(media.artworkFlipToken == 2)
    media.applyMediaRemoteSnapshot(song("B", "", 0))
    #expect(media.album == "Acoustic")
    #expect(media.trackChangeToken == token + 2)
}

@MainActor
@Test func remotePauseKeepsExactPositionAndRejectsUnnamedClients() throws {
    let media = MediaController(observePlayback: false)
    func sample(_ id: String, _ playing: Bool, _ seconds: Double) -> MediaRemoteSnapshot {
        MediaRemoteSnapshot(title: "Song", artist: "Performer", album: "", duration: 120,
                            elapsedTime: seconds, timestamp: nil, playbackRate: playing ? 1 : 0, isPlaying: playing,
                            artworkData: nil, bundleIdentifier: id, displayName: "Player")
    }
    media.applyMediaRemoteSnapshot(sample("player", true, 14))
    media.applyMediaRemoteSnapshot(sample("player", false, 14.5))
    #expect(!media.isPlaying)
    #expect(media.position == 14.5)
    media.applyMediaRemoteSnapshot(sample("", true, 0))
    #expect(media.activeBundleID == "player")
    #expect(!media.isPlaying)
}

@MainActor
@Test func skipDoesNotPairNewTitleWithOldCover() async throws {
    let session = NowPlayingSession()
    var updates = 0
    func send(_ line: String) {
        session.receive(decodeSession(line)) { updates += 1 }
    }
    send(#"{"bundle":"org.example.player","title":"First","artist":"A","duration":180,"playbackRate":1,"artworkData":"AQID"}"#)
    send("{}")
    send(#"{"bundle":"org.example.player","title":"Second","playbackRate":1}"#)
    send(#"{"bundle":"org.example.player","title":"Second","artist":"A","duration":180,"playbackRate":1}"#)
    send(#"{"bundle":"org.example.player","title":"Second","artist":"B","duration":0,"playbackRate":0,"artworkData":"BAUG"}"#)
    send(#"{"bundle":"org.example.player","title":"Second","artist":"A","duration":180,"playbackRate":1,"artworkData":"AQID"}"#)
    #expect(updates == 1)
    #expect(session.snapshot?.title == "First")
    send(#"{"bundle":"org.example.player","title":"Second","artist":"B","duration":105,"playbackRate":1,"artworkData":"BAUG"}"#)
    #expect(updates == 2)
    #expect(session.snapshot?.artist == "B")
    send(#"{"bundle":"org.example.player","title":"Third","artist":"B","duration":105,"playbackRate":1,"artworkData":"BAUG"}"#)
    // The main actor can be busy rendering other suites when the timer fires.
    for _ in 0..<100 {
        if updates >= 3 { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(updates == 3)
    #expect(session.snapshot?.title == "Third")
}

@MainActor
@Test func lateArtworkDoesNotRewindPlaybackOrBlockSeeking() throws {
    let session = NowPlayingSession()
    func send(_ line: String) throws -> Double {
        session.receive(decodeSession(line)) {}
        let item = try #require(session.snapshot)
        return item.currentPosition(at: Date(timeIntervalSince1970: 110))
    }
    let before = try send(#"{"bundle":"org.example.player","title":"Track","duration":94,"elapsedTime":0.36,"timestamp":100000,"playbackRate":1}"#)
    let after = try send(#"{"bundle":"org.example.player","title":"Track","duration":94,"elapsedTime":0.36,"timestamp":105000,"playbackRate":1,"artworkData":"AQID"}"#)
    #expect(before == after)
    #expect(session.snapshot?.artworkData == Data([1, 2, 3]))
    let sought = try send(#"{"bundle":"org.example.player","title":"Track","duration":94,"elapsedTime":40,"timestamp":109000,"playbackRate":1,"artworkData":"AQID"}"#)
    #expect(sought == 41)
}

@Test func audioSubscriptionsSurviveGapsAndIgnoreShortSounds() {
    var clients = AudioClients()
    let player = "org.example.podcast"
    let browser = "org.example.browser"
    #expect(clients.update([player], retaining: nil).isEmpty)
    #expect(clients.update([player, "chime"], retaining: nil) == [player])
    #expect(clients.update([browser], retaining: player) == [player])
    #expect(clients.update([player, browser], retaining: player) == [player, browser])
    #expect(clients.update([player], retaining: player) == [player, browser])
    #expect(clients.update([player], retaining: player) == [player])
    #expect(clients.update([], retaining: player) == [player])
    #expect(clients.update([], retaining: nil).isEmpty)
}

@MainActor
@Test func unrelatedPlayersWithSameTitleCannotShareProgress() throws {
    let media = MediaController(observePlayback: false)
    let stream = try #require(decodeSession(
        #"{"bundle":"org.example.radio","displayName":"Example Radio","title":"Live","playbackRate":1}"#
    ))
    let podcast = try #require(decodeSession(
        #"{"bundle":"org.example.podcast","displayName":"Example Podcasts","title":"Live","elapsedTime":81,"duration":600,"playbackRate":1.5}"#
    ))
    media.applyMediaRemoteSnapshot(podcast)
    #expect(media.activeBundleID == "org.example.podcast")
    #expect(media.activeAppName == "Example Podcasts")
    #expect(media.position == 81)
    let radio = NowPlayingSession()
    radio.receive(stream) { media.applyMediaRemoteSnapshot(stream) }
    #expect(media.activeBundleID == "org.example.radio")
    #expect(media.artist == "Example Radio")
    #expect(media.duration == 0)
    #expect(media.position == 0)
    #expect(media.isPlaying)
    #expect(NowPlayingFrame.decode(#"{"bundle":"org.example.radio"}"#)?.snapshot == nil)
    #expect(NowPlayingFrame.decode(#"{"title":"Missing owner","playbackRate":1}"#) == nil)
}

@MainActor
@Test func browserAndDedicatedPlayersUseTheSameFrameFormat() throws {
    let media = MediaController(observePlayback: false)
    let cases: [(String, MediaSource)] = [
        ("com.apple.Safari", .browser), ("com.spotify.client", .spotify),
        ("com.apple.Music", .music), ("org.videolan.vlc", .otherApp), ("org.example.new", .otherApp)
    ]
    let cover = try #require(NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?.tiffRepresentation)
    for (bundle, source) in cases {
        let line = #"{"bundle":"\#(bundle)","title":"Track","artist":"Artist","album":"Album","duration":180,"playbackRate":1,"artworkData":"\#(cover.base64EncodedString())"}"#
        let snapshot = try #require(decodeSession(line))
        media.applyMediaRemoteSnapshot(snapshot)
        #expect(media.activeBundleID == bundle)
        #expect(media.source == source)
        #expect(media.artwork?.isValid == true)
    }
}

@MainActor
@Test func vinylKeepsOutgoingLabelUntilNewCoverArrives() throws {
    let first = try #require(NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?.tiffRepresentation)
    let second = try #require(NSImage(systemSymbolName: "star", accessibilityDescription: nil)?.tiffRepresentation)
    for bundle in ["ru.yandex.desktop.music", "org.example.player"] {
        let media = MediaController(observePlayback: false)
        func show(_ title: String, _ cover: Data?) {
            media.applyMediaRemoteSnapshot(MediaRemoteSnapshot(
                title: title, artist: "Artist", album: "", duration: 180, elapsedTime: 0,
                timestamp: nil, playbackRate: 1, isPlaying: true, artworkData: cover,
                bundleIdentifier: bundle, displayName: "Player"))
        }
        show("First", first)
        let outgoing = try #require(media.artwork)
        let disc = media.vinylTrack
        let token = media.artworkFlipToken
        show("Skipped", nil)
        show("Next", nil)
        show("Next", nil)
        #expect(media.title == "Next")
        #expect(media.artwork === outgoing)
        #expect(media.vinylTrack == disc)
        show("Next", second)
        let incoming = try #require(media.artwork)
        #expect(incoming !== outgoing)
        #expect(media.artworkFlipToken == token + 1)
        show("Next", nil)
        show("Next", second)
        #expect(media.artwork === incoming)
        #expect(media.artworkFlipToken == token + 1)
    }
}
