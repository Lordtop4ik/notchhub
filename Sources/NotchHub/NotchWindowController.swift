import AppKit
import SwiftUI
import QuickLookUI

final class NotchPanel: NSPanel, @MainActor QLPreviewPanelDataSource {
    private var previewURLs: [URL] = []
    private var isClosingPreview = false
    private var pendingPreview: [URL]?

    func preview(_ urls: [URL]) {
        guard !urls.isEmpty, let preview = QLPreviewPanel.shared() else { return }
        // Quick Look keeps the panel visible until its closing animation finishes.
        if isClosingPreview {
            pendingPreview = urls
            return
        }
        previewURLs = urls
        preview.updateController()
        preview.reloadData()
        preview.currentPreviewItemIndex = 0
        preview.makeKeyAndOrderFront(nil)
    }

    func dismissPreview(_ preview: QLPreviewPanel) {
        isClosingPreview = true
        preview.orderOut(nil)
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { !previewURLs.isEmpty }
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = self }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            previewURLs = []
            isClosingPreview = false
            if let urls = pendingPreview {
                pendingPreview = nil
                Task { @MainActor in
                    if self.isKeyWindow { self.preview(urls) }
                }
            }
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        previewURLs[index] as NSURL
    }

    var onKeyEvent: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let onKeyEvent, onKeyEvent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if let onKeyEvent, onKeyEvent(event) {
            return
        }
        super.keyDown(with: event)
    }
}

struct DropDestination {
    var dualZone = false

    func zone(at x: CGFloat, midpoint: CGFloat) -> NotchDropZone {
        dualZone && x >= midpoint ? .airdrop : .tray
    }
}

// A single drag can produce several callbacks, including failures, in any order.
@MainActor
final class PromisedDrop {
    private var files: [[URL]]
    private var remaining = 0
    private let deliver: ([URL]) -> Void

    init(count: Int, deliver: @escaping ([URL]) -> Void) {
        files = Array(repeating: [], count: count)
        self.deliver = deliver
    }

    func expectFiles(_ count: Int) {
        remaining += max(1, count)
    }

    func received(_ url: URL?, from index: Int) {
        if let url { files[index].append(url) }
        remaining -= 1
        if remaining == 0 {
            let urls = files.flatMap { $0 }
            if !urls.isEmpty { deliver(urls) }
        }
    }
}

