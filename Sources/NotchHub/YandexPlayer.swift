import CoreGraphics
import Foundation

/// Pure geometry check for whether an app window is completely occluded by opaque windows above it.
enum WindowOcclusion {
    static func isCovered(target: CGRect, byAbove covers: [CGRect]) -> Bool {
        guard target.width > 1, target.height > 1 else { return false }
        var remaining = [target]
        for cover in covers {
            guard cover.width > 0, cover.height > 0 else { continue }
            var next: [CGRect] = []
            for rect in remaining {
                let cut = rect.intersection(cover)
                if cut.isNull || cut.isEmpty {
                    next.append(rect)
                    continue
                }
                // Top strip
                if cut.minY > rect.minY {
                    next.append(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: cut.minY - rect.minY))
                }
                // Bottom strip
                if cut.maxY < rect.maxY {
                    next.append(CGRect(x: rect.minX, y: cut.maxY, width: rect.width, height: rect.maxY - cut.maxY))
                }
                // Left strip (between cut.minY and cut.maxY)
                if cut.minX > rect.minX {
                    next.append(CGRect(x: rect.minX, y: cut.minY, width: cut.minX - rect.minX, height: cut.height))
                }
                // Right strip (between cut.minY and cut.maxY)
                if cut.maxX < rect.maxX {
                    next.append(CGRect(x: cut.maxX, y: cut.minY, width: rect.maxX - cut.maxX, height: cut.height))
                }
            }
            remaining = next.filter { $0.width > 1 && $0.height > 1 }
            if remaining.isEmpty { return true }
            if remaining.count > 24 { return false }
        }
        return remaining.isEmpty
    }
}

/// Reconciles explicit user play/pause commands with AX transport button polls,
/// protecting against stale AX trees (right after a command or while the player window is occluded).
enum ElectronPlaybackSync: Equatable {
    case live
    case pauseRequested
    case resumeRequested
    case confirmedPaused

    mutating func applyCommand(playing: Bool, trackPauseInAX: Bool) {
        if playing {
            self = trackPauseInAX ? .resumeRequested : .live
        } else {
            self = trackPauseInAX ? .pauseRequested : .live
        }
    }

    /// Returns the resolved `isPlaying` value to apply, or `nil` if the AX sample should be ignored.
    mutating func resolveAX(
        reportedPlaying: Bool,
        currentlyPlaying: Bool,
        isOccluded: Bool,
        changedTrack: Bool,
        positionAdvanced: Bool,
        inCooldown: Bool
    ) -> Bool? {
        switch self {
        case .pauseRequested:
            // AX can still report the playing state briefly right after a pause command,
            // or indefinitely while the player window is occluded.
            if !reportedPlaying {
                self = .confirmedPaused
                return false
            }
            guard !isOccluded, changedTrack || positionAdvanced else { return nil }
            self = .live
            return true

        case .resumeRequested:
            // AX can still report "Playback" (paused) while occluded or briefly after resume.
            if reportedPlaying {
                self = .live
                return true
            }
            guard !isOccluded, !inCooldown else { return nil }
            self = .confirmedPaused
            return false

        case .live, .confirmedPaused:
            if inCooldown { return nil }
            // An occluded Electron window freezes its DOM/AX tree; do not let a frozen
            // paused button kill active playback while CoreAudio is running.
            if isOccluded && !reportedPlaying && currentlyPlaying {
                return nil
            }
            self = reportedPlaying ? .live : .confirmedPaused
            return reportedPlaying
        }
    }
}

/// AX nodes arrive in document order. My Vibe places the song text alongside
/// the seek slider and can append a "Трек …" trivia button after the player.
struct YandexPlayer {
    private var playerDepth: Int?
    private(set) var foundPlayer = false
    private var previousText: (depth: Int, label: String)?
    private var lastText: (depth: Int, label: String)?
    private(set) var artist: String?
    private var linkedArtists: [String] = []
    private var linkTitle: String?
    private(set) var title: String?
    private(set) var albumID: String?
    private(set) var isPlaying: Bool?

    static func transportButtonPlayingState(for label: String) -> Bool? {
        let lower = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty else { return nil }
        let nonTransport = ["playlist", "player", "queue", "плейлист", "плеер", "очеред"]
        if nonTransport.contains(where: lower.contains) { return nil }
        let words = lower.split(whereSeparator: { !$0.isLetter })
        if words.contains("pause") || words.contains("пауза") { return true }
        if lower == "playback" || words.contains("play") || words.contains("воспроизвести") ||
            words.contains("играть") { return false }
        return nil
    }

