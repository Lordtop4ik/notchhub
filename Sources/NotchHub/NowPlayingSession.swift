import Foundation

/// One reader for all stable audio clients. Keep the last complete frame of
/// each remaining player while the set of observed applications changes.
@MainActor
final class NowPlayingObserver {
    private var process: Process?
    private var retryAfter = Date.distantPast
    private var sessions: [String: NowPlayingSession] = [:]

    subscript(bundle: String) -> MediaRemoteSnapshot? { sessions[bundle]?.snapshot }

    func observe(_ bundles: Set<String>, onChange: @escaping @MainActor (String) -> Void) {
        guard !bundles.isEmpty else { stop(); return }
        guard process == nil || bundles != Set(sessions.keys) else { return }
        guard Date() >= retryAfter,
              let script = Bundle.main.url(forResource: "NowPlaying", withExtension: "js") else { return }

        disconnect()
        sessions = sessions.filter { bundles.contains($0.key) }
        for bundle in bundles where sessions[bundle] == nil { sessions[bundle] = NowPlayingSession() }

        let reader = Process()
        let pipe = Pipe()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        reader.arguments = ["-l", "JavaScript", script.path, String(ProcessInfo.processInfo.processIdentifier)] + bundles.sorted()
        reader.standardOutput = pipe
        do { try reader.run() } catch {
            failed(onChange)
            return
        }
        process = reader
        Task { [weak self] in
            do {
                for try await line in pipe.fileHandleForReading.bytes.lines {
                    guard let self, self.process === reader else { return }
                    guard let frame = NowPlayingFrame.decode(line),
                          let session = self.sessions[frame.bundle] else { continue }
                    session.receive(frame.snapshot) { onChange(frame.bundle) }
                }
            } catch {
                // A failed pipe follows the same fallback path as an unexpected exit.
            }
            guard let self, self.process === reader else { return }
            self.failed(onChange)
        }
    }

    private func failed(_ onChange: @MainActor (String) -> Void) {
        let clients = Array(sessions.keys)
        stop()
        retryAfter = Date().addingTimeInterval(15)
        NotchLogger.log("Media", "Session reader unavailable, using player fallbacks")
        clients.forEach(onChange)
    }

    private func disconnect() {
        if let process, process.isRunning { process.terminate() }
        process = nil
        for session in sessions.values { session.cancelPendingUpdate() }
    }

    func stop() {
        guard process != nil || !sessions.isEmpty else { return }
        disconnect()
        sessions.removeAll()
    }
}

struct NowPlayingFrame: Decodable {
    let bundle: String
    let displayName, title, artist, album: String?
    let duration, elapsedTime, timestamp, playbackRate: Double?
    let artworkData: Data?

    static func decode(_ line: String) -> Self? {
        guard let frame = try? JSONDecoder().decode(Self.self, from: Data(line.utf8)),
              !frame.bundle.isEmpty else { return nil }
        return frame
    }

    var snapshot: MediaRemoteSnapshot? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, let playbackRate else { return nil }
        return MediaRemoteSnapshot(
            title: title, artist: artist ?? "", album: album ?? "",
            duration: max(0, duration ?? 0), elapsedTime: max(0, elapsedTime ?? 0),
            timestamp: timestamp.map { Date(timeIntervalSince1970: $0 / 1000) },
            playbackRate: playbackRate, isPlaying: playbackRate > 0.01,
            artworkData: artworkData, bundleIdentifier: bundle,
            displayName: displayName?.replacingOccurrences(of: "\u{00A0}", with: " ") ?? ""
        )
    }
}

@MainActor
final class NowPlayingSession {
    private var pendingUpdate: Task<Void, Never>?
    private(set) var snapshot: MediaRemoteSnapshot?

    func cancelPendingUpdate() {
        pendingUpdate?.cancel()
        pendingUpdate = nil
    }

    // On a skip a player can publish the next title with the previous song's
    // credits, duration and artwork for over a second. Only delay suspect samples.
    func receive(_ item: MediaRemoteSnapshot?, onChange: @escaping @MainActor () -> Void) {
        cancelPendingUpdate()
        // Artwork can arrive seconds later with a new timestamp but the exact
        // original elapsed time. Keep the playback clock anchored to the audio.
        var item = item
        if let old = snapshot, let next = item, old.isPlaying, next.isPlaying,
           old.title == next.title, old.artist == next.artist, old.album == next.album,
           old.duration == next.duration, old.elapsedTime == next.elapsedTime,
           old.artworkData == nil, next.artworkData != nil, old.timestamp != nil {
            item?.timestamp = old.timestamp
        }
        let publish = { [weak self] in
            guard let self else { return }
            self.snapshot = item
            onChange()
        }
        let oldCredits = snapshot?.artist == item?.artist && snapshot?.album == item?.album
        let titleOnlyChange = (snapshot?.duration ?? 0) > 0 && snapshot?.title != item?.title && snapshot?.duration == item?.duration
            && (oldCredits || snapshot?.artworkData == item?.artworkData)
        // Streams and radio stations legitimately omit the duration.
        let lostDuration = (snapshot?.duration ?? 0) > 0 && item?.duration == 0 && item?.title != snapshot?.title
        if item != nil && !titleOnlyChange && !lostDuration {
            publish()
            return
        }
        pendingUpdate = Task {
            do { try await Task.sleep(for: .milliseconds(1600)) } catch { return }
            publish()
        }
    }
}