private final class NotchDropContainerView: NSView {
    private let state: NotchState
    private let tray: FileTrayManager
    private let settings: SettingsStore
    private let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "NotchHub.FilePromiseQueue"
        queue.qualityOfService = .userInitiated
        return queue
    }()

    init(frame: NSRect, state: NotchState, tray: FileTrayManager, settings: SettingsStore) {
        self.state = state
        self.tray = tray
        self.settings = settings
        super.init(frame: frame)

        var types: [NSPasteboard.PasteboardType] = [
            .fileURL,
            .png,
            .tiff
        ]
        let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map {
            NSPasteboard.PasteboardType($0)
        }
        types.append(contentsOf: promiseTypes)
        registerForDraggedTypes(types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // A mouse-up monitor may dismiss the visual popup before AppKit
    // delivers performDragOperation. Keep routing tied to the drag session.
    private var destination = DropDestination()

    private func dropZone(_ sender: any NSDraggingInfo) -> NotchDropZone {
        let point = convert(sender.draggingLocation, from: nil)
        return destination.zone(at: point.x, midpoint: bounds.midX)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !state.isDraggingOut else { return [] }
        destination = DropDestination(dualZone: settings.dualZoneDropPopup && !state.isExpanded)
        state.updateDropTarget(dropZone(sender), dualZone: destination.dualZone)
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !state.isDraggingOut else { return [] }
        if destination.dualZone {
            state.updateDropTarget(dropZone(sender), dualZone: true)
        }
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        guard !state.isDraggingOut else { return }
        destination = DropDestination()
        state.closeDropPopup()
        state.collapseIfUnpinned()
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        guard !state.isDraggingOut else { return }
        destination = DropDestination()
        state.finishDrag()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard !state.isDraggingOut else { return false }
        let targetZone = dropZone(sender)
        destination = DropDestination()
        state.closeDropPopup()
        let pasteboard = sender.draggingPasteboard
        var handled = false

        // 1. File promises (macOS Cmd+Shift+3/4/5 screenshot thumbnails, Photos, Safari, Mail)
        if let receivers = pasteboard.readObjects(
            forClasses: [NSFilePromiseReceiver.self],
            options: nil
        ) as? [NSFilePromiseReceiver], !receivers.isEmpty {
            let destDir = targetZone == .airdrop ? FileManager.default.temporaryDirectory : tray.dropStorageDirectory
            let drop = PromisedDrop(count: receivers.count) { [weak self] urls in
                guard let self else { return }
                if targetZone == .airdrop {
                    self.tray.shareViaAirDrop(urls)
                } else {
                    self.tray.addFiles(urls, isManagedCopy: true)
                    self.state.revealTrayForDrop()
                }
            }
            for (index, receiver) in receivers.enumerated() {
                receiver.receivePromisedFiles(
                    atDestination: destDir,
                    options: [:],
                    operationQueue: promiseQueue
                ) { @Sendable fileURL, error in
                    let result = error == nil ? fileURL : nil
                    Task { @MainActor in
                        drop.received(result, from: index)
                    }
                }
                // AppKit only populates fileNames after receivePromisedFiles.
                let names = receiver.fileNames
                drop.expectFiles(names.isEmpty ? receiver.fileTypes.count : names.count)
            }
            handled = true
        }

        // 2. Regular file URLs (Finder files)
        if !handled,
           let urls = pasteboard.readObjects(
               forClasses: [NSURL.self],
               options: [.urlReadingFileURLsOnly: true]
           ) as? [URL], !urls.isEmpty {
            if targetZone == .airdrop {
                tray.shareViaAirDrop(urls)
            } else {
                tray.addFiles(urls, isManagedCopy: false)
                state.revealTrayForDrop()
            }
            handled = true
        }

        // A raw screenshot has no file URL yet. Route it before adding anything to Tray.
        if !handled {
            let png = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff).flatMap {
                NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:])
            }
            if let png, let savedURL = tray.saveImageData(png, addToTray: targetZone == .tray) {
                if targetZone == .airdrop {
                    tray.shareViaAirDrop([savedURL])
                } else {
                    state.revealTrayForDrop()
                }
                handled = true
            }
        }

        return handled
    }
}

@MainActor
final class NotchWindowController {
    let state: NotchState
    let media: MediaController
    let tray: FileTrayManager
    let downloads: DownloadMonitor
    let calendar: CalendarManager
    let notes: NotesManager
    let timerManager: TimerManager
    let tasks: TasksManager
    let clipboard: ClipboardManager
    let shortcuts: ShortcutsManager
    let systemHUD: SystemHUDMonitor
    let settings: SettingsStore
    let onOpenSettings: () -> Void

    private var panel: NotchPanel!
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var resignKeyObserver: NSObjectProtocol?
    private var wakeObservers: [NSObjectProtocol] = []
    private var previousApp: NSRunningApplication?
    private var activationTask: Task<Void, Never>?
    private var lastObservedDragPasteboardCount: Int = NSPasteboard(name: .drag).changeCount

    init(
        state: NotchState,
        media: MediaController,
        tray: FileTrayManager,
        downloads: DownloadMonitor,
        calendar: CalendarManager,
        notes: NotesManager,
        timerManager: TimerManager,
        tasks: TasksManager,
        clipboard: ClipboardManager,
        shortcuts: ShortcutsManager,
        systemHUD: SystemHUDMonitor,
        settings: SettingsStore,
        onOpenSettings: @escaping () -> Void
    ) {
        self.state = state
        self.media = media
        self.tray = tray
        self.downloads = downloads
        self.calendar = calendar
        self.notes = notes
        self.timerManager = timerManager
        self.tasks = tasks
        self.clipboard = clipboard
        self.shortcuts = shortcuts
        self.systemHUD = systemHUD
        self.settings = settings
        self.onOpenSettings = onOpenSettings

        setupPanel()
        observeTrackPreview()
        observeStateChanges()
        setupMouseMonitors()
        observeWindowAndScreenChanges()
    }

