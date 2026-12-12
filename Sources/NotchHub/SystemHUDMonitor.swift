import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Darwin
import Foundation
import IOKit.ps
import Observation

enum ActiveSystemHUD: Equatable {
    case volume(level: Float, isMuted: Bool)
    case brightness(level: Float)
    case charging(percent: Int, isCharging: Bool)
}

struct BrightnessHUDPolicy: Sendable {
    var trigger: BrightnessHUDTrigger
    var manualInputWindow: TimeInterval = 0.75

    func shouldShowPolledBrightnessChange(
        previous: Float,
        current: Float,
        now: Date,
        lastManualInputAt: Date?
    ) -> Bool {
        guard previous >= 0, current >= 0, abs(current - previous) > 0.008 else {
            return false
        }
        switch trigger {
        case .allChanges:
            return true
        case .manualOnly:
            guard let lastManualInputAt else { return false }
            let elapsed = now.timeIntervalSince(lastManualInputAt)
            return elapsed >= 0 && elapsed <= manualInputWindow
        }
    }
}

@MainActor
@Observable
final class SystemHUDMonitor {
    var activeHUD: ActiveSystemHUD?
    var batteryPercent: Int = 100
    var isCharging: Bool = false
    var volumeStepProvider: () -> AdjustmentStep = { .standard }
    var brightnessStepProvider: () -> AdjustmentStep = { .standard }
    var brightnessTriggerProvider: () -> BrightnessHUDTrigger = { .manualOnly }

    private var dismissTask: Task<Void, Never>?
    private var batteryPollTimer: Timer?
    private var volumePollTimer: Timer?
    private var lastVolume: Float = -1
    private var lastMuted: Bool = false
    private var lastBrightness: Float = -1
    private var lastManualBrightnessInputAt: Date?
    private var lastChargingState: Bool?
    private var hudKeyTap: CFMachPort?
    private var passiveBrightnessKeyMonitor: Any?
    private static weak var activeMonitor: SystemHUDMonitor?

