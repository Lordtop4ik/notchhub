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
        let arguments = CommandLine.arguments
        if arguments.count == 3, arguments[1] == "--check-media-owner" {
            exit(MediaRemoteBridge().ownsSystemSession(arguments[2]) ? 0 : 1)
        }
        let app = NSApplication.shared
        let delegate = NotchHubApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleURL.pathExtension == "app" { Diagnostics.shared.start(settings.language) }
        systemHUD.volumeStepProvider = { [weak settings] in settings?.volumeStep ?? .standard }
        systemHUD.brightnessStepProvider = { [weak settings] in settings?.brightnessStep ?? .standard }
        systemHUD.brightnessTriggerProvider = { [weak settings] in
            settings?.brightnessHUDTrigger ?? .manualOnly
        }
        permissions.onAccessibilityGranted = { [weak media] in media?.refreshAfterPermissionGranted() }
        state.onExpand = { [weak settings] in settings?.playFeedback() }
        state.onDragFeedback = state.onExpand
        settings.onLanguageChanged = { [weak self] lang in
            self?.settingsWindow?.title = lang.t("NotchHub Settings", "Настройки NotchHub")
        }
        settings.onDownloadsChanged = { [weak self] enabled in
            self?.updateDownloads(enabled, interactive: true)
        }
        if settings.liveDownloads { updateDownloads(true, interactive: false) }
        if Bundle.main.bundleURL.pathExtension == "app" { _ = AppUpdates.shared }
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

        if !UserDefaults.standard.bool(forKey: "nh.hasCompletedOnboarding") {
            openOnboardingWindow()
        }
    }

    private func updateDownloads(_ enabled: Bool, interactive: Bool) {
        guard enabled else {
            downloads.stopMonitoring()
            return
        }
        downloads.startMonitoring { [weak self] in
            guard let self else { return }
            settings.liveDownloads = false
            guard interactive, let window = settingsWindow, window.isVisible else { return }
            let lang = settings.language
            let alert = NSAlert()
            alert.messageText = lang.t("Downloads unavailable", "Нет доступа к загрузкам")
            alert.informativeText = lang.t(
                "Check Files and Folders in System Settings, then enable download tracking again.",
                "Проверьте доступ в разделе «Файлы и папки» настроек macOS и включите отслеживание снова."
            )
            alert.addButton(withTitle: lang.t("Close", "Закрыть"))
            alert.addButton(withTitle: lang.t("System Settings", "Настройки macOS"))
            alert.beginSheetModal(for: window) { response in
                if response == .alertSecondButtonReturn,
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                    NSWorkspace.shared.open(url)
                }
            }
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
        state.expand(tab: .nook)
    }

    @objc private func openTray() {
        state.expand(tab: .tray)
    }

    @objc private func openSettingsWindow() {
        Diagnostics.shared.record(.settings_opened)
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
                },
                onEnableMirror: { [weak self] in
                    self?.permissions.requestCamera()
                },
                onEnableCalendar: { [weak self] in
                    self?.permissions.requestCalendar {
                        self?.calendar.markAccessGranted()
                    }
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
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 420),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "NotchHub"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .normal
        window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentView = NSHostingView(
            rootView: OnboardingView(
                permissions: permissions,
                language: Bindable(settings).language,
                returningToSettings: settingsWindow?.isVisible == true,
                onFinish: { [weak self, weak window] in
                    guard let self else { return }
                    window?.close()
                    if let settingsWindow, settingsWindow.isVisible {
                        settingsWindow.makeKeyAndOrderFront(nil)
                    } else {
                        state.previewAfterSetup(tab: settings.enableNookTab ? .nook : .tray)
                    }
                }
            )
        )
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        self.onboardingWindow = window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === onboardingWindow else { return }
        if !UserDefaults.standard.bool(forKey: "nh.hasCompletedOnboarding") {
            Diagnostics.shared.record(.onboarding_completed)
        }
        UserDefaults.standard.set(true, forKey: "nh.hasCompletedOnboarding")
        permissions.stopLivePolling()
        onboardingWindow = nil
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
