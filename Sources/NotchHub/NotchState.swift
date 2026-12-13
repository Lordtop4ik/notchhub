import AppKit
import Foundation
import Observation

enum NotchTab: String, CaseIterable, Identifiable {
    case nook = "Nook"
    case tray = "Tray"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .nook: return "lamp.desk.fill"
        case .tray: return "tray.fill"
        }
    }
}

enum NotchDropZone: Equatable {
    case none
    case tray
    case airdrop
}

@MainActor
@Observable
final class NotchState {
    var onExpand: (() -> Void)?
    var onDragFeedback: (() -> Void)?
    private var didPulseForDrag = false
    private var previewTask: Task<Void, Never>?
    var isExpanded: Bool = false
    var isHoveringNotch: Bool = false
    var isHoveringLeftArtwork: Bool = false
    var isHoveringDownload = false

    // Shared local geometry for SwiftUI and the panel's global mouse monitor.
    func downloadFrame(notchWidth: CGFloat, detailed: Bool = false) -> CGRect {
        let diameter = min(30, closedHeight - 2)
        return CGRect(x: notchWidth / 2 + 6, y: (closedHeight - diameter) / 2,
                      width: isHoveringDownload ? (detailed ? 218 : 130) : diameter, height: diameter)
    }
    var isDraggingOver: Bool = false
    var isDraggingOut: Bool = false {
        didSet { if isDraggingOut && !oldValue { onDragFeedback?() } }
    }
    var isDropPopupActive: Bool = false
    var hoveredDropZone: NotchDropZone = .none
    var isPinned: Bool = false
    var selectedTab: NotchTab = .nook

    var closedWidth: CGFloat = 200
    var closedHeight: CGFloat = 32
    var expandedWidth: CGFloat = 940
    var expandedHeight: CGFloat = 186

    func panelHeight(tab: NotchTab, hasDownloadBanner: Bool) -> CGFloat {
        if isDropPopupActive || (tab == .tray && !hasDownloadBanner) { return dropPopupHeight }
        // Keep the Nook viewport and its artwork margins intact below the banner.
        return expandedHeight + (tab == .nook && hasDownloadBanner ? 28 : 0)
    }
    var dropPopupWidth: CGFloat { min(max(640, minimumHeaderClearanceWidth), expandedWidth) }
    var dropPopupHeight: CGFloat { max(32, closedHeight) + 124 }

    private var hoverOpenTask: Task<Void, Never>?

    var isShowingAnyExpandedUI: Bool {
        isExpanded || isDropPopupActive
    }

    /// Leave room for both tab capsules to the left of the camera cutout.
    var minimumHeaderClearanceWidth: CGFloat {
        closedWidth + 380
    }

    func effectiveExpandedWidth(settings: SettingsStore) -> CGFloat {
        let activeTab: NotchTab = settings.enableNookTab ? selectedTab : .tray
        let natural: CGFloat
        if activeTab == .nook {
            natural = settings.naturalNookWidth
        } else {
            natural = dropPopupWidth
        }
        return min(max(natural, minimumHeaderClearanceWidth), expandedWidth)
    }

    func scheduleHoverExpand(
        delayMs: Int,
        hasTrayFiles: Bool,
        settings: SettingsStore
    ) {
        guard settings.hoverToOpen, !isExpanded, !isDropPopupActive else { return }
        if delayMs <= 0 {
            expandForAutoOpen(hasTrayFiles: hasTrayFiles, settings: settings)
            return
        }
        guard hoverOpenTask == nil else { return }
        hoverOpenTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self else { return }
            self.hoverOpenTask = nil
            if self.isHoveringNotch && !self.isExpanded && !self.isDropPopupActive {
                self.expandForAutoOpen(hasTrayFiles: hasTrayFiles, settings: settings)
            }
        }
    }

    func expandForAutoOpen(hasTrayFiles: Bool, settings: SettingsStore) {
        let targetTab: NotchTab
        if !settings.enableNookTab {
            targetTab = .tray
        } else if settings.autoOpenTrayWithFiles && hasTrayFiles {
            targetTab = .tray
        } else {
            targetTab = .nook
        }
        expand(tab: targetTab)
    }

    func updateDropTarget(_ zone: NotchDropZone, dualZone: Bool) {
        guard !isDraggingOut, zone != .none else { return }
        let target: NotchDropZone = dualZone && !isExpanded ? zone : .tray
        guard !isDraggingOver || hoveredDropZone != target else { return }
        cancelHoverExpand()
        isDraggingOver = true
        if !didPulseForDrag {
            didPulseForDrag = true
            onDragFeedback?()
        }
        if dualZone && !isExpanded {
            isHoveringDownload = false
            isDropPopupActive = true
        } else {
            revealTrayForDrop()
        }
        hoveredDropZone = target
    }

    // Leaving the target does not end a drag. AppKit can re-enter during the same gesture.
    func finishDrag() {
        didPulseForDrag = false
        closeDropPopup()
    }

    func revealTrayForDrop() {
        expand(tab: .tray, feedback: false)
    }

    func closeDropPopup() {
        isDropPopupActive = false
        isDraggingOver = false
        hoveredDropZone = .none
    }

    func cancelHoverExpand() {
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
    }

    func previewAfterSetup(tab: NotchTab) {
        expand(tab: tab)
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            self.previewTask = nil
            if !self.isHoveringNotch { self.collapseIfUnpinned() }
        }
    }

    func finishPreview() {
        previewTask?.cancel()
        previewTask = nil
    }

    func expand(tab: NotchTab? = nil, feedback: Bool = true) {
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        isDropPopupActive = false
        isHoveringDownload = false
        isHoveringLeftArtwork = false
        hoveredDropZone = .none
        if let tab {
            selectedTab = tab
        }
        if !isExpanded {
            if feedback { onExpand?() }
            isExpanded = true
        }
    }

    func collapseIfUnpinned() {
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        guard previewTask == nil, !isPinned, !isDraggingOver, !isDraggingOut else { return }
        isDropPopupActive = false
        hoveredDropZone = .none
        if isExpanded {
            isExpanded = false
        }
    }

    func collapseImmediately() {
        finishPreview()
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        isPinned = false
        closeDropPopup()
        isHoveringDownload = false
        isHoveringLeftArtwork = false
        hoveredDropZone = .none
        isExpanded = false
    }

    func toggle(hasTrayFiles: Bool, settings: SettingsStore) {
        if isExpanded {
            collapseImmediately()
        } else {
            expandForAutoOpen(hasTrayFiles: hasTrayFiles, settings: settings)
        }
    }
}