    private typealias DisplayServicesGetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias DisplayServicesSetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let displayServicesHandle: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
        RTLD_LAZY
    )
    private static let getBrightnessFn: DisplayServicesGetBrightnessFn? = {
        guard let handle = displayServicesHandle,
              let sym = dlsym(handle, "DisplayServicesGetBrightness")
        else { return nil }
        return unsafeBitCast(sym, to: DisplayServicesGetBrightnessFn.self)
    }()
    private static let setBrightnessFn: DisplayServicesSetBrightnessFn? = {
        guard let handle = displayServicesHandle,
              let sym = dlsym(handle, "DisplayServicesSetBrightness")
        else { return nil }
        return unsafeBitCast(sym, to: DisplayServicesSetBrightnessFn.self)
    }()

    init() {
        Self.activeMonitor = self
        let initialBattery = Self.readBatteryInfo()
        self.batteryPercent = initialBattery.percent
        self.isCharging = initialBattery.isCharging
        self.lastChargingState = initialBattery.isCharging

        let initialAudio = Self.readSystemAudio()
        self.lastVolume = initialAudio.volume
        self.lastMuted = initialAudio.isMuted

        self.lastBrightness = Self.readDisplayBrightness()
        installPassiveBrightnessKeyMonitor()
        installHUDKeyTapIfTrusted()

        // Fast lightweight CoreAudio + DisplayServices poll (150ms, <0.05% CPU)
        volumePollTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkVolumeAndBrightnessChange()
            }
        }

        // Battery / power adapter state monitor (every 1.5s) + retry key tap once Accessibility is granted
        batteryPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkBatteryChange()
                self?.installHUDKeyTapIfTrusted()
            }
        }
    }

    private func installPassiveBrightnessKeyMonitor() {
        guard passiveBrightnessKeyMonitor == nil else { return }
        passiveBrightnessKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] event in
            guard event.subtype.rawValue == 8 else { return }
            let keyCode = (event.data1 >> 16) & 0xffff
            let keyState = (event.data1 >> 8) & 0xff
            guard (keyCode == 2 || keyCode == 3), keyState == 0x0a else { return }
            Task { @MainActor in
                self?.lastManualBrightnessInputAt = Date()
            }
        }
    }

    // MARK: - Suppress macOS System OSD via CGEventTap

    private func installHUDKeyTapIfTrusted() {
        guard hudKeyTap == nil, AXIsProcessTrusted() else { return }
        let mask: CGEventMask = 1 << NSEvent.EventType.systemDefined.rawValue
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, _ in
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard let monitor = SystemHUDMonitor.activeMonitor else { return false }
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        if let p = monitor.hudKeyTap {
                            CGEvent.tapEnable(tap: p, enable: true)
                        }
                        return false
                    }
                    guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
                          let nsEvent = NSEvent(cgEvent: event),
                          nsEvent.subtype.rawValue == 8
                    else { return false }
                    return monitor.handleHardwareHUDKey(data1: nsEvent.data1, flags: nsEvent.modifierFlags)
                }
                return handled ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: nil
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }

        hudKeyTap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    /// Intercepts NX_KEYTYPE_SOUND_UP(0), SOUND_DOWN(1), BRIGHTNESS_UP(2), BRIGHTNESS_DOWN(3), MUTE(7)
    /// so macOS OSDUIHelper does not show a duplicate HUD in the top-right corner.
    private func handleHardwareHUDKey(data1: Int, flags: NSEvent.ModifierFlags) -> Bool {
        let keyCode = (data1 >> 16) & 0xffff
        let keyState = (data1 >> 8) & 0xff // 0x0a = keyDown, 0x0b = keyUp
        guard [0, 1, 2, 3, 7].contains(keyCode) else { return false }

        // Swallow keyUp for intercepted HUD keys
        if keyState == 0x0b {
            return true
        }
        guard keyState == 0x0a else { return false }

        let fineStep = flags.contains(.option) && flags.contains(.shift)

        switch keyCode {
        case 0, 1:
            let step = volumeStepProvider().delta(fine: fineStep)
            return adjustSystemVolume(delta: keyCode == 0 ? step : -step)
        case 2, 3:
            let step = brightnessStepProvider().delta(fine: fineStep)
            return adjustDisplayBrightness(delta: keyCode == 2 ? step : -step)
        case 7:
            return toggleSystemMute()
        default:
            return false
        }
    }

    private func adjustSystemVolume(delta: Float) -> Bool {
        let current = Self.readSystemAudio()
        guard current.volume >= 0 else { return false }
        let next = min(max(current.volume + delta, 0), 1)
        let unmute = delta > 0 && current.isMuted
        guard Self.writeSystemVolume(next, muted: unmute ? false : (next == 0 ? true : current.isMuted)) else {
            return false
        }
        let finalMuted = unmute ? false : (next == 0 ? true : current.isMuted)
        lastVolume = next
        lastMuted = finalMuted
        showHUD(.volume(level: next, isMuted: finalMuted), duration: .seconds(1.8))
        return true
    }

    private func toggleSystemMute() -> Bool {
        let current = Self.readSystemAudio()
        guard current.volume >= 0 else { return false }
        let nextMuted = !current.isMuted
        guard Self.writeSystemMute(nextMuted) else { return false }
        lastVolume = current.volume
        lastMuted = nextMuted
        showHUD(.volume(level: current.volume, isMuted: nextMuted), duration: .seconds(1.8))
        return true
    }

    private func adjustDisplayBrightness(delta: Float) -> Bool {
        let current = Self.readDisplayBrightness()
        guard current >= 0 else { return false }
        let next = min(max(current + delta, 0), 1)
        guard Self.writeDisplayBrightness(next) else { return false }
        lastBrightness = next
        lastManualBrightnessInputAt = Date()
        showHUD(.brightness(level: next), duration: .seconds(1.8))
        return true
    }

    private func checkVolumeAndBrightnessChange() {
        let current = Self.readSystemAudio()
        if current.volume >= 0 {
            let volChanged = lastVolume >= 0 && abs(current.volume - lastVolume) > 0.005
            let muteChanged = lastVolume >= 0 && current.isMuted != lastMuted
            lastVolume = current.volume
            lastMuted = current.isMuted
            if volChanged || muteChanged {
                showHUD(.volume(level: current.volume, isMuted: current.isMuted), duration: .seconds(1.8))
                return
            }
        }

        let brightness = Self.readDisplayBrightness()
        if brightness >= 0 {
            let previous = lastBrightness
            lastBrightness = brightness
            let policy = BrightnessHUDPolicy(trigger: brightnessTriggerProvider())
            if policy.shouldShowPolledBrightnessChange(
                previous: previous,
                current: brightness,
                now: Date(),
                lastManualInputAt: lastManualBrightnessInputAt
            ) {
                showHUD(.brightness(level: brightness), duration: .seconds(1.8))
            }
        }
    }

    private func checkBatteryChange() {
        let info = Self.readBatteryInfo()
        batteryPercent = info.percent
        isCharging = info.isCharging

        if let prev = lastChargingState, prev != info.isCharging {
            lastChargingState = info.isCharging
            showHUD(.charging(percent: info.percent, isCharging: info.isCharging), duration: .seconds(3.0))
        } else {
            lastChargingState = info.isCharging
        }
    }

    private func showHUD(_ hud: ActiveSystemHUD, duration: Duration) {
        activeHUD = hud
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.activeHUD = nil
        }
    }

    // MARK: - CoreAudio System Volume

    private static func readSystemAudio() -> (volume: Float, isMuted: Bool) {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var propSize = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &propSize,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            return (-1, false)
        }

        var volume: Float32 = -1
        var volSize = UInt32(MemoryLayout<Float32>.size)

        // Try VirtualMainVolume first (best for built-in + Bluetooth/AirPods), then VolumeScalar
        let selectors: [AudioObjectPropertySelector] = [
            kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            kAudioDevicePropertyVolumeScalar
        ]
        let elements: [AudioObjectPropertyElement] = [kAudioObjectPropertyElementMain, 1, 2]
        outer: for selector in selectors {
            for element in elements {
                var volAddr = AudioObjectPropertyAddress(
                    mSelector: selector,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: element
                )
                if AudioObjectHasProperty(deviceID, &volAddr) {
                    if AudioObjectGetPropertyData(deviceID, &volAddr, 0, nil, &volSize, &volume) == noErr {
                        break outer
                    }
                }
            }
        }

        var muted: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &muteAddr) {
            AudioObjectGetPropertyData(deviceID, &muteAddr, 0, nil, &muteSize, &muted)
        }

        return (volume, muted != 0)
    }

    private static func defaultOutputDeviceID() -> AudioObjectID {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var propSize = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &propSize,
            &deviceID
        )
        return status == noErr ? deviceID : AudioObjectID(kAudioObjectUnknown)
    }

    private static func writeSystemVolume(_ level: Float, muted: Bool) -> Bool {
        let deviceID = defaultOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return false }

        var vol = Float32(min(max(level, 0), 1))
        let volSize = UInt32(MemoryLayout<Float32>.size)
        let selectors: [AudioObjectPropertySelector] = [
            kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            kAudioDevicePropertyVolumeScalar
        ]
        var wrote = false
        for selector in selectors {
            var addr = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
               settable.boolValue,
               AudioObjectSetPropertyData(deviceID, &addr, 0, nil, volSize, &vol) == noErr {
                wrote = true
                break
            }
        }
        _ = writeSystemMute(muted)
        return wrote
    }

    private static func writeSystemMute(_ muted: Bool) -> Bool {
        let deviceID = defaultOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return false }
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(deviceID, &addr),
              AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
              settable.boolValue
        else { return false }
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &value) == noErr
    }

    // MARK: - DisplayServices Brightness

    private static func targetDisplayID() -> CGDirectDisplayID {
        var displayCount: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 8)
        if CGGetOnlineDisplayList(8, &displays, &displayCount) == .success {
            for i in 0..<Int(displayCount) {
                if CGDisplayIsBuiltin(displays[i]) != 0 {
                    return displays[i]
                }
            }
        }
        return CGMainDisplayID()
    }

    private static func readDisplayBrightness() -> Float {
        guard let fn = getBrightnessFn else { return -1 }
        let targetID = targetDisplayID()
        var level: Float = -1
        if fn(targetID, &level) == 0, level >= 0 {
            return min(max(level, 0), 1)
        }
        if targetID != CGMainDisplayID(), fn(CGMainDisplayID(), &level) == 0, level >= 0 {
            return min(max(level, 0), 1)
        }
        return -1
    }

    private static func writeDisplayBrightness(_ level: Float) -> Bool {
        guard let fn = setBrightnessFn else { return false }
        let clamped = min(max(level, 0), 1)
        let targetID = targetDisplayID()
        if fn(targetID, clamped) == 0 {
            return true
        }
        if targetID != CGMainDisplayID(), fn(CGMainDisplayID(), clamped) == 0 {
            return true
        }
        return false
    }

    // MARK: - IOKit Battery Info

    private static func readBatteryInfo() -> (percent: Int, isCharging: Bool) {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let source = list.first,
              let desc = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any]
        else {
            return (100, false)
        }

        let capacity = desc[kIOPSCurrentCapacityKey] as? Int ?? 100
        let maxCapacity = desc[kIOPSMaxCapacityKey] as? Int ?? 100
        let percent = maxCapacity > 0 ? Int(round(Double(capacity) * 100.0 / Double(maxCapacity))) : capacity
        let powerState = desc[kIOPSPowerSourceStateKey] as? String ?? ""
        let charging = (desc[kIOPSIsChargingKey] as? Bool ?? false) || (powerState == kIOPSACPowerValue)
        return (min(max(percent, 0), 100), charging)
    }
}