    mutating func visit(role: String, label: String, depth: Int, url: URL? = nil, timeline: Bool = false) {
        if let playerDepth, depth <= playerDepth { self.playerDepth = nil }
        let isPlayer = role == "AXGroup" && ["player", "плеер", "проигрыватель"].contains(label.lowercased())
        // Once the real transport is identified, ignore previews and sliders outside it.
        if foundPlayer && playerDepth == nil && !isPlayer { return }
        // An age or content badge may sit between the marquee and the slider.
        // Keep text inside the current player until the timeline consumes it.
        if role == "AXStaticText", !label.isEmpty {
            previousText = lastText
            lastText = (depth, label)
        } else if role != "AXImage" && !timeline && (playerDepth == nil || role == "AXSlider") {
            previousText = nil
            lastText = nil
        }
        if isPlayer {
            foundPlayer = true
            playerDepth = depth
            previousText = nil
            lastText = nil
            title = nil
            artist = nil
            linkedArtists.removeAll()
            albumID = nil
            linkTitle = nil
            isPlaying = nil
        }
        if role == "AXButton", playerDepth != nil,
           let state = Self.transportButtonPlayingState(for: label) {
            isPlaying = state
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
            if let url, url.scheme == "music-application", url.host == "desktop",
               (url.path == "/album" || url.path == "/album/track"),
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
            defer {
                previousText = nil
                lastText = nil
            }
            guard let lastText, (depth...depth + 2).contains(lastText.depth) else {
                title = linkTitle ?? title
                return
            }
            // When the artist link disappears, the marquee combines both fields
            // or splits them across adjacent static texts ("Artist —" + "Title").
            let text = lastText.label
            if let divider = text.range(of: " — ") ?? text.range(of: " – ") {
                if linkedArtists.count < 2 { artist = String(text[..<divider.lowerBound]) }
                title = String(text[divider.upperBound...])
            } else {
                if linkedArtists.count < 2, let previousText,
                   (depth...depth + 2).contains(previousText.depth),
                   let splitArtist = Self.leadingMarqueeArtist(previousText.label) {
                    artist = splitArtist
                }
                title = text
            }
        }
    }

    private static func leadingMarqueeArtist(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" —", " –", " -"] where trimmed.hasSuffix(suffix) {
            let name = String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return nil
    }

    /// Parses combined elapsed/duration labels such as "14 seconds / 2 minutes," or "/ 2 minutes,".
    static func parseTimePair(_ text: String) -> (position: Double, duration: Double)? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let left = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let right = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard let duration = parseSingleDuration(right), duration > 0 else { return nil }
        let position: Double
        if left.isEmpty {
            position = 0
        } else if let parsed = parseSingleDuration(left) {
            position = min(parsed, duration)
        } else {
            return nil
        }
        return (position: position, duration: duration)
    }

    static func parseSingleDuration(_ text: String) -> Double? {
        guard !text.contains("/") else { return nil }
        return parseClockTime(text) ?? parseHumanDuration(text)
    }

    static func parseClockTime(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let nums = parts.compactMap { Int($0) }
        guard nums.count == parts.count else { return nil }
        if nums.count == 2 {
            return Double(nums[0] * 60 + nums[1])
        }
        return Double(nums[0] * 3600 + nums[1] * 60 + nums[2])
    }

    static func parseHumanDuration(_ text: String) -> Double? {
        guard !text.contains("/") else { return nil }
        let lower = text.lowercased()
        guard lower.contains("hour") || lower.contains("час")
            || lower.contains("minute") || lower.contains("минут")
            || lower.contains("second") || lower.contains("секунд") else {
            return nil
        }
        let pattern = #"(\d+)\s*(hour|час|minute|минут|second|секунд)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        let matches = regex.matches(in: lower, range: range)
        guard !matches.isEmpty else { return nil }
        var total: Double = 0
        for m in matches {
            guard m.numberOfRanges >= 3,
                  let numRange = Range(m.range(at: 1), in: lower),
                  let unitRange = Range(m.range(at: 2), in: lower),
                  let val = Double(lower[numRange]) else { continue }
            let unit = lower[unitRange]
            if unit.hasPrefix("hour") || unit.hasPrefix("час") {
                total += val * 3600
            } else if unit.hasPrefix("minute") || unit.hasPrefix("минут") {
                total += val * 60
            } else {
                total += val
            }
        }
        return total >= 0 ? total : nil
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
