import AppKit
import ApplicationServices
import CoreAudio
import CoreGraphics
import Foundation
import Observation

enum MediaSource: String, Equatable {
    case music = "Music"
    case spotify = "Spotify"
    case youtube = "YouTube"
    case browser = "Browser"
    case otherApp = "Audio"
    case none = ""
}

// Only a resolved cover for a different track can advance the animation.
// Repeated player polls, replacement app icons and retries never advance it.
struct CoverSequence {
    private var track: String?
    private(set) var token = 0

    mutating func accept(_ query: String) {
        let key = query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !key.isEmpty, key != track else { return }
        if track != nil { token += 1 }
        track = key
    }
}

@MainActor
@Observable
final class MediaController {
    var title: String = "Nothing Playing" {
        didSet { if oldValue != title && sliderSeek != nil { cancelSliderSeek() } }
    }
    var artist: String = "Open Music, Spotify, or YouTube"
    var album: String = ""
    var isPlaying: Bool = false
    var source: MediaSource = .none
    var activeAppName: String = ""
    var activeBundleID: String = "" {
        didSet {
            if oldValue != activeBundleID {
                coverTimeout?.cancel()
                coverSequence = CoverSequence()
            }
        }
    }
    var hasActiveTrack: Bool = false
    var isPausedGraceActive: Bool = false
    var position: Double = 0
    var duration: Double = 0
    var artwork: NSImage?
    private var coverSequence = CoverSequence()
    private var coverTimeout: Task<Void, Never>?
    private(set) var vinylSkip: VinylSkip?
    var vinylTrack: String {
        if waitsForCover { return "\(activeBundleID)|\(artworkFlipToken)" }
        return "\(activeBundleID)|\(title)|\(artist)"
    }
    var artworkFlipToken: Int { waitsForCover ? coverSequence.token : trackChangeToken }

    private func acceptCover(_ image: NSImage?) {
        coverTimeout?.cancel()
        coverTimeout = nil
        if waitsForCover { coverSequence.accept("\(artist)|\(title)|\(album)") }
        artwork = image
    }