    private func setupPanel() {
        let screen = targetScreen()
        updateNotchGeometry(for: screen)

        let fixedFrame = fixedPanelFrame(on: screen)
        let panel = NotchPanel(
            contentRect: fixedFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true

        panel.onKeyEvent = { [weak self] event in
            self?.handleKeyEvent(event) ?? false
        }

        let dropContainer = NotchDropContainerView(
            frame: NSRect(origin: .zero, size: fixedFrame.size),
            state: state,
            tray: tray,
            settings: settings
        )
        dropContainer.autoresizingMask = [.width, .height]

        let rootView = NotchContainerView(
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
            onOpenSettings: onOpenSettings
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = dropContainer.bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        dropContainer.addSubview(hostingView)
        panel.contentView = dropContainer

        panel.orderFrontRegardless()
        self.panel = panel
    }

    private var isEditingTextInNotch: Bool {
        panel.firstResponder is NSTextView
    }

    private var hasVisibleStandardWindow: Bool {
        NSApp.windows.contains { $0 !== panel && $0.isVisible && !$0.isMiniaturized }
    }

    func prepareForStandardWindow() {
        activationTask?.cancel()
        activationTask = nil
        previousApp = nil
        if isEditingTextInNotch {
            panel.makeFirstResponder(nil)
        }
        if panel.isKeyWindow {
            panel.resignKey()
        }
        panel.ignoresMouseEvents = true
    }

    private var currentActiveTab: NotchTab {
        settings.enableNookTab ? state.selectedTab : .tray
    }

    private var currentExpandedWidth: CGFloat {
        if state.isDropPopupActive && !state.isExpanded {
            return state.dropPopupWidth
        }
        return state.effectiveExpandedWidth(settings: settings)
    }

    private var isClosedMusicWingActive: Bool {
        if case .volume = systemHUD.activeHUD, settings.liveVolumeHUD { return false }
        if case .brightness = systemHUD.activeHUD, settings.liveBrightnessHUD { return false }
        if case .charging = systemHUD.activeHUD, settings.liveBatteryHUD { return false }
        if settings.liveMusic && media.isTrackChangePeekActive { return true }
        if settings.liveTimer && timerManager.primaryRunningTimer != nil { return false }
        return settings.liveMusic && media.shouldShowInClosedNotch
    }

    private var currentClosedWingWidth: CGFloat {
        if case .volume = systemHUD.activeHUD, settings.liveVolumeHUD { return 74 }
        if case .brightness = systemHUD.activeHUD, settings.liveBrightnessHUD { return 74 }
        if case .charging = systemHUD.activeHUD, settings.liveBatteryHUD { return 58 }
        if settings.liveMusic && media.isTrackChangePeekActive { return 46 }
        if settings.liveTimer && timerManager.primaryRunningTimer != nil { return 56 }
        if settings.liveMusic && media.shouldShowInClosedNotch { return 46 }
        if settings.liveTrayBadge && !tray.items.isEmpty { return 46 }
        return 0
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        if let preview = event.window as? QLPreviewPanel {
            if event.keyCode == 49 || event.keyCode == 53 {
                if !event.isARepeat { panel.dismissPreview(preview) }
                return true
            }
            return false
        }
        guard state.isExpanded else { return false }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if event.keyCode == 53 {
            if isEditingTextInNotch {
                panel.makeFirstResponder(nil)
            } else if currentActiveTab == .tray && !tray.selectedIDs.isEmpty {
                tray.clearSelection()
            } else {
                state.collapseImmediately()
            }
            return true
        }

        if flags.contains(.command) && event.keyCode == 43 {
            onOpenSettings()
            return true
        }

        if isEditingTextInNotch {
            return false
        }

        if flags.contains(.command) {
            switch event.keyCode {
            case 0: // A / Ф
                if !tray.items.isEmpty {
                    state.selectedTab = .tray
                    tray.selectAll()
                    return true
                }
            case 8: // C / С
                if currentActiveTab == .tray || !tray.selectedIDs.isEmpty {
                    tray.copySelectedToPasteboard()
                    return true
                }
            case 9: // V / М
                if tray.pasteFromPasteboard() {
                    state.selectedTab = .tray
                    return true
                }
            default:
                break
            }
            switch chars {
            case "a", "ф":
                if !tray.items.isEmpty {
                    state.selectedTab = .tray
                    tray.selectAll()
                    return true
                }
            case "c", "с":
                if currentActiveTab == .tray || !tray.selectedIDs.isEmpty {
                    tray.copySelectedToPasteboard()
                    return true
                }
            case "v", "м":
                if tray.pasteFromPasteboard() {
                    state.selectedTab = .tray
                    return true
                }
            default:
                break
            }
        }

        guard currentActiveTab == .tray else { return false }

        if event.keyCode == 51 || event.keyCode == 117 {
            if !tray.selectedIDs.isEmpty {
                tray.removeSelected()
                return true
            }
        }

        if event.keyCode == 123 {
            tray.moveSelection(offset: -1, extending: flags.contains(.shift))
            return true
        }
        if event.keyCode == 124 {
            tray.moveSelection(offset: 1, extending: flags.contains(.shift))
            return true
        }

        if event.keyCode == 49, !tray.selectedIDs.isEmpty {
            if !event.isARepeat { panel.preview(tray.selectedItems.map(\.url)) }
            return true
        }

        return false
    }

    private func targetScreen() -> NSScreen {
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.main ?? NSScreen.screens.first!
    }

    private func updateNotchGeometry(for screen: NSScreen) {
        let topInset = screen.safeAreaInsets.top
        let menuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY

        state.expandedWidth = min(960, screen.frame.width - 80)

        if topInset > 0,
           let leftArea = screen.auxiliaryTopLeftArea,
           let rightArea = screen.auxiliaryTopRightArea {
            let notchWidth = screen.frame.width - leftArea.width - rightArea.width
            let exactHeight = min(leftArea.height, topInset)
            state.closedWidth = max(notchWidth, 180)
            state.closedHeight = max(exactHeight, 30)
        } else {
            state.closedWidth = 200
            state.closedHeight = menuBarHeight > 0 ? min(menuBarHeight, 32) : 28
        }
    }

    private func fixedPanelFrame(on screen: NSScreen) -> NSRect {
        let width = state.expandedWidth + 64
        let height = state.expandedHeight + 56
        let x = screen.frame.midX - (width / 2)
        let y = screen.frame.maxY - height
        return NSRect(x: x, y: y, width: width, height: height)
    }

    // Keep passive previews separate from syncPanelState(), which can activate the app.
    private func observeTrackPreview() {
        withObservationTracking {
            _ = media.isTrackChangePeekActive
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeTrackPreview()
                if self.settings.liveMusic && self.media.isTrackChangePeekActive && !self.state.isShowingAnyExpandedUI {
                    self.panel.orderFrontRegardless()
                }
            }
        }
    }

    private func observeStateChanges() {
        withObservationTracking {
            _ = state.isExpanded
            _ = state.isDropPopupActive
            _ = state.isDraggingOver
            _ = state.isHoveringDownload
            _ = state.selectedTab
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.syncPanelState()
                self?.observeStateChanges()
            }
        }
    }

