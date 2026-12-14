import AppKit

/// Only listens for system-defined events. Ordinary keyboard input never enters this tap.
@MainActor
final class MediaKeyTap {
    private static weak var current: MediaKeyTap?
    private var port: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var captured: Set<Int> = []
    private let route: (Int) -> Bool

    init?(route: @escaping (Int) -> Bool) {
        self.route = route
        let mask: CGEventMask = 1 << NSEvent.EventType.systemDefined.rawValue
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, _ in
                let data = type.rawValue == NSEvent.EventType.systemDefined.rawValue ? NSEvent(cgEvent: event) : nil
                let value = data?.subtype.rawValue == 8 ? data?.data1 : nil
                let handled = MainActor.assumeIsolated {
                    guard let tap = MediaKeyTap.current else { return false }
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        tap.captured.removeAll()
                        if let port = tap.port { CGEvent.tapEnable(tap: port, enable: true) }
                        return false
                    }
                    guard let value else { return false }
                    return tap.handle(value)
                }
                return handled ? nil : Unmanaged.passUnretained(event)
            }, userInfo: nil
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return nil }
        self.port = port
        self.runLoopSource = source
        Self.current = self
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    /// Re-enables the tap after system sleep/wake. Returns false if the Mach port was invalidated.
    @discardableResult
    func ensureEnabled() -> Bool {
        captured.removeAll()
        guard let port, CFMachPortIsValid(port) else { return false }
        CGEvent.tapEnable(tap: port, enable: true)
        return CGEvent.tapIsEnabled(tap: port)
    }

    func invalidate() {
        captured.removeAll()
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        port = nil
        runLoopSource = nil
        if Self.current === self { Self.current = nil }
    }

    private func handle(_ data: Int) -> Bool {
        let key = (data >> 16) & 0xffff
        guard (16...20).contains(key) else { return false }
        switch (data >> 8) & 0xff {
        case 0x0b: return captured.remove(key) != nil
        case 0x0a:
            if data & 1 != 0 { return captured.contains(key) }
            guard route(key) else { return false }
            captured.insert(key)
            return true
        default: return false
        }
    }
}
