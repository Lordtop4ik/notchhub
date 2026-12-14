import Foundation
import Testing
@testable import NotchHub

@Test func playerPrefersTimelineToTriviaAndSidebar() {
    var player = YandexPlayer()
    player.visit(role: "AXStaticText", label: "My Collection", depth: 8)
    player.visit(role: "AXGroup", label: "Player", depth: 7)
    player.visit(role: "AXLink", label: "Album Example", depth: 9,
                 url: URL(string: "music-application://desktop/album?albumId=3325547"))
    player.visit(role: "AXSlider", label: "Manage volume", depth: 9)
    player.visit(role: "AXStaticText", label: "Magic Mamaliga", depth: 10)
    player.visit(role: "AXSlider", label: "Manage time code", depth: 10, timeline: true)
    player.visit(role: "AXButton", label: "Трек «Magic Mamaliga» держится на арпеджио", depth: 7)
    #expect(player.title == "Magic Mamaliga")
    #expect(player.albumID == "3325547")
}

@Test func nestedMarqueeKeepsArtistAndTitleInOrder() {
    var player = YandexPlayer()
    player.visit(role: "AXGroup", label: "Плеер", depth: 7)
    player.visit(role: "AXStaticText", label: "OMFO — Magic Mamaliga", depth: 11)
    player.visit(role: "AXSlider", label: "Таймкод", depth: 10, timeline: true)
    #expect(player.title == "Magic Mamaliga")
    #expect(player.artist == "OMFO")
}

@Test func unrelatedAlbumAndNavigationCannotBecomeCurrentCover() {
    var player = YandexPlayer()
    player.visit(role: "AXLink", label: "Album Other", depth: 9,
                 url: URL(string: "music-application://desktop/album?albumId=123"))
    player.visit(role: "AXStaticText", label: "My Collection", depth: 9)
    player.visit(role: "AXGroup", label: "Player", depth: 7)
    player.visit(role: "AXSlider", label: "Seek", depth: 9, timeline: true)
    #expect(player.title == nil && player.albumID == nil)
    #expect(YandexPlayer.coverURL(["coverUri": "avatars.yandex.net/get-music-content/123/%%"])?.lastPathComponent == "400x400")
    #expect(YandexPlayer.coverURL(["coverUri": "https://example.com/image"]) == nil)
}

@Test func ageBadgeBetweenSongAndSliderDoesNotEraseTitle() {
    var player = YandexPlayer()
    player.visit(role: "AXGroup", label: "Player", depth: 7)
    player.visit(role: "AXLink", label: "Album Antipositive, Pt. 2", depth: 9,
                 url: URL(string: "music-application://desktop/album?albumId=5826496"))
    player.visit(role: "AXStaticText", label: "Skibidi", depth: 10)
    player.visit(role: "AXImage", label: "Age restriction 18+", depth: 10)
    player.visit(role: "AXSlider", label: "Manage time code", depth: 10, timeline: true)
    #expect(player.title == "Skibidi")
    #expect(player.albumID == "5826496")
}

@Test func playerCollectsAllArtistsInsidePlaybackBar() {
    var player = YandexPlayer()
    player.visit(role: "AXGroup", label: "Player", depth: 7)
    for name in ["nicebeatzprod.", "Badda Boo", "Badda Boo"] {
        player.visit(role: "AXLink", label: "Artist " + name, depth: 9)
    }
    player.visit(role: "AXStaticText", label: "улетаю Badda Boo remix", depth: 10)
    player.visit(role: "AXSlider", label: "Seek", depth: 10, timeline: true)
    player.visit(role: "AXLink", label: "Artist Sidebar", depth: 7)
    #expect(player.artist == "nicebeatzprod., Badda Boo")
    #expect(player.title == "улетаю Badda Boo remix")
}

@Test func yandexRemixMatchesDurationAndCreditsInsteadOfFirstHit() {
    let original: [String: Any] = [
        "title": "Улетаю", "artists": [["name": "Badda Boo"]], "durationMs": 189570,
        "coverUri": "avatars.yandex.net/original/%%"
    ]
    let remix: [String: Any] = [
        "title": "улетаю (feat. Badda Boo)", "durationMs": 137280,
        "artists": [["name": "nicebeatzprod."], ["name": "Badda Boo"]],
        "albums": [["id": 29876230, "coverUri": "avatars.yandex.net/remix/%%"]]
    ]
    let track = YandexTrack(title: "улетаю Badda Boo remix", artist: "Badda Boo", duration: 137, albumID: nil)
    #expect(track.matchedCover(in: [original, remix])?.path == "/remix/400x400")
    #expect(track.matchedCover(in: [original]) == nil)
    let other = YandexTrack(title: track.title, artist: "Other", duration: 137, albumID: nil)
    #expect(other.matchedCover(in: [remix]) == nil)
    let album = YandexTrack(title: track.title, artist: "", duration: 0, albumID: "29876230")
    #expect(album.matchedCover(in: [original, remix])?.path == "/remix/400x400")
}

