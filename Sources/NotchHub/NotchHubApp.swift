import AppKit
import SwiftUI

@main
@MainActor
final class NotchHubApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var windowController: NotchWindowController?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    private let settings = SettingsStore()
    private let permissions = PermissionsManager()
    private let state = NotchState()
    private let media = MediaController()
    private let tray = FileTrayManager()
    private let downloads = DownloadMonitor()
    private let calendar = CalendarManager()
    private let notes = NotesManager()
    private let timerManager = TimerManager()
    private let tasks = TasksManager()
    private let clipboard = ClipboardManager()
    private let shortcuts = ShortcutsManager()
    private let systemHUD = SystemHUDMonitor()

    static func main() {
        let app = NSApplication.shared
        let delegate = NotchHubApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        systemHUD.brightnessTriggerProvider = { [weak settings] in
            settings?.brightnessHUDTrigger ?? .manualOnly
        }
        settings.onLanguageChanged = { [weak self] lang in
            self?.settingsWindow?.title = lang.t("NotchHub Settings", "Настройки NotchHub")
        }
        setupStatusBarItem()
        windowController = NotchWindowController(
            state: state,
            media: media,
            tray: tray,
            downloads: downloads,
            calendar: calendar,
            notes: notes,
            timerManager: timerManager,
            tasks: tasks,
            clipboard: clipboard,
            shortcuts: shortcuts,
            systemHUD: systemHUD,
            settings: settings,
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            }
        )

        // Always scan permissions on launch/reinstall — if core Accessibility is missing, open the interactive setup window
        permissions.refresh()
        if !permissions.accessibilityGranted || !UserDefaults.standard.bool(forKey: "nh.hasCompletedOnboarding") {
            openOnboardingWindow()
        }
    }

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "rectangle.topthird.inset.filled",
                accessibilityDescription: "NotchHub"
            )
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "Toggle Notch", action: #selector(toggleNotch), keyEquivalent: "n")
        menu.addItem(withTitle: "Open Nook", action: #selector(openNook), keyEquivalent: "1")
        menu.addItem(withTitle: "Open Tray", action: #selector(openTray), keyEquivalent: "2")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        menu.addItem(withTitle: "Permissions Setup…", action: #selector(openOnboardingWindow), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit NotchHub", action: #selector(quitApp), keyEquivalent: "q")

        item.menu = menu
        self.statusItem = item
    }

    @objc private func toggleNotch() {
        state.toggle(hasTrayFiles: !tray.items.isEmpty, settings: settings)
    }

    @objc private func openNook() {
        state.expand(tab: .nook, haptic: settings.hapticFeedback)
    }

    @objc private func openTray() {
        state.expand(tab: .tray, haptic: settings.hapticFeedback)
    }

    @objc private func openSettingsWindow() {
        windowController?.prepareForStandardWindow()
        state.collapseImmediately()
        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = settings.language.t("NotchHub Settings", "Настройки NotchHub")
        window.center()
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentView = NSHostingView(
            rootView: SettingsView(
                settings: settings,
                tray: tray,
                onOpenOnboarding: { [weak self] in
                    self?.openOnboardingWindow()
                }
            )
        )
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        self.settingsWindow = window
    }

    @objc private func openOnboardingWindow() {
        windowController?.prepareForStandardWindow()
        state.collapseImmediately()
        if let existing = onboardingWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 470),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "NotchHub Permissions"
        window.center()
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .normal
        window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentView = NSHostingView(
            rootView: OnboardingView(
                permissions: permissions,
                accentColor: settings.accentTheme.color,
                onAccessibilityGranted: { [weak self] in
                    self?.media.refreshAfterPermissionGranted()
                },
                onCalendarGranted: { [weak self] in
                    self?.calendar.markAccessGranted()
                },
                onFinish: { [weak window] in
                    window?.close()
                }
            )
        )
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        self.onboardingWindow = window
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