    private func syncPanelState() {
        if state.selectedTab == .tray && isEditingTextInNotch {
            panel.makeFirstResponder(nil)
        }

        activationTask?.cancel()
        activationTask = nil

        if state.isExpanded || state.isDropPopupActive || state.isDraggingOver {
            panel.ignoresMouseEvents = false
            panel.orderFrontRegardless()
            if state.isExpanded && !state.isDraggingOver {
                if hasVisibleStandardWindow {
                    previousApp = nil
                } else if let front = NSWorkspace.shared.frontmostApplication,
                          front.bundleIdentifier != Bundle.main.bundleIdentifier {
                    previousApp = front
                }
                activationTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(55))
                    guard !Task.isCancelled, let self, self.state.isExpanded, !self.state.isDraggingOver else { return }
                    NSApp.activate(ignoringOtherApps: true)
                    self.panel.makeKeyAndOrderFront(nil)
                }
            }
        } else {
            if isEditingTextInNotch {
                panel.makeFirstResponder(nil)
            }
            if panel.isKeyWindow {
                panel.resignKey()
            }
            if hasVisibleStandardWindow {
                previousApp = nil
            } else if NSApp.isActive, let prev = previousApp {
                prev.activate()
                previousApp = nil
            }
            let loc = NSEvent.mouseLocation
            let insideClosed = closedHitRect(on: targetScreen()).contains(loc)
            panel.ignoresMouseEvents = !insideClosed && !state.isHoveringDownload
        }
    }

    private func dragPasteboardHasDroppablePayload() -> Bool {
        let pb = NSPasteboard(name: .drag)
        let types = pb.types ?? []
        if types.contains(.fileURL) || types.contains(.png) || types.contains(.tiff) {
            return true
        }
        let promiseTypes = Set(NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        return types.contains(where: { promiseTypes.contains($0) })
    }

    private var effectiveClosedWidth: CGFloat {
        max(140, state.closedWidth + CGFloat(settings.notchWidthOffset))
    }

    private func downloadHitRect(on screen: NSScreen) -> NSRect {
        guard settings.liveDownloads, downloads.isDownloading || downloads.recentCompletedFile != nil else { return .null }
        let wing = currentClosedWingWidth
        let width = effectiveClosedWidth + (wing > 0 ? (wing + 12) * 2 : 0)
        let frame = state.downloadFrame(notchWidth: width, detailed: downloads.expectedBytes != nil)
        return NSRect(x: screen.frame.midX + frame.minX, y: screen.frame.maxY - frame.maxY,
                      width: frame.width, height: frame.maxY + 1)
    }

    private func closedHitRect(on screen: NSScreen) -> NSRect {
        let wing = currentClosedWingWidth
        let w = wing > 0 ? (effectiveClosedWidth + (wing + 16) * 2) : (effectiveClosedWidth + 16)
        let h = max(state.closedHeight + 4, 34)
        return NSRect(
            x: screen.frame.midX - w / 2,
            y: screen.frame.maxY - h,
            width: w,
            height: h + 10
        )
    }

    private func leftArtworkWingRect(on screen: NSScreen) -> NSRect {
        let wing = currentClosedWingWidth
        let wingTotal = wing + 16
        let extraH: CGFloat = (state.isHoveringLeftArtwork && settings.showSongPreviewOnHover) ? 26 : 0
        let h = max(state.closedHeight + 4, 34) + extraH
        return NSRect(
            x: screen.frame.midX - (effectiveClosedWidth / 2) - wingTotal,
            y: screen.frame.maxY - h,
            width: wingTotal,
            height: h + 10
        )
    }

    private func expandedHitRect(on screen: NSScreen) -> NSRect {
        let w = currentExpandedWidth
        let hasBanner = settings.liveDownloads && (downloads.isDownloading || downloads.recentCompletedFile != nil)
        let h = state.panelHeight(tab: currentActiveTab, hasDownloadBanner: hasBanner)
        return NSRect(
            x: screen.frame.midX - w / 2,
            y: screen.frame.maxY - h,
            width: w,
            height: h + 10
        )
    }

    private func dragActivationRect(on screen: NSScreen) -> NSRect {
        let w = max(state.dropPopupWidth, 580)
        let h = max(state.dropPopupHeight, 172)
        return NSRect(
            x: screen.frame.midX - w / 2,
            y: screen.frame.maxY - h,
            width: w,
            height: h + 10
        )
    }

    private func setupMouseMonitors() {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            self?.handlePointerEvent(NSEvent.mouseLocation, type: event.type)
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp, .leftMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if self.handleKeyEvent(event) {
                    return nil
                }
                return event
            }
            if event.type == .leftMouseDown && self.state.isExpanded && event.window === self.panel {
                self.panel.makeKeyAndOrderFront(nil)
            }
            self.handlePointerEvent(NSEvent.mouseLocation, type: event.type)
            return event
        }
    }

    private func handlePointerEvent(_ location: NSPoint, type: NSEvent.EventType) {
        if state.isDraggingOut {
            return
        }
        let screen = targetScreen()

        if type == .leftMouseDown {
            state.finishDrag()
            lastObservedDragPasteboardCount = NSPasteboard(name: .drag).changeCount
            return
        }

        if type == .leftMouseDragged {
            let pb = NSPasteboard(name: .drag)
            let isRealFileDrag = pb.changeCount != lastObservedDragPasteboardCount && dragPasteboardHasDroppablePayload()
            if isRealFileDrag && (dragActivationRect(on: screen).contains(location) ||
               (state.isShowingAnyExpandedUI && expandedHitRect(on: screen).contains(location))) {
                panel.ignoresMouseEvents = false
                if !state.isDraggingOver { panel.orderFrontRegardless() }
                state.isHoveringNotch = true
                let destination = DropDestination(dualZone: settings.dualZoneDropPopup && !state.isExpanded)
                state.updateDropTarget(destination.zone(at: location.x, midpoint: screen.frame.midX),
                                       dualZone: destination.dualZone)
                return
            }
            // The monitor can open the panel before AppKit registers the drag.
            if state.isDraggingOver && !expandedHitRect(on: screen).contains(location) {
                state.closeDropPopup()
                state.collapseIfUnpinned()
                return
            }
        }

        if type == .leftMouseUp {
            lastObservedDragPasteboardCount = NSPasteboard(name: .drag).changeCount
            let wasDraggingOver = state.isDraggingOver
            state.finishDrag()
            if wasDraggingOver { return }
        }

        if state.isShowingAnyExpandedUI {
            state.isHoveringLeftArtwork = false
            if expandedHitRect(on: screen).contains(location) {
                state.finishPreview()
                panel.ignoresMouseEvents = false
                state.isHoveringNotch = true
            } else {
                state.isHoveringNotch = false
                if !isEditingTextInNotch {
                    state.collapseIfUnpinned()
                }
            }
        } else {
            if downloadHitRect(on: screen).contains(location) {
                state.cancelHoverExpand()
                state.isHoveringNotch = false
                state.isHoveringLeftArtwork = false
                state.isHoveringDownload = true
                panel.ignoresMouseEvents = false
                return
            }
            state.isHoveringDownload = false
            if isClosedMusicWingActive && leftArtworkWingRect(on: screen).contains(location) {
                panel.ignoresMouseEvents = false
                state.isHoveringLeftArtwork = true
                state.isHoveringNotch = false
                state.cancelHoverExpand()
                return
            }
            state.isHoveringLeftArtwork = false

            if closedHitRect(on: screen).contains(location) {
                panel.ignoresMouseEvents = false
                state.isHoveringNotch = true
                if settings.hoverToOpen {
                    state.scheduleHoverExpand(
                        delayMs: settings.hoverDelayMs,
                        hasTrayFiles: !tray.items.isEmpty,
                        settings: settings
                    )
                }
            } else {
                state.isHoveringNotch = false
                state.cancelHoverExpand()
                if !state.isDraggingOver {
                    panel.ignoresMouseEvents = true
                }
            }
        }
    }

    private func observeWindowAndScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let screen = self.targetScreen()
                self.updateNotchGeometry(for: screen)
                self.panel.setFrame(self.fixedPanelFrame(on: screen), display: true)
            }
        }

        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.state.isExpanded && !self.state.isHoveringNotch && !self.state.isPinned && !self.state.isDraggingOut {
                    self.state.collapseIfUnpinned()
                }
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    let screen = self.targetScreen()
                    self.updateNotchGeometry(for: screen)
                    self.panel.setFrame(self.fixedPanelFrame(on: screen), display: true)
                    self.panel.orderFrontRegardless()
                }
            }
            wakeObservers.append(obs)
        }
    }
}