@Test func yandexUsesExactCreditsForAlternateRuntimeButPrefersTimedRelease() {
    let track = YandexTrack(title: "Around The World", artist: "Daft Punk", duration: 240, albumID: nil)
    var release: [String: Any] = [
        "title": "Around the World", "artists": [["name": "Daft Punk"]], "durationMs": 429530,
        "coverUri": "avatars.yandex.net/album/%%"
    ]
    #expect(track.matchedCover(in: [release])?.path == "/album/400x400")
    var edit = release
    edit["durationMs"] = 240100
    edit["coverUri"] = "avatars.yandex.net/edit/%%"
    #expect(track.matchedCover(in: [release, edit])?.path == "/edit/400x400")
    release["version"] = "RAW Dub"
    #expect(track.matchedCover(in: [release]) == nil)
    release["version"] = nil
    release["artists"] = [["name": "Daft Punk"], ["name": "Other"]]
    #expect(track.matchedCover(in: [release]) == nil)
}

@Test func soundtrackMatchesLocalizedVersionAndBandWithComma() {
    let track = YandexTrack(title: "Boogie Wonderland from \"Intouchables\"",
                            artist: "Earth, Wind & Fire", duration: 198, albumID: nil)
    #expect(track.searchTitle == "Boogie Wonderland")
    var song: [String: Any] = [
        "title": "Boogie Wonderland", "version": "из фильма «1+1»", "durationMs": 198290,
        "artists": [["name": "Earth, Wind & Fire"]], "coverUri": "avatars.yandex.net/movie/%%"
    ]
    #expect(track.matchedCover(in: [song])?.path == "/movie/400x400")
    song["version"] = "from \"Intouchables\""
    #expect(track.matchedCover(in: [song])?.path == "/movie/400x400")
    song["artists"] = [["name": "Earth, Wind & Fire Tribute Band"]]
    #expect(track.matchedCover(in: [song]) == nil)
}

@Test func compactPlayerTrackLinkProvidesAlbumID() {
    var player = YandexPlayer()
    player.visit(role: "AXGroup", label: "Player", depth: 10)
    player.visit(role: "AXSlider", label: "Manage time code", depth: 11, timeline: true)
    player.visit(role: "AXLink", label: "Track Rain and Thunder", depth: 13,
                 url: URL(string: "music-application://desktop/album/track?albumId=22216230&trackId=103699367"))
    player.visit(role: "AXLink", label: "Artist White Noise", depth: 13,
                 url: URL(string: "music-application://desktop/artist?artistId=15773924"))
    #expect(player.title == "Rain and Thunder")
    #expect(player.artist == "White Noise")
    #expect(player.albumID == "22216230")
}

@Test func myVibeSplitStaticTextExtractsArtistAndTitle() {
    var player = YandexPlayer()
    player.visit(role: "AXGroup", label: "Player", depth: 14)
    player.visit(role: "AXLink", label: "Single Молчу", depth: 17,
                 url: URL(string: "music-application://desktop/album?albumId=36655833"))
    player.visit(role: "AXStaticText", label: "HOLLYFLAME —", depth: 20)
    player.visit(role: "AXStaticText", label: "Молчу", depth: 20)
    player.visit(role: "AXSlider", label: "Manage time code", depth: 18, timeline: true)
    #expect(player.artist == "HOLLYFLAME")
    #expect(player.title == "Молчу")
    #expect(player.albumID == "36655833")
}

@Test func slashSeparatedTimePairsKeepPositionAndDurationStable() {
    let compact = YandexPlayer.parseTimePair("14 seconds / 2 minutes,")
    #expect(compact?.position == 14)
    #expect(compact?.duration == 120)

    let myVibe = YandexPlayer.parseTimePair("4 seconds /  2 minutes, 29 seconds")
    #expect(myVibe?.position == 4)
    #expect(myVibe?.duration == 149)

    let atStart = YandexPlayer.parseTimePair("/ 2 minutes,")
    #expect(atStart?.position == 0)
    #expect(atStart?.duration == 120)

    let russian = YandexPlayer.parseTimePair("1 минута 5 секунд / 3 минуты 20 секунд")
    #expect(russian?.position == 65)
    #expect(russian?.duration == 200)

    let clock = YandexPlayer.parseTimePair("0:14 / 2:00")
    #expect(clock?.position == 14)
    #expect(clock?.duration == 120)

    // Combined slash labels must never be summed into a single bogus duration.
    #expect(YandexPlayer.parseSingleDuration("14 seconds / 2 minutes,") == nil)
    #expect(YandexPlayer.parseSingleDuration("2 minutes,") == 120)
}