    // The animation captures the outgoing label when the next cover arrives.
    // Keep that image and its token together while metadata runs ahead of artwork.
    private func holdOutgoingCover() {
        coverTimeout?.cancel()
        guard artwork != nil else { return }
        coverTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            // A track without artwork must not keep the previous song's cover forever.
            self?.acceptCover(nil)
        }
    }

    var trackChangeToken: Int = 0
    private(set) var isTrackChangePeekActive = false

    /// True while playing, or for 8 seconds after pausing before automatically falling back to Tray files / idle.
    var shouldShowInClosedNotch: Bool {
        isPlaying || (hasActiveTrack && isPausedGraceActive)
    }

    private let mediaRemote = MediaRemoteBridge()
    private var isMediaRemoteActive: Bool = false
    private var remotePlaybackRate = 1.0
    private var mediaRemoteRequest = 0
    private var yandexAXLogCount: Int = 0
    private var lastArtworkDataHash: Int?
    private var lastArtworkURLString: String?
    private var lastArtworkLookupKey: String?
    private var artworkRetryAfter: Date?
    private var artworkLookupTask: Task<Void, Never>?
    private var lastMusicArtworkTrackKey: String?
    private var lastBrowserQueryAt: Date = .distantPast
    private var playerSync: ElectronPlaybackSync = .live
    private var fastRefreshTask: Task<Void, Never>?
    private let coverCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 12
        return cache
    }()
    private var playbackFocus = PlaybackFocus()
    private var pendingAudioBundleID: String = ""
    private var consecutiveAudioTicks: Int = 0
    private var manualPauseCooldownUntil: Date = .distantPast
    private var pauseGraceTask: Task<Void, Never>?
    private var trackPeekTask: Task<Void, Never>?
    private var mediaKeyMonitor: Any?
    private var mediaKeyTap: MediaKeyTap?
    private var lastPlayerPosition: Double?
    private var sliderSeek: Task<Void, Never>?
    private(set) var pendingSeekFraction: Double?
    private var seekPendingUntil = Date.distantPast
    private var lastProgressTick = ProcessInfo.processInfo.systemUptime
    var waitsForCover: Bool { isMediaRemoteActive || activeBundleID == Self.yandexID }

    private static let yandexID = "ru.yandex.desktop.music"
    private let sessions = NowPlayingObserver()
    private var audioClients = AudioClients()
    private var observers: [NSObjectProtocol] = []
    private var wakeObservers: [NSObjectProtocol] = []
    private var audioPollTimer: Timer?
    private var mediaRemotePollTimer: Timer?
    private var metadataPollTimer: Timer?
    private var progressTimer: Timer?

    init(observePlayback: Bool = true) {
        guard observePlayback else { return }
        setupDistributedObservers()
        setupWakeObservers()
        setupHardwareMediaKeyMonitor()

        if mediaRemote.isAvailable {
            mediaRemote.startObserving { [weak self] in
                Task { @MainActor in
                    self?.refreshMediaRemote()
                }
            }
            refreshMediaRemote()
            mediaRemotePollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshMediaRemote()
                }
            }
        }

        pollActiveAudioProcesses()
        refreshDedicatedPlayers()

        // Fast, zero-overhead CoreAudio process output check (0.35s for crisp pause/play response)
        audioPollTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollActiveAudioProcesses()
            }
        }

        // Dedicated player & browser metadata refresh
        metadataPollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshDedicatedPlayers()
            }
        }

        let clock = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.advanceProgress(at: ProcessInfo.processInfo.systemUptime) }
        }
        progressTimer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func advanceProgress(at now: TimeInterval) {
        defer { lastProgressTick = now }
        guard isPlaying, duration > 0 else { return }
        let rate = isMediaRemoteActive ? remotePlaybackRate : 1
        position = min(position + max(0, now - lastProgressTick) * rate, duration)
    }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    // MARK: - Universal CoreAudio Output Detection (macOS 14.2+)

    private static let ignoredAudioBundles: Set<String> = [
        "com.apple.mediaremoted",
        "com.apple.audiomxd",
        "com.apple.controlcenter",
        "com.apple.cmio.ContinuityCaptureAgent",
        "com.apple.avconferenced",
        "com.apple.assistantd",
        "com.apple.CoreSpeech",
        "com.apple.universalaccessd",
        "com.apple.accessibility.heard",
        "com.apple.AccessibilitySettingsSearchExtension",
        "com.apple.corespeechd_system",
        "com.apple.PowerChime",
        "com.apple.cloudpaird",
        "systemsoundserverd",
        "com.apple.replayd",
        "ru.keyboop.app",
        "local.notchhub.app"
    ]

    private static let knownBrowserBundles: [String] = [
        "com.duckduckgo.macos.browser",
        "com.apple.Safari",
        "com.google.Chrome",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "org.mozilla.firefox",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
        "com.kagi.kagimacOS"
    ]

    // MARK: - Native macOS MediaRemote Now Playing (Exact Title, Artwork, Progress & Focus)

    func refreshMediaRemote() {
        guard mediaRemote.isAvailable else { return }
        // Empty results are normal when playback hasn't started yet.
        mediaRemoteRequest += 1
        let request = mediaRemoteRequest
        mediaRemote.fetchSnapshot { [weak self] snapshot in
            Task { @MainActor in
                guard let self, self.mediaRemoteRequest == request else { return }
                self.applyMediaRemoteSnapshot(self.focusedSnapshot ?? snapshot)
            }
        }
    }

    private var focusedSnapshot: MediaRemoteSnapshot? {
        sessions[playbackFocus.selected ?? activeBundleID]
    }

    func applyMediaRemoteSnapshot(_ snap: MediaRemoteSnapshot?) {
        guard let snap else {
            if isMediaRemoteActive {
                isMediaRemoteActive = false
                if !activeBundleID.isEmpty {
                    let stillRunning = NSWorkspace.shared.runningApplications.contains {
                        $0.bundleIdentifier == activeBundleID
                    }
                    if !stillRunning {
                        resetToIdle()
                    } else if isPlaying {
                        setPlayingState(false)
                    }
                }
            }
            return
        }

        let bid = snap.bundleIdentifier
        guard !bid.isEmpty else { return }
        // A paused session can stay registered while another app outputs audio.
        if bid != activeBundleID && !snap.isPlaying && hasActiveTrack { return }
        if let selected = playbackFocus.selected, selected != bid { return }
        isMediaRemoteActive = true
        remotePlaybackRate = snap.playbackRate.isFinite && snap.playbackRate > 0 ? snap.playbackRate : 1
        playerSync = .live
        let isBrowser = Self.isBrowserBundle(bid)
        let resolvedAppName = snap.displayName.isEmpty || isBrowser
            ? NSRunningApplication.runningApplications(withBundleIdentifier: bid).first?.localizedName ?? friendlyName(for: bid)
            : snap.displayName

        let resolvedSource: MediaSource
        if bid == "com.apple.Music" {
            resolvedSource = .music
        } else if bid == "com.spotify.client" {
            resolvedSource = .spotify
        } else if isBrowser {
            let mentionsYT = snap.artist.localizedCaseInsensitiveContains("youtube")
                || snap.title.localizedCaseInsensitiveContains("youtube")
                || snap.album.localizedCaseInsensitiveContains("youtube")
            if mentionsYT {
                resolvedSource = .youtube
            } else if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first,
                      let winTitle = Self.axFrontWindowTitle(for: app.processIdentifier),
                      winTitle.localizedCaseInsensitiveContains("YouTube") {
                resolvedSource = .youtube
            } else {
                resolvedSource = .browser
            }
        } else {
            resolvedSource = .otherApp
        }

        let sameClient = (activeBundleID == bid)
        // An incomplete update may fill in missing credits without starting a new song.
        let sameTrack = sameClient && title == snap.title
            && (snap.artist.isEmpty || artist.isEmpty || artist == activeAppName || artist == snap.artist)
            && (snap.album.isEmpty || album.isEmpty || album == snap.album)
        let clientChanged = !sameClient
        let trackChanged = !sameTrack

        if trackChanged {
            cancelSliderSeek()
            invalidateArtworkRequests()
            if clientChanged { artwork = nil }
        }
        let resolvedArtist: String
        if !snap.artist.isEmpty {
            resolvedArtist = snap.artist
        } else if sameTrack && !artist.isEmpty && artist != activeAppName {
            resolvedArtist = artist
        } else {
            resolvedArtist = resolvedAppName
        }

        self.source = resolvedSource
        self.activeBundleID = bid
        self.activeAppName = resolvedAppName
        self.title = snap.title
        self.artist = resolvedArtist
        if !snap.album.isEmpty || trackChanged {
            self.album = snap.album
        }
        if snap.duration > 0 || trackChanged {
            self.duration = snap.duration
        }
        if snap.duration > 0 || trackChanged || snap.isPlaying {
            syncPosition(snap.currentPosition(), reset: trackChanged, paused: !snap.isPlaying)
        }
        self.hasActiveTrack = true

        if let data = snap.artworkData, !data.isEmpty {
            let hash = data.hashValue
            if (hash != lastArtworkDataHash || trackChanged || artwork == nil),
               let image = NSImage(data: data), image.isValid {
                invalidateArtworkRequests()
                lastArtworkDataHash = hash
                acceptCover(image)
            }
        }
        let needsCover = lastArtworkDataHash == nil
        if trackChanged && needsCover {
            holdOutgoingCover()
            if resolvedSource == .youtube {
                fetchYouTubeThumbnailByTitle(snap.title)
            }
        }

        if resolvedSource == .spotify, trackChanged,
           needsCover || snap.artist.isEmpty || snap.album.isEmpty || snap.duration <= 0 {
            // Fill gaps only. MediaRemote remains authoritative for playback and position.
            let expectedTitle = snap.title
            Task.detached(priority: .utility) { [weak self] in
                guard let info = Self.querySpotify(), info.title == expectedTitle else { return }
                await MainActor.run {
                    guard let self, self.isMediaRemoteActive, self.source == .spotify,
                          self.title == info.title,
                          self.artist == info.artist || self.artist == self.activeAppName,
                          self.album.isEmpty || self.album == info.album else { return }
                    if self.album.isEmpty { self.album = info.album }
                    if self.artist == self.activeAppName && !info.artist.isEmpty { self.artist = info.artist }
                    if self.duration <= 0 { self.duration = info.duration }
                    if self.lastArtworkDataHash == nil, let url = info.artworkURL {
                        self.lastArtworkURLString = url
                        self.fetchArtwork(from: url)
                    }
                }
            }
        }

        if bid == Self.yandexID, needsCover, !snap.title.isEmpty {
            lookupMultiProviderArtwork(query: "\(snap.artist) \(snap.title)", yandex: YandexTrack(title: snap.title, artist: snap.artist,
                                                           duration: snap.duration, albumID: nil))
        }

        if trackChanged || Date() >= manualPauseCooldownUntil {
            setPlayingState(snap.isPlaying)
            if snap.isPlaying && trackChanged { notifyTrackChanged(title) }
        }
    }

    private static func isBrowserBundle(_ id: String) -> Bool {
        knownBrowserBundles.contains(where: id.hasPrefix) || id.contains("WebKit")
    }

    private static func isMediaBundle(_ id: String) -> Bool {
        isBrowserBundle(id) || [yandexID, "com.apple.Music", "com.spotify.client",
                               "org.videolan.vlc", "com.colliderli.iina"].contains(id)
    }

    private func pollActiveAudioProcesses() {
        if Date() < manualPauseCooldownUntil {
            return
        }

        let activeProcs = Self.readRunningAudioProcesses()
        let candidates = activeProcs.map { proc in
            let app = resolveOwningApplication(for: proc)
            return (proc: proc, app: app, id: app?.bundleIdentifier ?? proc.bundleID)
        }
        var ids = candidates.map(\.id)
        let current = activeBundleID
        let retainCurrent = !current.isEmpty && (ids.contains(current) ||
            (sessions[current] != nil && !NSRunningApplication.runningApplications(withBundleIdentifier: current).isEmpty))
        let clients = audioClients.update(Set(ids), retaining: retainCurrent ? current : nil)
        sessions.observe(clients) { [weak self] bundle in
            guard let self, (self.playbackFocus.selected ?? self.activeBundleID) == bundle else { return }
            if let snapshot = self.sessions[bundle] {
                NotchLogger.log("Media", "Session \(bundle) playing=\(snapshot.isPlaying) artwork=\(snapshot.artworkData != nil)")
                self.applyMediaRemoteSnapshot(snapshot)
            } else {
                self.refreshMediaRemote()
            }
        }

        // A paused player can keep its output open. Prefer a confirmed session
        // over accessibility polling, including for previously unknown apps.
        if Set(ids).count > 1 {
            ids.removeAll { sessions[$0]?.isPlaying == false }
        }
        if sessions[Self.yandexID] == nil, ids.contains(where: { Self.isBrowserBundle($0) }),
           let app = candidates.first(where: { $0.id == Self.yandexID })?.app {
            let paused: Bool
            if activeBundleID == Self.yandexID {
                paused = playerSync == .confirmedPaused || playerSync == .pauseRequested
            } else {
                let ax = Self.readUniversalMediaAXState(for: app.processIdentifier, logDetails: false, yandex: true)
                paused = ax?.isPlaying == false && ax?.isOccluded == false
            }
            if paused { ids.removeAll { $0 == Self.yandexID } }
        }
        let mediaIDs = Set(ids.filter { Self.isMediaBundle($0) || sessions[$0] != nil })
        let previousFocus = playbackFocus.selected
        let focused = playbackFocus.update(mediaIDs, current: activeBundleID,
                                           frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        // Don't bounce to another source on a one-poll dropout or a short sound.
        if let focused, !mediaIDs.contains(focused) { return }
        if focused == nil && !mediaIDs.isEmpty { return }
        let selected = focused ?? (ids.contains(activeBundleID) ? activeBundleID : ids.first)
        if let selected, let snapshot = sessions[selected],
           !isMediaRemoteActive || activeBundleID != selected {
            applyMediaRemoteSnapshot(snapshot)
        }
        if isMediaRemoteActive {
            guard let selected, selected != activeBundleID, !isPlaying || focused != nil else { return }
            isMediaRemoteActive = false
        }

        if selected == "com.spotify.client" || selected == "com.apple.Music" {
            pendingAudioBundleID = ""
            consecutiveAudioTicks = 0
            if selected != activeBundleID && previousFocus != focused { refreshDedicatedPlayers() }
            return
        }

        if let (proc, resolvedApp, bundleID) = candidates.first(where: { $0.id == selected }) {
            let appName = resolvedApp?.localizedName ?? friendlyName(for: bundleID)

            // Known media streams have already passed the stability check.
            if focused != nil || (hasActiveTrack && bundleID == activeBundleID) {
                pendingAudioBundleID = bundleID
                consecutiveAudioTicks = 3
            } else if bundleID == pendingAudioBundleID {
                consecutiveAudioTicks += 1
            } else {
                pendingAudioBundleID = bundleID
                consecutiveAudioTicks = 1
            }
            guard consecutiveAudioTicks >= 3 else { return }

            let isBrowser = Self.isBrowserBundle(bundleID) || proc.bundleID.contains("WebKit")

            let bundleChanged = (self.activeBundleID != bundleID)
            if bundleChanged {
                cancelSliderSeek()
                fastRefreshTask?.cancel()
                playerSync = .live
                self.artwork = nil
                invalidateArtworkRequests()
                lastPlayerPosition = nil
                self.duration = 0
                self.position = 0
                self.lastBrowserQueryAt = .distantPast
                NotchLogger.log("Media", "active audio switched: '\(self.activeBundleID)' -> '\(bundleID)' (\(appName))")
            }

            // Electron can keep the output device running indefinitely while paused.
            if playerSync == .live || playerSync == .resumeRequested { setPlayingState(true) }
            self.hasActiveTrack = true
            self.activeBundleID = bundleID
            self.activeAppName = appName

            if bundleChanged || self.source != .youtube {
                self.source = isBrowser ? .browser : .otherApp
            }

            if bundleChanged {
                title = "Playing in \(appName)"
                artist = isBrowser ? "Browser Audio" : appName
                album = ""
            }

            let interval = bundleID == "ru.yandex.desktop.music" ? 0.6 : 1.2
            if Date().timeIntervalSince(lastBrowserQueryAt) >= interval {
                lastBrowserQueryAt = Date()
                updateExternalMediaMetadata(app: resolvedApp, bundleID: bundleID, appName: appName, isBrowser: isBrowser)
            } else if self.title == "Nothing Playing" {
                self.title = "Playing in \(appName)"
                self.artist = isBrowser ? "Browser Media" : appName
                if !isBrowser, !waitsForCover, let url = resolvedApp?.bundleURL {
                    self.artwork = NSWorkspace.shared.icon(forFile: url.path)
                }
            }
        } else {
            pendingAudioBundleID = ""
            consecutiveAudioTicks = 0
            if source == .browser || source == .youtube || source == .otherApp {
                if playerSync == .pauseRequested || playerSync == .resumeRequested { playerSync = .live }
                if isPlaying {
                    setPlayingState(false)
                }
                let runningApp = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == activeBundleID }
                if runningApp == nil {
                    resetToIdle()
                } else if (source == .youtube || source == .browser),
                          let app = runningApp,
                          !Self.hasOpenWindows(for: app.processIdentifier) {
                    resetToIdle()
                }
            }
        }
    }

    private func applyPlaybackCommand(_ playing: Bool) {
        let waitForPlayer = source == .otherApp && !isMediaRemoteActive
            && activeBundleID == Self.yandexID && AXIsProcessTrusted()
        playerSync.applyCommand(playing: playing, trackPauseInAX: waitForPlayer)
        setPlayingState(playing)
    }

    private func applyPlayerState(_ info: YandexAXState, changedTrack: Bool) {
        guard let playing = info.isPlaying else { return }
        if let resolved = playerSync.resolveAX(
            reportedPlaying: playing,
            currentlyPlaying: isPlaying,
            isOccluded: info.isOccluded,
            changedTrack: changedTrack,
            positionAdvanced: info.position > position + 1,
            inCooldown: Date() < manualPauseCooldownUntil
        ) {
            setPlayingState(resolved)
        }
    }

    // Electron may return the same cached slider value while its window is covered.
    private func updatePlayerPosition(_ info: YandexAXState, changedTrack: Bool) {
        if changedTrack {
            seekPendingUntil = .distantPast
            lastPlayerPosition = nil
            position = 0
            duration = 0
        }
        guard info.duration > 0, info.position.isFinite else { return }
        duration = info.duration
        syncPosition(info.position, reset: false)
    }

    private func syncPosition(_ value: Double, reset: Bool, paused: Bool = false) {
        if reset {
            lastPlayerPosition = nil
            seekPendingUntil = .distantPast
        }
        guard value.isFinite else { return }
        let sample = duration > 0 ? min(duration, max(0, value)) : max(0, value)
        guard sliderSeek == nil, (sample != lastPlayerPosition || paused), Date() >= seekPendingUntil else { return }
        let movedBack = lastPlayerPosition.map { sample < $0 - 1 } ?? false
        let initial = lastPlayerPosition == nil
        lastPlayerPosition = sample
        guard initial || movedBack || sample > position + 1 || !isPlaying || paused else { return }
        position = sample
        lastProgressTick = ProcessInfo.processInfo.systemUptime
    }

    private func setPlayingState(_ playing: Bool) {
        guard playing != isPlaying else { return }
        if playing {
            lastProgressTick = ProcessInfo.processInfo.systemUptime
            pauseGraceTask?.cancel()
            pauseGraceTask = nil
            isPausedGraceActive = false
            isPlaying = true
        } else {
            isPlaying = false
            trackPeekTask?.cancel()
            isTrackChangePeekActive = false
            if hasActiveTrack { startPauseGraceTimer() }
        }
    }

    private func startPauseGraceTimer() {
        pauseGraceTask?.cancel()
        isPausedGraceActive = true
        pauseGraceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self else { return }
            if !self.isPlaying {
                self.isPausedGraceActive = false
            }
        }
    }

    private func notifyTrackChanged(_ newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != "Nothing Playing",
              !trimmed.hasPrefix("Playing in "),
              trimmed != "Yandex Music",
              trimmed != "Яндекс Музыка" else {
            return
        }
        trackChangeToken += 1
        triggerTrackChangePeek()
    }

    private func triggerTrackChangePeek() {
        trackPeekTask?.cancel()
        isTrackChangePeekActive = true
        trackPeekTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2800))
            guard !Task.isCancelled, let self else { return }
            self.isTrackChangePeekActive = false
        }
    }

    private func installPlayerRouting() {
        guard mediaKeyTap == nil, AXIsProcessTrusted() else { return }
        mediaKeyTap = MediaKeyTap { [weak self] key in
            guard let self, self.hasActiveTrack, !self.activeBundleID.isEmpty,
                  let command = MediaRemoteBridge.Command(mediaKey: key),
                  self.source == .music || self.source == .spotify ||
                  (self.source == .otherApp && (self.duration > 0 || self.isMediaRemoteActive || self.activeBundleID == Self.yandexID))
            else { return false }
            let target = self.activeBundleID
            Task { @MainActor [weak self] in
                guard let self, self.activeBundleID == target else { return }
                NotchLogger.log("Media", "Routing hardware key \(key) to \(target)")
                switch command {
                case .togglePlayPause: self.togglePlayPause()
                case .next: self.nextTrack()
                case .previous: self.previousTrack()
                }
            }
            return true
        }
        NotchLogger.log("Media", mediaKeyTap == nil ? "Media key routing unavailable" : "Media key routing enabled")
    }

    private func setupWakeObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.handleSystemWake()
                }
            }
            wakeObservers.append(obs)
        }
    }

    private func handleSystemWake() {
        if let tap = mediaKeyTap {
            if !tap.ensureEnabled() {
                tap.invalidate()
                mediaKeyTap = nil
                installPlayerRouting()
            }
        } else {
            installPlayerRouting()
        }
        sessions.stop()
        audioClients = AudioClients()
        lastProgressTick = ProcessInfo.processInfo.systemUptime
        manualPauseCooldownUntil = .distantPast
        seekPendingUntil = .distantPast
        artworkRetryAfter = nil
        lastBrowserQueryAt = .distantPast
        NotchLogger.log("Media", "System woke — refreshed media state & key tap")
        refreshMediaRemote()
        pollActiveAudioProcesses()
        refreshDedicatedPlayers()
    }

    private func setupHardwareMediaKeyMonitor() {
        installPlayerRouting()
        mediaKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] event in
            guard event.subtype.rawValue == 8 else { return }
            let data1 = event.data1
            let keyCode = (data1 & 0xFFFF0000) >> 16
            let keyFlags = data1 & 0x0000FFFF
            let isKeyDown = ((keyFlags & 0xFF00) >> 8) == 0xA
            guard isKeyDown else { return }

            // 16 = NX_KEYTYPE_PLAY, 17 = NX_KEYTYPE_NEXT, 18 = NX_KEYTYPE_PREVIOUS, 19 = FAST, 20 = REWIND
            if keyCode == 16 {
                Task { @MainActor in
                    guard let self, self.hasActiveTrack else { return }
                    let nextPlaying = !self.isPlaying
                    self.applyPlaybackCommand(nextPlaying)
                    NotchLogger.log("Media", "hardware key PLAY/PAUSE -> nextPlaying=\(nextPlaying)")
                    if !nextPlaying {
                        self.consecutiveAudioTicks = 0
                        self.pendingAudioBundleID = ""
                        self.manualPauseCooldownUntil = Date().addingTimeInterval(0.9)
                    } else {
                        self.manualPauseCooldownUntil = Date().addingTimeInterval(0.5)
                    }
                    self.scheduleFastMetadataRefreshes()
                }
            } else if keyCode == 17 || keyCode == 18 || keyCode == 19 || keyCode == 20 {
                Task { @MainActor in
                    guard let self else { return }
                    self.vinylSkip = VinylSkip(direction: keyCode == 17 || keyCode == 19 ? .forward : .backward,
                                                fromTrack: self.vinylTrack)
                    NotchLogger.log("Media", "hardware key \(keyCode == 17 || keyCode == 19 ? "NEXT" : "PREV") pressed")
                    self.scheduleFastMetadataRefreshes()
                }
            }
        }
    }

    private func scheduleFastMetadataRefreshes() {
        fastRefreshTask?.cancel()
        let token = trackChangeToken
        fastRefreshTask = Task { [weak self] in
            // Relative delays. Stop as soon as the new track arrives.
            for delay in [80, 140, 240, 450, 600] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self, self.trackChangeToken == token else { return }
                if self.activeBundleID == "ru.yandex.desktop.music", !self.isMediaRemoteActive,
                   let app = NSRunningApplication.runningApplications(withBundleIdentifier: self.activeBundleID).first {
                    self.lastBrowserQueryAt = Date()
                    self.updateExternalMediaMetadata(app: app, bundleID: self.activeBundleID,
                                                     appName: self.activeAppName, isBrowser: false)
                } else {
                    self.lastBrowserQueryAt = .distantPast
                    self.refreshMediaRemote()
                    self.refreshDedicatedPlayers()
                    self.pollActiveAudioProcesses()
                }
            }
        }
    }

    func refreshAfterPermissionGranted() {
        installPlayerRouting()
        lastBrowserQueryAt = .distantPast
        lastArtworkLookupKey = nil
        refreshMediaRemote()
        pollActiveAudioProcesses()
        refreshDedicatedPlayers()
    }

    private func resolveOwningApplication(for proc: ActiveAudioProcess) -> NSRunningApplication? {
        // Avoid fetching Launch Services properties for every process on every audio tick.
        if let direct = NSRunningApplication(processIdentifier: proc.pid),
           let bid = direct.bundleIdentifier,
           !bid.contains("WebKit") && !bid.contains(".helper") {
            return direct
        }

        if proc.bundleID.contains("WebKit") {
            let webkitBrowsers = ["com.duckduckgo.macos.browser", "com.apple.Safari", "com.kagi.kagimacOS"]
            if isPlaying, webkitBrowsers.contains(activeBundleID),
               let current = NSRunningApplication.runningApplications(withBundleIdentifier: activeBundleID).first {
                return current
            }
            if let front = NSWorkspace.shared.frontmostApplication,
               let fbid = front.bundleIdentifier,
               webkitBrowsers.contains(fbid) {
                return front
            }
            for bid in webkitBrowsers {
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first {
                    return app
                }
            }
        }

        if let range = proc.bundleID.range(of: ".helper") {
            let base = String(proc.bundleID[..<range.lowerBound])
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: base).first {
                return app
            }
        }

        return NSRunningApplication.runningApplications(withBundleIdentifier: proc.bundleID).first
    }

    private func friendlyName(for bundleID: String) -> String {
        if bundleID.contains("duckduckgo") { return "DuckDuckGo" }
        if bundleID.contains("Safari") { return "Safari" }
        if bundleID.contains("Chrome") { return "Chrome" }
        if bundleID.contains("thebrowser") { return "Arc" }
        if bundleID.contains("brave") { return "Brave" }
        if bundleID.contains("firefox") { return "Firefox" }
        if bundleID.contains("yandex") { return "Yandex Music" }
        if bundleID.contains("WebKit") { return "Browser" }
        return bundleID.components(separatedBy: ".").last ?? "Audio"
    }

    private func updateExternalMediaMetadata(
        app: NSRunningApplication?,
        bundleID: String,
        appName: String,
        isBrowser: Bool
    ) {
        let appIcon: NSImage? = isBrowser || waitsForCover ? nil : app?.bundleURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
        let axURL = (isBrowser && app != nil) ? Self.axBrowserURL(for: app!.processIdentifier) : nil

        // 0. For browsers, prefer the specific tab that is actively playing audio (speaker/mute icon)
        // instead of the currently focused tab (e.g. Google Sheets while YouTube plays in a background tab).
        if isBrowser, let app,
           let audioTabTitle = Self.axPlayingBrowserTabTitle(for: app.processIdentifier),
           !audioTabTitle.isEmpty {
            applyExternalWindowTitle(
                audioTabTitle,
                browserURL: nil,
                appName: appName,
                isBrowser: true,
                fallbackIcon: appIcon,
                playingTab: true
            )
            return
        }

        // 1. For non-browser desktop/Electron media apps, try universal AX player-bar extraction first
        // (works across Yandex Music, Tidal, Deezer, SoundCloud, VLC, etc. without per-app hardcoding).
        if !isBrowser, let app,
           let axInfo = Self.readUniversalMediaAXState(for: app.processIdentifier, logDetails: yandexAXLogCount < 4, yandex: bundleID == Self.yandexID) {
            if yandexAXLogCount < 4 { yandexAXLogCount += 1 }
            let prevTitle = self.title
            let trackChanged = !axInfo.title.isEmpty && (prevTitle != axInfo.title ||
                (!axInfo.artist.isEmpty && artist != appName && artist != axInfo.artist))
            self.source = .otherApp
            self.album = ""
            if !axInfo.title.isEmpty {
                self.title = axInfo.title
            }
            if !axInfo.artist.isEmpty {
                self.artist = axInfo.artist
            } else if prevTitle != self.title || self.artist.isEmpty {
                self.artist = appName
            }
            applyPlayerState(axInfo, changedTrack: trackChanged)
            if playerSync != .pauseRequested {
                updatePlayerPosition(axInfo, changedTrack: trackChanged)
            }
            if trackChanged && waitsForCover { holdOutgoingCover() }
            if isPlaying && trackChanged { notifyTrackChanged(title) }
            if !axInfo.title.isEmpty || axInfo.albumID != nil {
                let query = axInfo.title.isEmpty ? "" : "\(axInfo.artist) \(axInfo.title)"
                let preferYandex = bundleID.localizedCaseInsensitiveContains("yandex")
                lookupMultiProviderArtwork(
                    query: query,
                    yandex: preferYandex ? YandexTrack(title: axInfo.title, artist: axInfo.artist,
                                                       duration: axInfo.duration, albumID: axInfo.albumID) : nil,
                    fallbackIcon: appIcon,
                    clearCurrentArtworkOnStart: trackChanged && !preferYandex
                )
            } else if lastArtworkLookupKey == nil, self.artwork == nil, let appIcon {
                self.artwork = appIcon
            }
            return
        }

        // Avoid replacing a known song with the app window title during a player redraw.
        if bundleID == "ru.yandex.desktop.music", lastArtworkLookupKey != nil { return }

        // 2. Prefer Accessibility AXUIElement window title (works cleanly for DuckDuckGo and other apps)
        if let app, let axTitle = Self.axFrontWindowTitle(for: app.processIdentifier), !axTitle.isEmpty {
            applyExternalWindowTitle(
                axTitle,
                browserURL: axURL,
                appName: appName,
                isBrowser: isBrowser,
                fallbackIcon: appIcon
            )
            return
        }

        // 2. Fallback to CoreGraphics window title
        if let app, let winTitle = Self.frontWindowTitle(for: app.processIdentifier), !winTitle.isEmpty {
            applyExternalWindowTitle(
                winTitle,
                browserURL: axURL,
                appName: appName,
                isBrowser: isBrowser,
                fallbackIcon: appIcon
            )
            return
        }

        // 3. AppleScript-capable browsers (Safari, Chrome, Arc, Brave, Edge)
        let scriptableBrowsers: [String: (appName: String, isSafari: Bool)] = [
            "com.apple.Safari": ("Safari", true),
            "com.google.Chrome": ("Google Chrome", false),
            "company.thebrowser.Browser": ("Arc", false),
            "com.brave.Browser": ("Brave Browser", false),
            "com.microsoft.edgemac": ("Microsoft Edge", false)
        ]

        if let browserInfo = scriptableBrowsers[bundleID] {
            Task.detached(priority: .utility) { [weak self] in
                let tab = Self.queryBrowserTab(bundleID: bundleID, appName: browserInfo.appName, isSafari: browserInfo.isSafari)
                await MainActor.run {
                    guard let self, !self.isMediaRemoteActive, self.activeBundleID == bundleID,
                          self.isPlaying, self.source == .browser || self.source == .youtube else { return }
                    if let tab, !tab.title.isEmpty {
                        self.applyBrowserTab(tab, appName: appName)
                    }
                }
            }
            return
        }

        // 4. If AX gave us a YouTube URL directly even without a window title
        if let axURL, let videoID = Self.extractYouTubeVideoID(from: axURL) {
            self.source = .youtube
            let thumbURL = "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"
            if thumbURL != lastArtworkURLString {
                lastArtworkURLString = thumbURL
                fetchArtwork(from: thumbURL)
            }
            return
        }

        // A missing tab title is not a change of media.
        guard !isBrowser else { return }
        applyGenericAudioFallback(appName: appName, isBrowser: isBrowser, icon: appIcon)
    }

    private func applyExternalWindowTitle(
        _ rawTitle: String,
        browserURL: String?,
        appName: String,
        isBrowser: Bool,
        fallbackIcon: NSImage?,
        playingTab: Bool = false
    ) {
        // CoreAudio can keep a browser stream open after pause. A new window title,
        // notification count or dash-separated document name isn't evidence of playback.
        let pageTitle = rawTitle.replacingOccurrences(of: " - \(appName)", with: "", options: [.anchored, .backwards])
            .replacingOccurrences(of: " — \(appName)", with: "", options: [.anchored, .backwards])
        let isYT = pageTitle.range(of: #"(?i)\s[-–—]\sYouTube(?: Music)?$"#, options: .regularExpression) != nil
        if isBrowser && !isYT {
            guard playingTab, source != .youtube else { return }
            title = rawTitle
            artist = appName
            return
        }

        var cleaned = pageTitle
            .replacingOccurrences(of: #"^\(\d+\)\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: " - YouTube", with: "")
            .replacingOccurrences(of: " — YouTube", with: "")
            .replacingOccurrences(of: " - DuckDuckGo", with: "")
            .replacingOccurrences(of: " — DuckDuckGo", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if cleaned.isEmpty {
            cleaned = rawTitle
        }

        if isYT {
            let prevTitle = self.title
            self.source = .youtube
            self.album = ""
            self.duration = 0
            self.position = 0

            if let parsed = Self.splitArtistAndTitle(cleaned) {
                self.artist = parsed.artist
                self.title = parsed.title
            } else {
                self.title = cleaned
                self.artist = "YouTube · \(appName)"
            }
            if prevTitle != title { notifyTrackChanged(title) }

            if let browserURL, let videoID = Self.extractYouTubeVideoID(from: browserURL) {
                let thumbURL = "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"
                if thumbURL != lastArtworkURLString || self.artwork == nil {
                    lastArtworkURLString = thumbURL
                    fetchArtwork(from: thumbURL)
                }
            } else {
                fetchYouTubeThumbnailByTitle(cleaned)
            }
            return
        }

        if cleaned.contains(" — ") || cleaned.contains(" - ") {
            self.source = isBrowser ? .browser : .otherApp
            self.album = ""
            self.duration = 0
            self.position = 0

            if let parsed = Self.splitArtistAndTitle(cleaned) {
                self.artist = parsed.artist
                self.title = parsed.title
                lookupITunesArtwork(query: "\(parsed.artist) \(parsed.title)", fallbackIcon: fallbackIcon)
            } else {
                self.title = cleaned
                self.artist = appName
                if self.artwork == nil, let fallbackIcon {
                    self.artwork = fallbackIcon
                }
            }
            return
        }

        self.source = isBrowser ? .browser : .otherApp
        self.title = cleaned
        self.artist = appName
        self.album = ""
        self.duration = 0
        self.position = 0
        if self.artwork == nil, let fallbackIcon {
            self.artwork = fallbackIcon
        }
    }

    private func applyBrowserTab(_ tab: BrowserTabSnapshot, appName: String) {
        guard Self.isYouTubeWatchURL(tab.url) else { return }
        let cleaned = tab.title
            .replacingOccurrences(of: " - YouTube", with: "")
            .replacingOccurrences(of: " — YouTube", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let previousTitle = title
        self.source = .youtube
        self.title = cleaned.isEmpty ? tab.title : cleaned
        self.artist = "YouTube · \(appName)"
        self.album = ""
        self.duration = 0
        self.position = 0

        if previousTitle != title { notifyTrackChanged(title) }
        if let videoID = Self.extractYouTubeVideoID(from: tab.url) {
            let thumbURL = "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"
            if thumbURL != lastArtworkURLString {
                lastArtworkURLString = thumbURL
                fetchArtwork(from: thumbURL)
            }
        } else {
            fetchYouTubeThumbnailByTitle(self.title)
        }
    }

    private func applyGenericAudioFallback(appName: String, isBrowser: Bool, icon: NSImage?) {
        if self.title == "Nothing Playing" || self.artist != appName {
            self.title = "Playing in \(appName)"
            self.artist = isBrowser ? "Browser Audio" : "Active Audio"
            self.album = ""
            self.duration = 0
            self.position = 0
        }
        if artwork == nil, let icon, lastArtworkURLString == nil, lastArtworkLookupKey == nil, self.source != .youtube {
            self.artwork = icon
        }
    }

    private func resetToIdle() {
        cancelSliderSeek()
        fastRefreshTask?.cancel()
        trackPeekTask?.cancel()
        isTrackChangePeekActive = false
        playerSync = .live
        lastPlayerPosition = nil
        seekPendingUntil = .distantPast
        pauseGraceTask?.cancel()
        pauseGraceTask = nil
        isPausedGraceActive = false
        isPlaying = false
        hasActiveTrack = false
        source = .none
        activeAppName = ""
        activeBundleID = ""
        title = "Nothing Playing"
        artist = "Open Music, Spotify, or YouTube"
        album = ""
        position = 0
        duration = 0
        artwork = nil
        invalidateArtworkRequests()
        isMediaRemoteActive = false
    }

    private func invalidateArtworkRequests() {
        coverTimeout?.cancel()
        coverTimeout = nil
        artworkLookupTask?.cancel()
        artworkLookupTask = nil
        artworkRetryAfter = nil
        lastArtworkDataHash = nil
        lastArtworkURLString = nil
        lastArtworkLookupKey = nil
        lastMusicArtworkTrackKey = nil
    }

    // MARK: - YouTube Thumbnail Search & iTunes Public Artwork Search

    private func fetchYouTubeThumbnailByTitle(_ videoTitle: String) {
        let cleanTitle = videoTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = "ytthumb:\(cleanTitle)"
        guard !cleanTitle.isEmpty, (key != lastArtworkLookupKey || self.artwork == nil) else { return }
        lastArtworkLookupKey = key
        if !waitsForCover { artwork = nil }
        self.lastArtworkURLString = nil

        guard let encoded = cleanTitle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let searchURL = URL(string: "https://www.youtube.com/results?search_query=\(encoded)") else {
            return
        }

        Task.detached(priority: .utility) { [weak self] in
            var request = URLRequest(url: searchURL)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let html = String(data: data, encoding: .utf8),
                  let videoID = Self.firstYouTubeVideoID(inHTML: html) else {
                return
            }

            let thumbURLString = "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"
            guard let thumbURL = URL(string: thumbURLString),
                  let (imgData, _) = try? await URLSession.shared.data(from: thumbURL),
                  let img = NSImage(data: imgData) else {
                return
            }

            await MainActor.run {
                if self?.lastArtworkLookupKey == key && self?.source == .youtube {
                    self?.lastArtworkURLString = thumbURLString
                    self?.acceptCover(img)
                }
            }
        }
    }

    private nonisolated static func firstYouTubeVideoID(inHTML html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #""videoId":"([a-zA-Z0-9_-]{11})""#) else {
            return nil
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, options: [], range: range),
              match.numberOfRanges >= 2,
              let idRange = Range(match.range(at: 1), in: html) else {
            return nil
        }
        return String(html[idRange])
    }

    private func lookupMultiProviderArtwork(
        query: String,
        yandex: YandexTrack? = nil,
        fallbackIcon: NSImage? = nil,
        clearCurrentArtworkOnStart: Bool = false
    ) {
        let albumID = yandex?.albumID
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty || albumID != nil else { return }
        // A redraw can briefly hide the title. Do not cancel or replay the same album.
        if query.isEmpty, let albumID, lastArtworkLookupKey?.hasPrefix("album:\(albumID) ") == true,
           artworkRetryAfter == nil { return }
        let key = albumID.map { "album:\($0) " + query }
            ?? yandex.map { "yandex:\($0.duration.rounded()) " + query } ?? query
        if key == lastArtworkLookupKey {
            guard let retry = artworkRetryAfter, Date() >= retry else { return }
        }
        artworkLookupTask?.cancel()
        artworkRetryAfter = nil
        lastArtworkLookupKey = key
        if let cached = coverCache.object(forKey: key as NSString) {
            acceptCover(cached)
            return
        }
        if clearCurrentArtworkOnStart {
            self.artwork = fallbackIcon
        } else if self.artwork == nil, let fallbackIcon {
            self.artwork = fallbackIcon
        }

        artworkLookupTask = Task { [weak self] in
            // Unverified first hits from other catalogs can be different releases.
            var providers = yandex != nil ? ["yandex"] : ["itunes", "deezer"]
            if query.isEmpty { providers.removeAll() }
            if albumID != nil { providers.insert("album", at: 0) }
            for provider in providers {
                guard !Task.isCancelled, self?.lastArtworkLookupKey == key else { return }
                let candidate: String?
                switch provider {
                case "album":
                    guard let albumID else { continue }
                    candidate = await Self.fetchYandexAlbumCover(albumID)
                case "yandex":
                    guard let yandex else { continue }
                    candidate = await Self.fetchYandexMusicArtworkURL(track: yandex)
                case "itunes": candidate = await Self.fetchITunesArtworkURL(query: query)
                default: candidate = await Self.fetchDeezerArtworkURL(query: query)
                }
                guard let candidate, let url = URL(string: candidate),
                      let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 3)),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let image = NSImage(data: data), image.isValid else { continue }
                guard !Task.isCancelled, let self, self.lastArtworkLookupKey == key else { return }
                self.coverCache.setObject(image, forKey: key as NSString)
                self.acceptCover(image)
                NotchLogger.log("Artwork", "loaded cover via \(provider)")
                return
            }
            guard !Task.isCancelled, self?.lastArtworkLookupKey == key else { return }
            self?.artworkRetryAfter = Date().addingTimeInterval(yandex != nil ? 8 : 30)
            NotchLogger.log("Artwork", "no cover available, waiting before retry")
        }
    }

    private nonisolated static func fetchYandexAlbumCover(_ id: String) async -> String? {
        guard let url = URL(string: "https://api.music.yandex.net/albums/\(id)"),
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 3)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let album = json["result"] as? [String: Any] else { return nil }
        return YandexPlayer.coverURL(album)?.absoluteString
    }

    private nonisolated static func fetchYandexMusicArtworkURL(track: YandexTrack) async -> String? {
        let query = "\(track.artist) \(track.searchTitle)".trimmingCharacters(in: .whitespaces)
        var comps = URLComponents(string: "https://api.music.yandex.net/search")
        comps?.queryItems = [
            URLQueryItem(name: "type", value: "track"),
            URLQueryItem(name: "text", value: query),
            URLQueryItem(name: "page", value: "0")
        ]
        guard let url = comps?.url,
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 3)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [String: Any],
              let tracks = result["tracks"] as? [String: Any],
              let results = tracks["results"] as? [[String: Any]] else { return nil }
        return track.matchedCover(in: results)?.absoluteString
    }

    private nonisolated static func fetchITunesArtworkURL(query: String) async -> String? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = comps?.url,
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 3)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let art100 = first["artworkUrl100"] as? String else {
            return nil
        }
        return art100.replacingOccurrences(of: "100x100bb", with: "300x300bb")
    }

    private nonisolated static func fetchDeezerArtworkURL(query: String) async -> String? {
        var comps = URLComponents(string: "https://api.deezer.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = comps?.url,
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 3)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]],
              let first = list.first,
              let album = first["album"] as? [String: Any],
              let cover = (album["cover_medium"] as? String) ?? (album["cover_big"] as? String) else {
            return nil
        }
        return cover
    }

    private func lookupITunesArtwork(
        query: String,
        fallbackIcon: NSImage? = nil,
        clearCurrentArtworkOnStart: Bool = false
    ) {
        lookupMultiProviderArtwork(
            query: query,
            fallbackIcon: fallbackIcon,
            clearCurrentArtworkOnStart: clearCurrentArtworkOnStart
        )
    }

    private nonisolated static func splitArtistAndTitle(_ text: String) -> (artist: String, title: String)? {
        for separator in [" — ", " - "] {
            if let range = text.range(of: separator) {
                let left = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !left.isEmpty && !right.isEmpty {
                    return (artist: left, title: right)
                }
            }
        }
        return nil
    }

    // MARK: - Dedicated Apple Music & Spotify Observers

    private func setupDistributedObservers() {
        let center = DistributedNotificationCenter.default()

        let musicObs = center.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            let state = info?["Player State"] as? String
            let name = info?["Name"] as? String
            let artist = info?["Artist"] as? String
            let album = info?["Album"] as? String
            Task { @MainActor in
                self?.applyNotification(
                    source: .music,
                    state: state,
                    name: name,
                    artist: artist,
                    album: album
                )
            }
        }

        let spotifyObs = center.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            let state = info?["Player State"] as? String
            let name = info?["Name"] as? String
            let artist = info?["Artist"] as? String
            let album = info?["Album"] as? String
            Task { @MainActor in
                self?.applyNotification(
                    source: .spotify,
                    state: state,
                    name: name,
                    artist: artist,
                    album: album
                )
            }
        }

        observers = [musicObs, spotifyObs]
    }

    private func applyNotification(
        source: MediaSource,
        state: String?,
        name: String?,
        artist: String?,
        album: String?
    ) {
        guard !isMediaRemoteActive, acceptsDedicatedPlayer(source),
              state == "Playing" || self.source == source else { return }
        if state == "Stopped" {
            if self.source == source {
                resetToIdle()
            }
            return
        }
        let changed = self.source != source || name != title
            || (artist != nil && artist != self.artist) || (album != nil && album != self.album)
        self.source = source
        activeBundleID = source == .music ? "com.apple.Music" : "com.spotify.client"
        activeAppName = source.rawValue
        setPlayingState(state == "Playing")
        if let name, !name.isEmpty {
            self.title = name
            self.artist = artist ?? ""
            self.album = album ?? ""
            self.hasActiveTrack = true
            if changed {
                invalidateArtworkRequests()
                artwork = nil
                if isPlaying { notifyTrackChanged(name) }
                cancelSliderSeek()
                self.position = 0
                self.duration = 0
                lastPlayerPosition = nil
                refreshDedicatedPlayers()
            }
        }
    }

    func refreshDedicatedPlayers() {
        guard !isMediaRemoteActive, acceptsDedicatedPlayer(.spotify) || acceptsDedicatedPlayer(.music) else { return }
        let running = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier }
        )
        let hasSpotify = running.contains("com.spotify.client") && acceptsDedicatedPlayer(.spotify)
        let hasMusic = running.contains("com.apple.Music") && acceptsDedicatedPlayer(.music)

        guard hasSpotify || hasMusic else {
            if source == .music || source == .spotify {
                resetToIdle()
            }
            return
        }

        Task.detached(priority: .utility) { [weak self] in
            let spotifyInfo = hasSpotify ? Self.querySpotify() : nil
            if let info = spotifyInfo {
                await MainActor.run {
                    if info.isPlaying || self?.source == .spotify || self?.source == MediaSource.none {
                        self?.applyQueriedInfo(info, source: .spotify)
                    }
                }
                if info.isPlaying { return }
            }

            let musicInfo = hasMusic ? Self.queryMusic() : nil
            if let info = musicInfo {
                await MainActor.run {
                    if info.isPlaying || self?.source == .music || self?.source == MediaSource.none {
                        self?.applyQueriedInfo(info, source: .music)
                    }
                }
                if info.isPlaying { return }
            }

            await MainActor.run {
                guard let self, !self.isMediaRemoteActive else { return }
                if self.source == .spotify && spotifyInfo == nil {
                    self.resetToIdle()
                } else if self.source == .music && musicInfo == nil {
                    self.resetToIdle()
                }
            }
        }
    }

    private func acceptsDedicatedPlayer(_ source: MediaSource) -> Bool {
        guard let selected = playbackFocus.selected else { return true }
        return selected == (source == .music ? "com.apple.Music" : "com.spotify.client")
    }

    private func applyQueriedInfo(_ info: TrackSnapshot, source: MediaSource) {
        guard !isMediaRemoteActive, acceptsDedicatedPlayer(source) else { return }
        activeBundleID = source == .music ? "com.apple.Music" : "com.spotify.client"
        activeAppName = source.rawValue
        let changed = self.source != source || title != info.title || artist != info.artist || album != info.album
        if changed {
            cancelSliderSeek()
            invalidateArtworkRequests()
            artwork = nil
        }
        self.source = source
        self.title = info.title
        self.artist = info.artist
        self.album = info.album
        self.hasActiveTrack = !info.title.isEmpty
        if changed && info.isPlaying { notifyTrackChanged(info.title) }
        setPlayingState(info.isPlaying)
        self.duration = info.duration
        syncPosition(info.position, reset: changed)

        if let urlStr = info.artworkURL, !urlStr.isEmpty {
            if urlStr != lastArtworkURLString {
                lastArtworkURLString = urlStr
                fetchArtwork(from: urlStr)
            }
        } else if source == .music {
            let trackKey = "\(info.title)|\(info.artist)|\(info.album)"
            if trackKey != lastMusicArtworkTrackKey {
                lastMusicArtworkTrackKey = trackKey
                fetchAppleMusicArtwork(trackKey: trackKey)
            }
        }
    }

    private func fetchAppleMusicArtwork(trackKey: String) {
        Task.detached(priority: .utility) { [weak self] in
            let tempPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("notchhub-\(UUID().uuidString).dat")
            defer { try? FileManager.default.removeItem(atPath: tempPath) }
            let script = """
            tell application "Music"
                if (count of artworks of current track) > 0 then
                    set artData to raw data of artwork 1 of current track
                    set f to open for access POSIX file "\(tempPath)" with write permission
                    set eof f to 0
                    write artData to f
                    close access f
                    return "OK"
                end if
                return ""
            end tell
            """
            let res = Self.runQuery(script, bundleID: "com.apple.Music")
            if res == "OK", let img = NSImage(contentsOfFile: tempPath) {
                await MainActor.run {
                    if self?.lastMusicArtworkTrackKey == trackKey {
                        self?.artwork = img
                    }
                }
            } else {
                await MainActor.run {
                    if self?.lastMusicArtworkTrackKey == trackKey {
                        self?.artwork = nil
                    }
                }
            }
        }
    }

    private func fetchArtwork(from urlString: String) {
        guard let url = URL(string: urlString) else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let img = NSImage(data: data) else { return }
            await MainActor.run {
                if self?.lastArtworkURLString == urlString {
                    self?.acceptCover(img)
                }
            }
        }
    }

    // MARK: - Playback Controls (Dedicated + Universal HID Media Keys)

    private func cancelSliderSeek() {
        sliderSeek?.cancel()
        sliderSeek = nil
        pendingSeekFraction = nil
    }

    private func routePlayback(_ action: @escaping @MainActor (Bool) -> Void) {
        if source == .music || source == .spotify {
            action(false)
            return
        }
        let target = activeBundleID
        guard !target.isEmpty else { return }
        Task { [weak self] in
            let matches = await MediaRemoteBridge.checkOwner(target)
            guard let self, self.activeBundleID == target else { return }
            if !matches { NotchLogger.log("Media", "System session does not match \(target), using app controls") }
            action(matches)
        }
    }

    func seek(toFraction fraction: Double) {
        let song = (title, artist, album)
        routePlayback { [weak self] matches in
            guard let self, (self.title, self.artist, self.album) == song else { return }
            self.seek(toFraction: fraction, system: matches)
        }
    }

    private func seek(toFraction fraction: Double, system: Bool) {
        guard duration.isFinite, duration > 0, fraction.isFinite else { return }
        let clamped = min(max(fraction, 0), 1)
        cancelSliderSeek()
        let targetSeconds = clamped * duration
        if source == .music || source == .spotify {
            runAppleScript("tell application \"\(source.rawValue)\" to set player position to \(targetSeconds)")
        } else if system, mediaRemote.setElapsedTime(targetSeconds) {
            NotchLogger.log("Media", "Seek dispatched via MediaRemote target=\(Int(targetSeconds))")
            scheduleFastMetadataRefreshes()
        } else if let app = NSRunningApplication.runningApplications(withBundleIdentifier: activeBundleID).first {
            let pid = app.processIdentifier
            let length = duration
            let bundle = activeBundleID
            let song = title
            pendingSeekFraction = clamped
            sliderSeek = Task { [weak self] in
                let actual = await PlaybackSlider.seek(pid: pid, fraction: clamped, duration: length)
                guard !Task.isCancelled, let self else { return }
                self.sliderSeek = nil
                self.pendingSeekFraction = nil
                guard self.activeBundleID == bundle, self.title == song else { return }
                guard let actual, actual.isFinite else {
                    NotchLogger.log("Media", "No usable playback slider")
                    return
                }
                self.position = max(0, min(length, actual))
                self.lastPlayerPosition = actual
                self.lastProgressTick = ProcessInfo.processInfo.systemUptime
                NotchLogger.log("Media", "Seek target=\(Int(targetSeconds)) observed=\(Int(actual))")
            }
            return
        } else {
            return
        }
        lastPlayerPosition = nil
        position = targetSeconds
        seekPendingUntil = Date().addingTimeInterval(1.2)
        lastProgressTick = ProcessInfo.processInfo.systemUptime
    }

    func togglePlayPause() {
        routePlayback { [weak self] in self?.togglePlayPause(system: $0) }
    }

    private func togglePlayPause(system: Bool) {
        let nextPlaying = !isPlaying
        let method: String
        if source == .music || source == .spotify {
            method = "applescript(\(source.rawValue))"
            runAppleScript("tell application \"\(source.rawValue)\" to playpause")
        } else if system, mediaRemote.send(.togglePlayPause) {
            method = "mediaRemote"
            scheduleFastMetadataRefreshes()
        } else if source == .otherApp,
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: activeBundleID).first,
                  Self.pressUniversalAXButton(for: app.processIdentifier, kind: .playPause) {
            method = "universalAX"
            scheduleFastMetadataRefreshes()
        } else {
            NotchLogger.log("Media", "Play/pause skipped: no matching player")
            return
        }
        applyPlaybackCommand(nextPlaying)
        NotchLogger.log("Media", "togglePlayPause nextPlaying=\(nextPlaying) source=\(source.rawValue) bundle=\(activeBundleID) method=\(method)")
        if !nextPlaying {
            hasActiveTrack = true
            consecutiveAudioTicks = 0
            pendingAudioBundleID = ""
            manualPauseCooldownUntil = Date().addingTimeInterval(0.8)
        } else {
            manualPauseCooldownUntil = Date().addingTimeInterval(0.6)
        }
    }

    func nextTrack() { skipTrack(.forward) }

    func previousTrack() { skipTrack(.backward) }

    private func skipTrack(_ direction: VinylDirection) {
        routePlayback { [weak self] in self?.skipTrack(direction, system: $0) }
    }

    private func skipTrack(_ direction: VinylDirection, system: Bool) {
        cancelSliderSeek()
        vinylSkip = VinylSkip(direction: direction, fromTrack: vinylTrack)
        let forward = direction == .forward
        if source == .music || source == .spotify {
            let command = forward ? "next track" : "previous track"
            runAppleScript("tell application \"\(source.rawValue)\" to \(command)")
            scheduleRefresh()
            return
        }

        if system, mediaRemote.send(forward ? .next : .previous) {
            NotchLogger.log("Media", "Skip \(direction) dispatched via MediaRemote")
        } else if source == .otherApp,
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: activeBundleID).first,
                  Self.pressUniversalAXButton(for: app.processIdentifier, kind: forward ? .next : .previous) {
            NotchLogger.log("Media", "Skip \(direction) dispatched via AX")
        } else {
            NotchLogger.log("Media", "Skip ignored: no matching player")
        }
        scheduleFastMetadataRefreshes()
    }

    func openPlayerApp() {
        if !activeBundleID.isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: activeBundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
            return
        }
        let bundle = source == .spotify ? "com.spotify.client" : "com.apple.Music"
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func scheduleRefresh() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            self?.refreshDedicatedPlayers()
        }
    }

    private func runAppleScript(_ script: String) {
        Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
    }

    // MARK: - Low-Level Helpers

    private struct ActiveAudioProcess {
        let pid: pid_t
        let bundleID: String
    }

    private static func readRunningAudioProcesses() -> [ActiveAudioProcess] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            &dataSize,
            &ids
        ) == noErr else {
            return []
        }

        var active: [ActiveAudioProcess] = []
        for objID in ids {
            var running: UInt32 = 0
            var rSize = UInt32(MemoryLayout<UInt32>.size)
            var rAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(objID, &rAddr, 0, nil, &rSize, &running) == noErr,
                  running != 0 else {
                continue
            }

            var pid: pid_t = 0
            var pSize = UInt32(MemoryLayout<pid_t>.size)
            var pAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectGetPropertyData(objID, &pAddr, 0, nil, &pSize, &pid)

            var bundleRef: Unmanaged<CFString>?
            var bSize = UInt32(MemoryLayout<CFString?>.size)
            var bAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectGetPropertyData(objID, &bAddr, 0, nil, &bSize, &bundleRef)
            let bundleID = (bundleRef?.takeRetainedValue() as String?) ?? ""

            guard !bundleID.isEmpty, !ignoredAudioBundles.contains(bundleID) else { continue }
            active.append(ActiveAudioProcess(pid: pid, bundleID: bundleID))
        }
        return active
    }

    private static func axFrontWindowTitle(for pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appElem = AXUIElementCreateApplication(pid)

        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
           let winElem = focusedRef {
            var titleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(winElem as! AXUIElement, kAXTitleAttribute as CFString, &titleRef) == .success,
               let title = titleRef as? String,
               !title.isEmpty {
                return title
            }
        }

        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let windows = windowsRef as? [AXUIElement],
           let firstWin = windows.first {
            var titleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(firstWin, kAXTitleAttribute as CFString, &titleRef) == .success,
               let title = titleRef as? String,
               !title.isEmpty {
                return title
            }
        }

        return nil
    }

    private static func axBrowserURL(for pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appElem = AXUIElementCreateApplication(pid)

        var targetWindow: AXUIElement?
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
           let winElem = focusedRef {
            targetWindow = (winElem as! AXUIElement)
        } else {
            var windowsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
               let windows = windowsRef as? [AXUIElement] {
                targetWindow = windows.first
            }
        }
        guard let window = targetWindow else { return nil }

        var docRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &docRef) == .success,
           let docStr = docRef as? String,
           isYouTubeWatchURL(docStr) {
            return docStr
        }

        var visited = 0
        return findYouTubeURLInAXTree(element: window, depth: 0, visited: &visited)
    }

    private static func findYouTubeURLInAXTree(element: AXUIElement, depth: Int, visited: inout Int) -> String? {
        guard depth <= 6, visited < 80 else { return nil }
        visited += 1

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = roleRef as? String ?? ""

        if role == (kAXTextFieldRole as String)
            || role == (kAXComboBoxRole as String)
            || role == (kAXStaticTextRole as String)
            || role == "AXWebArea" {
            var urlRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &urlRef) == .success {
                if let url = urlRef as? URL, isYouTubeWatchURL(url.absoluteString) {
                    return url.absoluteString
                }
                if let urlStr = urlRef as? String, isYouTubeWatchURL(urlStr) {
                    return urlStr
                }
            }

            var valRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valRef) == .success,
               let valStr = valRef as? String,
               isYouTubeWatchURL(valStr) {
                return valStr
            }

            var titleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef) == .success,
               let titleStr = titleRef as? String,
               isYouTubeWatchURL(titleStr) {
                return titleStr
            }
        }

        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children.prefix(24) {
                if let found = findYouTubeURLInAXTree(element: child, depth: depth + 1, visited: &visited) {
                    return found
                }
            }
        }
        return nil
    }

    private static func isYouTubeWatchURL(_ text: String) -> Bool {
        let address = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: address), let host = url.host?.lowercased() else { return false }
        if host == "youtu.be" { return !url.lastPathComponent.isEmpty && url.path != "/" }
        guard host == "youtube.com" || host.hasSuffix(".youtube.com") else { return false }
        return (url.path == "/watch" && extractYouTubeVideoID(from: address) != nil)
            || ["/shorts/", "/live/", "/embed/"].contains(where: url.path.hasPrefix)
    }

    private struct YandexAXState {
        let title: String
        let artist: String
        let position: Double
        let duration: Double
        let isPlaying: Bool?
        let albumID: String?
        let isOccluded: Bool
    }

    private static func isAppWindowOccluded(for pid: pid_t) -> Bool {
        if let app = NSRunningApplication(processIdentifier: pid), app.isHidden {
            return true
        }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        var covers: [CGRect] = []
        for w in list {
            guard let ownerPID = w[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = w[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width > 1, rect.height > 1 else {
                continue
            }
            if ownerPID == pid {
                return WindowOcclusion.isCovered(target: rect, byAbove: covers)
            }
            let alpha = (w[kCGWindowAlpha as String] as? Double) ?? 1.0
            if alpha >= 0.99 {
                covers.append(rect)
            }
        }
        // App has no visible onscreen layer-0 window (minimized or on another Space).
        return true
    }

    private static func readUniversalMediaAXState(for pid: pid_t, logDetails: Bool, yandex: Bool = false) -> YandexAXState? {
        guard AXIsProcessTrusted() else { return nil }
        let appElem = AXUIElementCreateApplication(pid)
        // Enable Chromium/Electron accessibility tree so player controls & metadata DOM are exposed
        AXUIElementSetAttributeValue(appElem, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElem, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let window = (windowsRef as? [AXUIElement])?.first else {
            return nil
        }

        var sliderPos: Double = 0
        var sliderDur: Double = 0
        var explicitTimePair: (position: Double, duration: Double)?
        var timeValues: [Double] = []
        var isPlaying: Bool?
        // Always take the LAST matching Track / Artist in DOM order:
        // playlists render in <main> first, while the active player bar / overlay renders LAST!
        var foundTitle: String = ""
        var foundArtist: String = ""
        var imageCoverTitle: String = ""
        var recentPlayerTexts: [String] = []
        var sawTransportButton = false
        var player = YandexPlayer()
        var visited = 0

        let uiNoise: Set<String> = [
            "my vibe", "моя волна", "pause", "пауза", "play", "воспроизвести", "играть",
            "next", "далее", "следующий", "previous", "назад", "предыдущий",
            "like", "нравится", "dislike", "не нравится", "more", "ещё", "еще",
            "volume", "громкость", "mute", "выключить звук", "search", "поиск",
            "перейти", "open", "открыть", "share", "поделиться", "queue", "очередь",
            "shuffle", "перемешать", "repeat", "повтор", "lyrics", "текст", "settings",
            "настройки", "fullscreen", "на весь экран", "close", "закрыть", "plus"
        ]

        func isPlausibleTrackText(_ s: String) -> Bool {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2, trimmed.count <= 140 else { return false }
            let lower = trimmed.lowercased()
            if uiNoise.contains(lower) { return false }
            if YandexPlayer.parseTimePair(trimmed) != nil || YandexPlayer.parseSingleDuration(trimmed) != nil { return false }
            // Ignore version badges like "5.131.0" or pure numbers
            if trimmed.range(of: #"^\d+(\.\d+)*$"#, options: .regularExpression) != nil { return false }
            if lower.contains("эту новинку стоит послушать") || lower.contains("worth listening") { return false }
            return true
        }

        func extractPrefixed(_ raw: String) -> (title: String?, artist: String?) {
            for prefix in ["Track ", "Трек "] {
                if raw.hasPrefix(prefix) {
                    return (String(raw.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines), nil)
                }
            }
            for prefix in ["Artist ", "Исполнитель "] {
                if raw.hasPrefix(prefix) {
                    return (nil, String(raw.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            return (nil, nil)
        }

        func walk(_ el: AXUIElement, depth: Int) {
            guard depth <= 24, visited < 1500 else { return }
            visited += 1

            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
            let role = roleRef as? String ?? ""

            if role == "AXSlider" || role == "AXButton" || role == "AXLink" || role == "AXGroup" || role == "AXStaticText" || role == "AXImage" {
                var tRef: CFTypeRef?
                var vRef: CFTypeRef?
                var dRef: CFTypeRef?
                AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &tRef)
                AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &vRef)
                AXUIElementCopyAttributeValue(el, kAXDescriptionAttribute as CFString, &dRef)
                let t = (tRef as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let vStr = (vRef as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let d = (dRef as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

                if yandex && role != "AXSlider" {
                    var link: CFTypeRef?
                    if role == "AXLink" {
                        AXUIElementCopyAttributeValue(el, kAXURLAttribute as CFString, &link)
                    }
                    let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
                    let label = !d.isEmpty ? d : (!t.isEmpty ? t : vStr)
                    player.visit(role: role, label: label, depth: depth, url: url)
                }

                // Check prefixed Track/Artist on AXLink, AXButton, AXGroup (both description and title)
                if role == "AXLink" || role == "AXButton" || role == "AXGroup" {
                    for candidate in [d, t] where !candidate.isEmpty {
                        let parsed = extractPrefixed(candidate)
                        if let title = parsed.title, !title.isEmpty, !yandex || role == "AXLink" { foundTitle = title }
                        if let artist = parsed.artist, !artist.isEmpty { foundArtist = artist }
                    }
                }

                if role == "AXImage" {
                    for candidate in [d, t] where !candidate.isEmpty {
                        for pfx in ["Обложка трека ", "Обложка ", "Cover of ", "Track cover ", "Album cover "] {
                            if candidate.hasPrefix(pfx) {
                                let clean = String(candidate.dropFirst(pfx.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                                if !clean.isEmpty { imageCoverTitle = clean }
                            }
                        }
                    }
                } else if role == "AXSlider" {
                    var maxRef: CFTypeRef?
                    AXUIElementCopyAttributeValue(el, kAXMaxValueAttribute as CFString, &maxRef)
                    let maxVal = (maxRef as? NSNumber)?.doubleValue ?? 0
                    let curVal = (vRef as? NSNumber)?.doubleValue ?? 0
                    let timeline = PlaybackSlider.isTimeline(label: "\(t) \(d)", maximum: maxVal, duration: maxVal)
                    if yandex { player.visit(role: role, label: "", depth: depth, timeline: timeline) }
                    if maxVal > 10, timeline {
                        sliderDur = maxVal
                        sliderPos = curVal
                    } else if timeline, let pair = YandexPlayer.parseTimePair(vStr) ?? YandexPlayer.parseTimePair(d) {
                        explicitTimePair = pair
                    }
                } else if role == "AXButton" {
                    let combined = "\(t) \(d)"
                    if let playingState = YandexPlayer.transportButtonPlayingState(for: combined) {
                        if playingState {
                            isPlaying = true
                        } else if isPlaying == nil {
                            isPlaying = false
                        }
                        sawTransportButton = true
                    } else if !sawTransportButton {
                        let label = !t.isEmpty ? t : d
                        if isPlausibleTrackText(label) {
                            recentPlayerTexts.append(label)
                            if recentPlayerTexts.count > 8 { recentPlayerTexts.removeFirst() }
                        }
                    }
                } else if role == "AXGroup" || role == "AXStaticText" || role == "AXLink" {
                    let candidate = !d.isEmpty ? d : (!vStr.isEmpty ? vStr : t)
                    if let pair = YandexPlayer.parseTimePair(candidate) {
                        explicitTimePair = pair
                    } else if let secs = YandexPlayer.parseSingleDuration(candidate) {
                        timeValues.append(secs)
                    } else if role == "AXStaticText", !sawTransportButton, isPlausibleTrackText(candidate) {
                        recentPlayerTexts.append(candidate)
                        if recentPlayerTexts.count > 8 { recentPlayerTexts.removeFirst() }
                    }
                }
            }

            var chRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &chRef) == .success,
               let children = chRef as? [AXUIElement] {
                for child in children.prefix(80) {
                    walk(child, depth: depth + 1)
                }
            }
        }

        walk(window, depth: 0)

        if yandex && player.foundPlayer {
            // The generic parser also sees unrelated playlist links and cover descriptions.
            foundTitle = player.title ?? ""
            foundArtist = player.artist ?? ""
        } else if foundTitle.isEmpty {
            if !imageCoverTitle.isEmpty {
                foundTitle = imageCoverTitle
            } else if !yandex, sawTransportButton, !recentPlayerTexts.isEmpty {
                // In My Vibe, the marquee pill right before Pause/Play holds track title (and artist)
                let tail = recentPlayerTexts.suffix(3)
                if let last = tail.last {
                    // Check for combined "Title — Artist" or "Title - Artist"
                    if let range = last.range(of: " — ") ?? last.range(of: " – ") {
                        foundTitle = String(last[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                        foundArtist = String(last[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        foundTitle = last
                        if tail.count >= 2 {
                            let prev = tail[tail.index(before: tail.endIndex)]
                            if prev != last {
                                foundArtist = prev
                            }
                        }
                    }
                }
            }
        }

        let dur: Double
        let pos: Double
        if sliderDur > 0 {
            dur = sliderDur
            pos = sliderPos
        } else if let explicitTimePair {
            dur = explicitTimePair.duration
            pos = explicitTimePair.position
        } else if timeValues.count >= 2 {
            // Take the last pair of time values (belonging to the active player bar)
            pos = timeValues[timeValues.count - 2]
            dur = timeValues[timeValues.count - 1]
        } else {
            dur = 0
            pos = 0
        }

        let resolvedPlaying = yandex ? (player.isPlaying ?? isPlaying) : isPlaying
        let occluded = isAppWindowOccluded(for: pid)

        if logDetails {
            NotchLogger.log("UniversalAX", "track=\(!foundTitle.isEmpty) timelineTitle=\(player.title != nil) album=\(player.albumID != nil) duration=\(Int(dur)) occluded=\(occluded)")
        }

        if foundTitle.isEmpty && player.albumID == nil && dur == 0 && resolvedPlaying == nil {
            return nil
        }
        return YandexAXState(title: foundTitle, artist: foundArtist, position: pos, duration: dur, isPlaying: resolvedPlaying, albumID: player.albumID, isOccluded: occluded)
    }

    private static func axPlayingBrowserTabTitle(for pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appElem = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement], !windows.isEmpty else {
            return nil
        }

        for window in windows.prefix(4) {
            var winTopY: CGFloat = 0
            var posRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success {
                var p = CGPoint.zero
                if AXValueGetValue(posRef as! AXValue, .cgPoint, &p) { winTopY = p.y }
            }
            let tabBarMaxY = winTopY + 110

            var visited = 0
            func findAudioTab(_ el: AXUIElement, depth: Int) -> String? {
                guard depth <= 10, visited < 260 else { return nil }
                visited += 1

                var roleRef: CFTypeRef?
                AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
                let role = roleRef as? String ?? ""

                var elY: CGFloat = 0
                var epRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &epRef) == .success {
                    var p = CGPoint.zero
                    if AXValueGetValue(epRef as! AXValue, .cgPoint, &p) { elY = p.y }
                }

                // Skip web content area below the tab strip
                if depth > 1 && elY > tabBarMaxY && role == "AXWebArea" {
                    return nil
                }

                // Check if this container represents a tab that contains a mute/audio button
                if role == "AXRadioButton" || role == "AXGroup" || role == "AXCell" || role == "AXButton" {
                    if elY <= tabBarMaxY, subtreeHasAudioIndicator(el, depth: 0) {
                        if let tabText = extractTabTitle(from: el) {
                            return tabText
                        }
                    }
                }

                var chRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &chRef) == .success,
                   let children = chRef as? [AXUIElement] {
                    for child in children.prefix(40) {
                        if let found = findAudioTab(child, depth: depth + 1) {
                            return found
                        }
                    }
                }
                return nil
            }

            if let found = findAudioTab(window, depth: 0) {
                return found
            }
        }
        return nil
    }

    private static func subtreeHasAudioIndicator(_ el: AXUIElement, depth: Int) -> Bool {
        guard depth <= 3 else { return false }
        for attr in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success,
               let s = ref as? String {
                let lower = s.lowercased()
                if lower.contains("mute") || lower.contains("playing audio") || lower.contains("audio playing")
                    || lower.contains("выключить звук") || lower.contains("воспроизводится звук") {
                    return true
                }
            }
        }
        var chRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &chRef) == .success,
           let children = chRef as? [AXUIElement] {
            for child in children.prefix(10) {
                if subtreeHasAudioIndicator(child, depth: depth + 1) {
                    return true
                }
            }
        }
        return false
    }

    private static func extractTabTitle(from el: AXUIElement) -> String? {
        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success,
               let s = ref as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = trimmed.lowercased()
                if trimmed.count >= 3,
                   !lower.contains("mute"),
                   !lower.contains("close tab"),
                   !lower.contains("закрыть вкладку") {
                    return trimmed
                }
            }
        }
        var chRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &chRef) == .success,
           let children = chRef as? [AXUIElement] {
            for child in children.prefix(8) {
                var roleRef: CFTypeRef?
                AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleRef)
                if (roleRef as? String) == "AXStaticText" {
                    var vRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(child, kAXValueAttribute as CFString, &vRef) == .success,
                       let s = vRef as? String {
                        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.count >= 3 { return trimmed }
                    }
                }
            }
        }
        return nil
    }

    private enum PlaybackButtonKind {
        case playPause
        case next
        case previous
    }

    @discardableResult
    private static func pressUniversalAXButton(for pid: pid_t, kind: PlaybackButtonKind) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let appElem = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(appElem, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElem, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let window = (windowsRef as? [AXUIElement])?.first else {
            return false
        }

        var visited = 0
        func findAndPress(_ el: AXUIElement, depth: Int) -> Bool {
            guard depth <= 24, visited < 1500 else { return false }
            visited += 1

            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
            let role = roleRef as? String ?? ""

            if role == "AXButton" {
                var tRef: CFTypeRef?
                var dRef: CFTypeRef?
                AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &tRef)
                AXUIElementCopyAttributeValue(el, kAXDescriptionAttribute as CFString, &dRef)
                let labels = [tRef as? String, dRef as? String].compactMap { $0?.lowercased() }
                let label = labels.joined(separator: " ")

                let matches: Bool
                switch kind {
                case .playPause:
                    matches = labels.contains { YandexPlayer.transportButtonPlayingState(for: $0) != nil }
                case .next:
                    matches = label.contains("next") || label.contains("следующ") || label.contains("вперёд")
                case .previous:
                    matches = label.contains("prev") || label.contains("предыдущ") || label.contains("назад")
                }
                if matches {
                    return AXUIElementPerformAction(el, kAXPressAction as CFString) == .success
                }
            }

            var chRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &chRef) == .success,
               let children = chRef as? [AXUIElement] {
                for child in children.reversed().prefix(60) {
                    if findAndPress(child, depth: depth + 1) { return true }
                }
            }
            return false
        }

        return findAndPress(window, depth: 0)
    }

    private static func axYandexTrackQuery(for pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appElem = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let window = (windowsRef as? [AXUIElement])?.first else {
            return nil
        }
        var visited = 0
        return findTrackTextInAXTree(element: window, depth: 0, visited: &visited)
    }

    private static func findTrackTextInAXTree(element: AXUIElement, depth: Int, visited: inout Int) -> String? {
        guard depth <= 8, visited < 140 else { return nil }
        visited += 1

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = roleRef as? String ?? ""

        if role == (kAXStaticTextRole as String) || role == (kAXButtonRole as String) || role == "AXLink" {
            for attr in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                var ref: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success,
                   let str = ref as? String {
                    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                    if (trimmed.contains(" — ") || trimmed.contains(" - ")),
                       trimmed.count >= 5, trimmed.count <= 120,
                       !trimmed.localizedCaseInsensitiveContains("Yandex") {
                        return trimmed
                    }
                }
            }
        }

        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children.prefix(24) {
                if let found = findTrackTextInAXTree(element: child, depth: depth + 1, visited: &visited) {
                    return found
                }
            }
        }
        return nil
    }

    private static func hasOpenWindows(for pid: pid_t) -> Bool {
        if AXIsProcessTrusted() {
            let appElem = AXUIElementCreateApplication(pid)
            var windowsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
               let windows = windowsRef as? [AXUIElement] {
                return !windows.isEmpty
            }
        }
        if let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            return list.contains { w in
                (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0
            }
        }
        return true
    }

    private static func frontWindowTitle(for pid: pid_t) -> String? {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for w in list {
            guard let ownerPID = w[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = w[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let title = w[kCGWindowName as String] as? String,
                  !title.isEmpty else {
                continue
            }
            return title
        }
        return nil
    }

    private struct BrowserTabSnapshot: Sendable {
        let title: String
        let url: String
    }

    private nonisolated static func queryBrowserTab(bundleID: String, appName: String, isSafari: Bool) -> BrowserTabSnapshot? {
        let script: String
        if isSafari {
            script = """
            tell application "\(appName)"
                if (count of windows) is 0 then return ""
                set tName to name of current tab of front window
                set tURL to URL of current tab of front window
                return tName & "|||" & tURL
            end tell
            """
        } else {
            script = """
            tell application "\(appName)"
                if (count of windows) is 0 then return ""
                set tName to title of active tab of front window
                set tURL to URL of active tab of front window
                return tName & "|||" & tURL
            end tell
            """
        }
        guard let output = runQuery(script, bundleID: bundleID) else { return nil }
        let parts = output.components(separatedBy: "|||")
        guard parts.count >= 2 else { return nil }
        return BrowserTabSnapshot(title: parts[0], url: parts[1])
    }

    private nonisolated static func extractYouTubeVideoID(from urlString: String) -> String? {
        guard let url = URL(string: urlString) else { return nil }
        if let host = url.host?.lowercased(), host.contains("youtu.be") {
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : id
        }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           !v.isEmpty {
            return v
        }
        return nil
    }

    struct TrackSnapshot: Sendable {
        let title: String
        let artist: String
        let album: String
        let isPlaying: Bool
        let position: Double
        let duration: Double
        let artworkURL: String?
    }

    private nonisolated static func querySpotify() -> TrackSnapshot? {
        let script = """
        tell application "Spotify"
            if player state is stopped then return ""
            set st to (player state as string)
            set trName to name of current track
            set trArtist to artist of current track
            set trAlbum to album of current track
            set trPos to (player position as string)
            set trDur to ((duration of current track) / 1000 as string)
            set trArt to ""
            try
                set trArt to artwork url of current track
            end try
            return st & "|||" & trName & "|||" & trArtist & "|||" & trAlbum & "|||" & trPos & "|||" & trDur & "|||" & trArt
        end tell
        """
        return parseSnapshot(runQuery(script, bundleID: "com.spotify.client"))
    }

    private nonisolated static func queryMusic() -> TrackSnapshot? {
        let script = """
        tell application "Music"
            if player state is stopped then return ""
            set st to (player state as string)
            set trName to name of current track
            set trArtist to artist of current track
            set trAlbum to album of current track
            set trPos to (player position as string)
            set trDur to (duration of current track as string)
            return st & "|||" & trName & "|||" & trArtist & "|||" & trAlbum & "|||" & trPos & "|||" & trDur & "|||"
        end tell
        """
        return parseSnapshot(runQuery(script, bundleID: "com.apple.Music"))
    }

    private nonisolated static func runQuery(_ script: String, bundleID: String) -> String? {
        // Background metadata queries must never initiate an Automation prompt.
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false) == noErr else {
            return nil
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (output?.isEmpty == false) ? output : nil
        } catch {
            return nil
        }
    }

    nonisolated static func parseSnapshot(_ output: String?) -> TrackSnapshot? {
        guard let output else { return nil }
        let parts = output.components(separatedBy: "|||")
        guard parts.count >= 6 else { return nil }
        let pos = Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0
        let dur = Double(parts[5].replacingOccurrences(of: ",", with: ".")) ?? 0
        let art = parts.count >= 7 && !parts[6].isEmpty ? parts[6] : nil
        return TrackSnapshot(
            title: parts[1],
            artist: parts[2],
            album: parts[3],
            isPlaying: parts[0].lowercased() == "playing",
            position: pos,
            duration: dur,
            artworkURL: art
        )
    }
}
