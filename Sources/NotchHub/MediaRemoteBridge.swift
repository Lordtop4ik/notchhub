import AppKit
import Foundation

struct MediaRemoteSnapshot: Sendable {
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let elapsedTime: Double
    let timestamp: Date?
    let playbackRate: Double
    let isPlaying: Bool
    let artworkData: Data?
    let bundleIdentifier: String
    let displayName: String

    func currentPosition(at now: Date = Date()) -> Double {
        let base = max(0, elapsedTime)
        guard isPlaying, playbackRate > 0, let timestamp else {
            return duration > 0 ? min(base, duration) : base
        }
        let live = base + max(0, now.timeIntervalSince(timestamp)) * playbackRate
        return duration > 0 ? min(live, duration) : live
    }
}

final class MediaRemoteBridge {
    private typealias RegisterNotificationsFn = @convention(c) (DispatchQueue) -> Void
    private typealias GetNowPlayingInfoFn = @convention(c) (DispatchQueue, @escaping (CFDictionary?) -> Void) -> Void
    private typealias GetIsPlayingFn = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    private typealias GetClientFn = @convention(c) (DispatchQueue, @escaping (AnyObject?) -> Void) -> Void
    private typealias GetClientStringFn = @convention(c) (AnyObject) -> CFString?
    private typealias SendCommandFn = @convention(c) (UInt32, CFDictionary?) -> Bool
    private typealias SetElapsedTimeFn = @convention(c) (Double) -> Void

    private let handle: UnsafeMutableRawPointer?
    private let registerNotificationsFn: RegisterNotificationsFn?
    private let getNowPlayingInfoFn: GetNowPlayingInfoFn?
    private let getIsPlayingFn: GetIsPlayingFn?
    private let getClientFn: GetClientFn?
    private let getClientBundleIDFn: GetClientStringFn?
    private let getClientDisplayNameFn: GetClientStringFn?
    private let sendCommandFn: SendCommandFn?
    private let setElapsedTimeFn: SetElapsedTimeFn?

    private let workQueue = DispatchQueue(label: "local.notchhub.mediaremote", qos: .userInitiated)
    private var notificationObservers: [NSObjectProtocol] = []

    var isAvailable: Bool {
        getNowPlayingInfoFn != nil && getClientFn != nil
    }

    init() {
        let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
        self.handle = h
        guard let h else {
            registerNotificationsFn = nil
            getNowPlayingInfoFn = nil
            getIsPlayingFn = nil
            getClientFn = nil
            getClientBundleIDFn = nil
            getClientDisplayNameFn = nil
            sendCommandFn = nil
            setElapsedTimeFn = nil
            return
        }

        registerNotificationsFn = Self.load(h, "MRMediaRemoteRegisterForNowPlayingNotifications")
        getNowPlayingInfoFn = Self.load(h, "MRMediaRemoteGetNowPlayingInfo")
        getIsPlayingFn = Self.load(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying")
        getClientFn = Self.load(h, "MRMediaRemoteGetNowPlayingClient")
        getClientBundleIDFn = Self.load(h, "MRNowPlayingClientGetBundleIdentifier")
        getClientDisplayNameFn = Self.load(h, "MRNowPlayingClientGetDisplayName")
        sendCommandFn = Self.load(h, "MRMediaRemoteSendCommand")
        setElapsedTimeFn = Self.load(h, "MRMediaRemoteSetElapsedTime")
    }

    deinit {
        for obs in notificationObservers {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private static func load<T>(_ handle: UnsafeMutableRawPointer, _ name: String) -> T? {
        guard let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    func startObserving(onChange: @escaping @Sendable () -> Void) {
        guard isAvailable else { return }
        registerNotificationsFn?(DispatchQueue.main)

        let names: [Notification.Name] = [
            Notification.Name("kMRMediaRemoteNowPlayingInfoDidChangeNotification"),
            Notification.Name("kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"),
            Notification.Name("kMRMediaRemoteNowPlayingApplicationDidChangeNotification")
        ]

        for name in names {
            let obs = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { _ in
                onChange()
            }
            notificationObservers.append(obs)
        }
    }

    func fetchSnapshot(completion: @escaping @Sendable (MediaRemoteSnapshot?) -> Void) {
        guard let getInfo = getNowPlayingInfoFn else {
            completion(nil)
            return
        }

        let group = DispatchGroup()
        var infoDict: [String: Any]?
        var isPlayingFlag: Bool?
        var clientBundleID = ""
        var clientDisplayName = ""

        group.enter()
        getInfo(workQueue) { dict in
            infoDict = dict as? [String: Any]
            group.leave()
        }

        if let getPlaying = getIsPlayingFn {
            group.enter()
            getPlaying(workQueue) { playing in
                isPlayingFlag = playing
                group.leave()
            }
        }

        if let getClient = getClientFn {
            group.enter()
            getClient(workQueue) { [weak self] client in
                if let client, let self {
                    if let bid = self.getClientBundleIDFn?(client) as String? {
                        clientBundleID = bid
                    }
                    if let name = self.getClientDisplayNameFn?(client) as String? {
                        clientDisplayName = name.replacingOccurrences(of: "\u{00A0}", with: " ")
                    }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            guard let info = infoDict, !info.isEmpty else {
                completion(nil)
                return
            }

            let title = (info["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else {
                completion(nil)
                return
            }

            let artist = (info["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let album = (info["kMRMediaRemoteNowPlayingInfoAlbum"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let duration = (info["kMRMediaRemoteNowPlayingInfoDuration"] as? NSNumber)?.doubleValue ?? 0
            let elapsedTime = (info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)?.doubleValue ?? 0
            let playbackRate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? 0
            let timestamp = info["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date
            let artworkData = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data

            let hasPlaybackRate = info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] != nil
            let playing: Bool
            if hasPlaybackRate {
                playing = playbackRate > 0.01
            } else {
                playing = isPlayingFlag ?? false
            }

            let snapshot = MediaRemoteSnapshot(
                title: title,
                artist: artist,
                album: album,
                duration: duration.isFinite ? max(0, duration) : 0,
                elapsedTime: elapsedTime.isFinite ? max(0, elapsedTime) : 0,
                timestamp: timestamp,
                playbackRate: playbackRate,
                isPlaying: playing,
                artworkData: artworkData,
                bundleIdentifier: clientBundleID,
                displayName: clientDisplayName
            )
            completion(snapshot)
        }
    }

    @discardableResult
    func sendTogglePlayPause() -> Bool {
        sendCommandFn?(2, nil) ?? false // kMRTogglePlayPause = 2
    }

    @discardableResult
    func sendNextTrack() -> Bool {
        sendCommandFn?(4, nil) ?? false // kMRNextTrack = 4
    }

    @discardableResult
    func sendPreviousTrack() -> Bool {
        sendCommandFn?(5, nil) ?? false // kMRPreviousTrack = 5
    }

    func setElapsedTime(_ seconds: Double) {
        setElapsedTimeFn?(max(0, seconds))
    }
}