@Test func yandexPlayerTransportStateIgnoresQueueAndTrackListButtons() {
    var player = YandexPlayer()
    player.visit(role: "AXButton", label: "Pause", depth: 13)
    player.visit(role: "AXGroup", label: "Player", depth: 10)
    player.visit(role: "AXButton", label: "Fullscreen player", depth: 14)
    player.visit(role: "AXButton", label: "Playback", depth: 12)
    player.visit(role: "AXButton", label: "Playback queue", depth: 12)
    #expect(player.isPlaying == false)

    player.visit(role: "AXButton", label: "Pause", depth: 12)
    player.visit(role: "AXButton", label: "Playback queue", depth: 12)
    #expect(player.isPlaying == true)

    #expect(YandexPlayer.transportButtonPlayingState(for: "Playback queue") == nil)
    #expect(YandexPlayer.transportButtonPlayingState(for: "Fullscreen player") == nil)
    #expect(YandexPlayer.transportButtonPlayingState(for: "Pause") == true)
    #expect(YandexPlayer.transportButtonPlayingState(for: "Playback") == false)
}

@Test func windowOcclusionDetectsFullAndPartialCoverage() {
    let yandex = CGRect(x: 95, y: 44, width: 1280, height: 800)
    let fullFront = CGRect(x: 0, y: 33, width: 1470, height: 842)
    let partialFront = CGRect(x: 0, y: 33, width: 700, height: 842)
    let rightHalf = CGRect(x: 700, y: 33, width: 770, height: 842)

    #expect(!WindowOcclusion.isCovered(target: yandex, byAbove: []))
    #expect(!WindowOcclusion.isCovered(target: yandex, byAbove: [partialFront]))
    #expect(WindowOcclusion.isCovered(target: yandex, byAbove: [fullFront]))
    #expect(WindowOcclusion.isCovered(target: yandex, byAbove: [partialFront, rightHalf]))
}

@Test func occludedFrozenAXDoesNotForceResumeBackToPaused() {
    var sync = ElectronPlaybackSync.confirmedPaused
    // User presses Play while Yandex Music is occluded behind another window.
    sync.applyCommand(playing: true, trackPauseInAX: true)
    #expect(sync == .resumeRequested)

    // Occluded AX still reports frozen "Playback" (false) after cooldown expires.
    let staleAfterResume = sync.resolveAX(
        reportedPlaying: false, currentlyPlaying: true, isOccluded: true,
        changedTrack: false, positionAdvanced: false, inCooldown: false
    )
    #expect(staleAfterResume == nil)
    #expect(sync == .resumeRequested)

    // User presses Pause while still occluded -> must accept pause cleanly.
    sync.applyCommand(playing: false, trackPauseInAX: true)
    #expect(sync == .pauseRequested)
    let confirmedPause = sync.resolveAX(
        reportedPlaying: false, currentlyPlaying: false, isOccluded: true,
        changedTrack: false, positionAdvanced: false, inCooldown: false
    )
    #expect(confirmedPause == false)
    #expect(sync == .confirmedPaused)

    // Live playback started while occluded must not be killed by frozen false AX.
    sync = .live
    #expect(sync.resolveAX(
        reportedPlaying: false, currentlyPlaying: true, isOccluded: true,
        changedTrack: false, positionAdvanced: false, inCooldown: false
    ) == nil)

    // Once uncovered, live AX false confirms pause.
    #expect(sync.resolveAX(
        reportedPlaying: false, currentlyPlaying: true, isOccluded: false,
        changedTrack: false, positionAdvanced: false, inCooldown: false
    ) == false)
    #expect(sync == .confirmedPaused)
}

@Test func sidebarTimelineCannotReplaceCurrentSong() {
    var player = YandexPlayer()
    player.visit(role: "AXGroup", label: "Плеер", depth: 7)
    player.visit(role: "AXStaticText", label: "Current", depth: 10)
    player.visit(role: "AXSlider", label: "Таймкод", depth: 9, timeline: true)
    player.visit(role: "AXGroup", label: "Recommendations", depth: 7)
    player.visit(role: "AXLink", label: "Track Other", depth: 10)
    player.visit(role: "AXStaticText", label: "Unrelated", depth: 10)
    player.visit(role: "AXSlider", label: "Seek", depth: 9, timeline: true)
    #expect(player.title == "Current")
}

@Test func transportIgnoresPlaybackSettings() {
    for label in ["Autoplay", "Replay", "Display lyrics", "Playback speed", "Replay gain", "Скорость воспроизведения"] {
        #expect(YandexPlayer.transportButtonPlayingState(for: label) == nil)
    }
    #expect(YandexPlayer.transportButtonPlayingState(for: "Pause track") == true)
    #expect(YandexPlayer.transportButtonPlayingState(for: "Play track") == false)
}
