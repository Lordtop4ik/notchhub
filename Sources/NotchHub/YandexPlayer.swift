import Foundation

/// AX nodes arrive in document order. My Vibe places the song text alongside
/// the seek slider and can append a "Трек …" trivia button after the player.
struct YandexPlayer {
    private var playerDepth: Int?
    private var lastText: (depth: Int, label: String)?
    private(set) var artist: String?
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
            albumID = nil
            linkTitle = nil
        }
        if role == "AXLink" {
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
                artist = String(text[..<divider.lowerBound])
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
