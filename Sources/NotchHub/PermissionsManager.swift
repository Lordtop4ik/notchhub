import AVFoundation
import AppKit
import ApplicationServices
import CoreGraphics
import EventKit
import Foundation
import Observation

@MainActor
@Observable
final class PermissionsManager {
    var cameraGranted: Bool = false
    var calendarGranted: Bool = false
    var accessibilityGranted: Bool = false
    var screenRecordingGranted: Bool = false

    private var refreshTimer: Timer?
    private var activeObserver: NSObjectProtocol?
    private var eventStore = EKEventStore()
    private var calendarGrantedInSession: Bool = false
    private var lastLoggedStatusKey: String = ""

    init() {
        refresh()
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    func startLivePolling() {
        refresh()
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    func stopLivePolling() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func refresh() {
        let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let calStatus = EKEventStore.authorizationStatus(for: .event)
        let axTrusted = AXIsProcessTrusted()
        let screenOK = CGPreflightScreenCaptureAccess()

        cameraGranted = (camStatus == .authorized)
        calendarGranted = calendarGrantedInSession || (calStatus == .fullAccess || calStatus.rawValue == 3)
        accessibilityGranted = axTrusted
        screenRecordingGranted = screenOK

        let key = "ax=\(axTrusted) cam=\(camStatus.rawValue) cal=\(calStatus.rawValue) scr=\(screenOK)"
        if key != lastLoggedStatusKey {
            lastLoggedStatusKey = key
            NotchLogger.log("Permissions", "status changed: \(key)")
        }
    }

    func requestCamera() {
        NSApp.activate(ignoringOtherApps: true)
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                Task { @MainActor in
                    NSApp.activate(ignoringOtherApps: true)
                    self?.refresh()
                }
            }
        } else if status != .authorized {
            openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
        }
    }

    func requestCalendar() {
        NSApp.activate(ignoringOtherApps: true)
        let status = EKEventStore.authorizationStatus(for: .event)
        NotchLogger.log("Permissions", "requestCalendar tapped; current EKAuthorizationStatus=\(status.rawValue)")
        if status == .fullAccess || status.rawValue == 3 {
            refresh()
            return
        }
        // Clear any stale ad-hoc CDHash entry in Calendar TCC so macOS prompts cleanly for the current build.
        if status != .notDetermined, let bundleID = Bundle.main.bundleIdentifier {
            NotchLogger.log("Permissions", "resetting stale Calendar TCC for \(bundleID)")
            resetTCCEntry(service: "Calendar", bundleID: bundleID)
        }
        // Retain the EKEventStore on self so ARC never tears down the XPC request before the user clicks Allow!
        self.eventStore = EKEventStore()
        self.eventStore.requestFullAccessToEvents { [weak self] granted, error in
            Task { @MainActor in
                guard let self else { return }
                let afterStatus = EKEventStore.authorizationStatus(for: .event)
                NotchLogger.log(
                    "Permissions",
                    "requestFullAccessToEvents callback: granted=\(granted) afterStatus=\(afterStatus.rawValue) error=\(error?.localizedDescription ?? "nil")"
                )
                if granted || afterStatus == .fullAccess || afterStatus.rawValue == 3 {
                    self.calendarGrantedInSession = true
                    self.calendarGranted = true
                }
                NSApp.activate(ignoringOtherApps: true)
                self.refresh()
                if !granted && !self.calendarGranted {
                    self.openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
                }
            }
        }
    }

    func requestAccessibility() {
        // Ad-hoc rebuilds change the binary CDHash; macOS keeps stale TCC rows even if toggled off/on.
        // Clear any stale entry for our bundle ID when currently untrusted so macOS shows the native
        // "Open System Settings" prompt and adds NotchHub cleanly to Accessibility.
        if !AXIsProcessTrusted(), let bundleID = Bundle.main.bundleIdentifier {
            resetTCCEntry(service: "Accessibility", bundleID: bundleID)
        }
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    func openAccessibilitySettings() {
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    func openAutomationSettings() {
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func relaunchApp() {
        let bundlePath = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.35 && open -n \"\(bundlePath)\""]
        try? task.run()
        NSApp.terminate(nil)
    }

    private func resetTCCEntry(service: String, bundleID: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = ["reset", service, bundleID]
        task.standardOutput = Pipe()
        task.standardError = Pipe()
        try? task.run()
        task.waitUntilExit()
    }

    private func openSystemSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}
