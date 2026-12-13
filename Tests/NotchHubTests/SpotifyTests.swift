import Testing
@testable import NotchHub

@Test func spotifySnapshotWithLocalizedPositionAndCover() throws {
    let track = try #require(MediaController.parseSnapshot(
        "playing|||Song|||Artist|||Album|||17,25|||219,5|||https://i.scdn.co/image/test"
    ))
    #expect(track.isPlaying)
    #expect(track.title == "Song")
    #expect(track.artist == "Artist")
    #expect(track.album == "Album")
    #expect(track.position == 17.25)
    #expect(track.duration == 219.5)
    #expect(track.artworkURL == "https://i.scdn.co/image/test")
}
