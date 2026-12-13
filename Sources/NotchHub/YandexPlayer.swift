import Foundation

/// AX nodes arrive in document order. My Vibe places the song text alongside
/// the seek slider and can append a "Трек …" trivia button after the player.
struct YandexPlayer {
    private var playerDepth: Int?
    private var lastText: (depth: Int, label: String)?
    private(set) var artist: String?
    private var linkedArtists: [String] = []
    private var linkTitle: String?
    private(set) var title: String?
    private(set) var albumID: String?

    mutating func visit(role: String, label: String, depth: Int, url: URL? = nil, timeline: Bool = false) {
        if let playerDepth, depth <= playerDepth { self.playerDepth = nil }
        // An age or content badge may sit between the marquee and the slider.
        // Keep text inside the current player until the timeline consumes it.
        if role == "AXStaticText", !label.isEmpty {
            lastText = (depth, label)
        } else if role != "AXImage" && !timeline && (playerDepth == nil || role == "AXSlider") {
            lastText = nil
        }
        if role == "AXGroup", ["player", "плеер", "проигрыватель"].contains(label.lowercased()) {
            playerDepth = depth
            lastText = nil
            title = nil
            artist = nil
            linkedArtists.removeAll()
            albumID = nil
            linkTitle = nil
        }
        if role == "AXLink" {
            if playerDepth != nil {
                for prefix in ["Artist ", "Исполнитель "] where label.hasPrefix(prefix) {
                    let name = String(label.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty && !linkedArtists.contains(name) {
                        linkedArtists.append(name)
                        artist = linkedArtists.joined(separator: ", ")
                    }
                }
            }
            if let url, url.scheme == "music-application", url.host == "desktop", url.path == "/album",
               let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "albumId" })?.value,
               value.wholeMatch(of: /[0-9]{1,18}/) != nil, playerDepth != nil {
                albumID = value
            }
            for prefix in ["Track ", "Трек "] where label.hasPrefix(prefix) {
                linkTitle = String(label.dropFirst(prefix.count))
                if playerDepth != nil { title = linkTitle }
            }
        }
        if timeline {
            defer { lastText = nil }
            guard let lastText, (depth...depth + 2).contains(lastText.depth) else {
                title = linkTitle ?? title
                return
            }
            // When the artist link disappears, the marquee combines both fields.
            let text = lastText.label
            if let divider = text.range(of: " — ") ?? text.range(of: " – ") {
                if linkedArtists.count < 2 { artist = String(text[..<divider.lowerBound]) }
                title = String(text[divider.upperBound...])
            } else {
                title = text
            }
        }
    }

    static func coverURL(_ result: [String: Any]) -> URL? {
        guard let uri = result["coverUri"] as? String else { return nil }
        let sized = uri.replacingOccurrences(of: "%%", with: "400x400")
        guard let url = URL(string: sized.hasPrefix("https://") ? sized : "https://" + sized),
              url.scheme == "https", let host = url.host,
              host == "avatars.yandex.net" || host == "avatars.mds.yandex.net" else { return nil }
        return url
    }
}

/// Yandex search may rank the original above the currently playing remix.
struct YandexTrack {
    let title: String
    let artist: String
    let duration: Double
    let albumID: String?

    private func normalized(_ text: String) -> String {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    // The player localizes soundtrack credits separately from the song title.
    var searchTitle: String {
        guard let suffix = title.range(of: #"(?i)\s+from\s+["“«]"#, options: .regularExpression)
        else { return title }
        return String(title[..<suffix.lowerBound])
    }

    func matchedCover(in results: [[String: Any]]) -> URL? {
        let expected = normalized(title)
        guard !expected.isEmpty else { return nil }
        let fullArtist = normalized(artist)
        let performers = Set(artist.components(separatedBy: ", ").map(normalized).filter { !$0.isEmpty })
        var best: (score: Int, url: URL)?
        for track in results {
            let albums = track["albums"] as? [[String: Any]] ?? []
            if let albumID {
                if let album = albums.first(where: { ($0["id"] as? NSNumber)?.stringValue == albumID }) {
                    return YandexPlayer.coverURL(album) ?? YandexPlayer.coverURL(track)
                }
                continue
            }
            guard let name = track["title"] as? String else { continue }
            let version = track["version"] as? String ?? ""
            let full = normalized(name + " " + version)
            let artists = track["artists"] as? [[String: Any]] ?? []
            let credits = artists.compactMap { ($0["name"] as? String).map(normalized) }
            let names = Set(credits)
            // A comma can be part of a single band name, e.g. Earth, Wind & Fire.
            let sameCredits = fullArtist == credits.joined(separator: " ") || performers == names
            let common = sameCredits ? names.count : performers.intersection(names).count
            guard performers.isEmpty || common > 0 else { continue }
            let seconds = ((track["durationMs"] as? NSNumber)?.doubleValue ?? 0) / 1000
            let timed = duration > 0 && seconds > 0
            let durationMatches = timed && abs(seconds - duration) <= 2
            // The desktop player can show "remix" where the catalog lists "(feat. …)".
            let base = normalized(name.components(separatedBy: " (feat.").first ?? name)
            let exact = full == expected
            // A radio edit can share the title and credits but have a different runtime.
            // Only use it as a fallback after checking all duration matches.
            if timed && !durationMatches {
                guard exact, !performers.isEmpty, sameCredits else { continue }
            }
            guard exact || (durationMatches && common > 0 && !base.isEmpty &&
                            (expected == base || expected.hasPrefix(base + " "))) else { continue }
            guard let url = YandexPlayer.coverURL(track) ?? albums.first.flatMap(YandexPlayer.coverURL) else { continue }
            let score = (durationMatches ? 100 : 0) + (exact ? 10 : 0) + common
            if score > (best?.score ?? -1) { best = (score, url) }
        }
        return best?.url
    }
}
