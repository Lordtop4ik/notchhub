import AppKit
import Foundation

struct MediaRemoteSnapshot: Sendable {
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let elapsedTime: Double
    var timestamp: Date?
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

    // The local path is available independently of title/artwork permissions.
    // Read it at dispatch time. CoreAudio activity does not identify the recipient.
    func ownsSystemSession(_ target: String) -> Bool {
        let pathSelector = NSSelectorFromString("localNowPlayingPlayerPath")
        guard let request = NSClassFromString("MRNowPlayingRequest") as? NSObject.Type,
              request.responds(to: pathSelector),
              let path = request.perform(pathSelector)?.takeUnretainedValue() as? NSObject,
              let client = Self.property("client", of: path) as? NSObject else { return false }
        return PlaybackFocus.canSendSystemCommand(
            to: target,
            client: Self.property("bundleIdentifier", of: client) as? String,
            parent: Self.property("parentApplicationBundleIdentifier", of: client) as? String
        )
    }

    private static func property(_ name: String, of object: NSObject) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    // macOS caches the first local player path for the lifetime of the process,
    // even across owner changes. Query once in a fresh process, only on user input.
    static func checkOwner(_ target: String) async -> Bool {
        guard !target.isEmpty, let executable = Bundle.main.executableURL else { return false }
        let probe = Process()
        probe.executableURL = executable
        probe.arguments = ["--check-media-owner", target]
        return await withCheckedContinuation { continuation in
            probe.terminationHandler = { process in
                continuation.resume(returning: process.terminationReason == .exit && process.terminationStatus == 0)
            }
            do { try probe.run() } catch {
                continuation.resume(returning: false)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(500)) {
                if probe.isRunning { probe.terminate() }
            }
        }
    }

    enum Command: UInt32 {
        case togglePlayPause = 2
        case next = 4
        case previous = 5

        // Apple keyboards also report fast-forward/rewind for the track keys.
        init?(mediaKey: Int) {
            switch mediaKey {
            case 16: self = .togglePlayPause
            case 17, 19: self = .next
            case 18, 20: self = .previous
            default: return nil
            }
        }
    }

    func send(_ command: Command) -> Bool {
        return sendCommandFn?(command.rawValue, nil) ?? false
    }

    // This API has no acknowledgement. Report only whether we could dispatch.
    func setElapsedTime(_ seconds: Double) -> Bool {
        guard let setElapsedTimeFn, seconds.isFinite else { return false }
        setElapsedTimeFn(max(0, seconds))
        return true
    }
}
