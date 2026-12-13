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
