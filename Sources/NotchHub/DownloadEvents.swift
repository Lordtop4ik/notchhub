import CoreServices
import Foundation

/// A stream per monitoring session. The callback never touches SwiftUI state.
final class DownloadEvents {
    enum Event: Sendable {
        case rescan
        case changed(Set<String>)
        case sample
    }

    private final class Sink {
        let continuation: AsyncStream<Event>.Continuation
        init(_ continuation: AsyncStream<Event>.Continuation) { self.continuation = continuation }
    }

    let events: AsyncStream<Event>
    let continuation: AsyncStream<Event>.Continuation
    private let stream: FSEventStreamRef

    init?(directory: URL) {
        (events, continuation) = AsyncStream.makeStream(of: Event.self)
        let sink = Sink(continuation)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(sink).toOpaque(),
            retain: { _ = Unmanaged<Sink>.fromOpaque($0!).retain(); return $0 },
            release: { Unmanaged<Sink>.fromOpaque($0!).release() }, copyDescription: nil
        )
        let flags = kFSEventStreamCreateFlagFileEvents
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let sink = Unmanaged<Sink>.fromOpaque(info).takeUnretainedValue()
            let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            var changed = Set<String>()
            for i in 0..<count {
                if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                    sink.continuation.yield(.rescan)
                    return
                }
                changed.insert(String(cString: names[i]))
            }
            sink.continuation.yield(.changed(changed))
        }
        let created = withExtendedLifetime(sink) {
            FSEventStreamCreate(nil, callback, &context, [directory.path] as CFArray,
                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.6,
                                FSEventStreamCreateFlags(flags))
        }
        guard let created else { return nil }
        FSEventStreamSetDispatchQueue(created, DispatchQueue.global(qos: .utility))
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return nil
        }
        stream = created
        continuation.yield(.rescan)
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        continuation.finish()
    }
}
