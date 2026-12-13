import AppKit
import SwiftUI

struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let tr = min(topCornerRadius, rect.width / 4, rect.height / 2)
        let br = min(bottomCornerRadius, rect.width / 2, rect.height / 2)

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + tr, y: rect.minY + tr),
            control: CGPoint(x: rect.minX + tr, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + tr, y: rect.maxY - br))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + tr + br, y: rect.maxY),
            control: CGPoint(x: rect.minX + tr, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - tr - br, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - tr, y: rect.maxY - br),
            control: CGPoint(x: rect.maxX - tr, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY + tr))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - tr, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

enum ClosedLiveActivity: Equatable {
    case volumeHUD(level: Float, isMuted: Bool)
    case brightnessHUD(level: Float)
    case batteryHUD(percent: Int, isCharging: Bool)
    case timer
    case music
    case trayCount
    case idle

    /// Width of EACH side wing strictly OUTSIDE the physical hardware notch cutout.
    var wingWidth: CGFloat {
        switch self {
        case .volumeHUD, .brightnessHUD: return 74
        case .batteryHUD: return 58
        case .timer: return 56
        case .music: return 46
        case .trayCount: return 46
        case .idle: return 0
        }
    }
}

struct NotchContainerView: View {
    @Bindable var state: NotchState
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

    private var activeTab: NotchTab {
        settings.enableNookTab ? state.selectedTab : .tray
    }

    private var closedActivity: ClosedLiveActivity {
        if case let .volume(level, isMuted) = systemHUD.activeHUD, settings.liveVolumeHUD {
            return .volumeHUD(level: level, isMuted: isMuted)
        }
        if case let .brightness(level) = systemHUD.activeHUD, settings.liveBrightnessHUD {
            return .brightnessHUD(level: level)
        }
        if case let .charging(percent, isCharging) = systemHUD.activeHUD, settings.liveBatteryHUD {
            return .batteryHUD(percent: percent, isCharging: isCharging)
        }
        if settings.liveMusic && media.isTrackChangePeekActive { return .music }
        if settings.liveTimer && timerManager.primaryRunningTimer != nil { return .timer }
        if settings.liveMusic && media.shouldShowInClosedNotch { return .music }
        if settings.liveTrayBadge && !tray.items.isEmpty { return .trayCount }
        return .idle
    }

    private var hasDownloadBanner: Bool {
        settings.liveDownloads && (downloads.isDownloading || downloads.recentCompletedFile != nil)
    }

    private var effectiveExpandedWidth: CGFloat {
        state.effectiveExpandedWidth(settings: settings)
    }

    private var effectiveClosedWidth: CGFloat {
        max(140, state.closedWidth + CGFloat(settings.notchWidthOffset))
    }

    private var isShowingSongHoverPreview: Bool {
        !state.isExpanded
            && !state.isDropPopupActive
            && closedActivity == .music
            && ((state.isHoveringLeftArtwork && settings.showSongPreviewOnHover)
                || media.isTrackChangePeekActive)
    }

    private var currentWidth: CGFloat {
        if state.isDropPopupActive && !state.isExpanded {
            return state.dropPopupWidth
        }
        if state.isExpanded {
            return effectiveExpandedWidth
        }
        let wing = closedActivity.wingWidth
        if wing > 0 {
            return effectiveClosedWidth + (wing + 12) * 2
        }
        return effectiveClosedWidth
    }

    private var expandedContentHeight: CGFloat {
        state.panelHeight(tab: activeTab, hasDownloadBanner: hasDownloadBanner)
    }

    private var currentHeight: CGFloat {
        if state.isDropPopupActive && !state.isExpanded {
            return state.dropPopupHeight
        }
        if state.isExpanded {
            return expandedContentHeight
        }
        return isShowingSongHoverPreview ? (state.closedHeight + 24) : state.closedHeight
    }

    private var notchShape: NotchShape {
        let open = state.isShowingAnyExpandedUI
        let trayShape = state.isDropPopupActive || activeTab == .tray
        return NotchShape(
            topCornerRadius: open ? (trayShape ? 26 : 18) : 6,
            bottomCornerRadius: open ? (trayShape ? 44 : 28) : 10
        )
    }

    private var notchSpring: Animation {
        let isSnappy = settings.animationStyle == .snappy
        if state.isShowingAnyExpandedUI {
            return isSnappy
                ? .spring(response: 0.28, dampingFraction: 0.84)
                : .spring(response: 0.42, dampingFraction: 0.78, blendDuration: 0.08)
        } else {
            return isSnappy
                ? .spring(response: 0.22, dampingFraction: 0.90)
                : .spring(response: 0.34, dampingFraction: 0.86, blendDuration: 0.08)
        }
    }

    private var vinylSize: CGFloat { min(26, state.closedHeight - 8) }

    private var musicAccentColor: Color {
        switch media.source {
        case .spotify: return .green
        case .youtube: return .red
        default: return settings.accentTheme.color
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear

            ZStack(alignment: .top) {
                if state.isDropPopupActive && !state.isExpanded {
                    dualZoneDropPopup
                        .frame(width: state.dropPopupWidth, height: state.dropPopupHeight, alignment: .top)
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
                } else {
                    // Expanded Nook / Tray with dynamic width and fluid blur + scale reveal
                    VStack(spacing: activeTab == .tray ? 7 : 4) {
                        expandedHeader
                            .frame(height: max(state.closedHeight, 32))
                            .padding(.horizontal, activeTab == .tray ? 43 : 26)

                        if activeTab == .nook {
                            VStack(spacing: 6) {
                                if hasDownloadBanner {
                                    downloadBanner
                                }
                                NookTabView(
                                    isNotchExpanded: state.isExpanded,
                                    media: media,
                                    calendar: calendar,
                                    notes: notes,
                                    timerManager: timerManager,
                                    tasks: tasks,
                                    clipboard: clipboard,
                                    shortcuts: shortcuts,
                                    settings: settings
                                )
                            }
                            .padding(.horizontal, CGFloat(settings.contentPadding) + 6)
                            .padding(.bottom, 14)
                        } else {
                            VStack(spacing: 6) {
                                if hasDownloadBanner {
                                    downloadBanner
                                }
                                TrayTabView(
                                    tray: tray,
                                    accent: settings.accentTheme.color,
                                    isDraggingOver: $state.isDraggingOver,
                                    isDraggingOut: $state.isDraggingOut,
                                    isExpanded: state.isExpanded
                                )
                            }
                            .padding(.horizontal, 43)
                            .padding(.bottom, 17)
                        }
                    }
                    .frame(width: effectiveExpandedWidth, height: expandedContentHeight, alignment: .top)
                    .scaleEffect(state.isExpanded ? 1.0 : 0.88, anchor: .top)
                    .blur(radius: state.isExpanded ? 0 : 12)
                    .opacity(state.isExpanded ? 1 : 0)
                    .allowsHitTesting(state.isExpanded)
                    .animation(
                        state.isExpanded
                            ? .spring(response: 0.42, dampingFraction: 0.82)
                            : .easeOut(duration: 0.14),
                        value: state.isExpanded
                    )

                    // Closed notch wings — strictly OUTSIDE the physical MacBook notch cutout
                    closedPillContent
                        .opacity(state.isExpanded ? 0 : 1)
                        .scaleEffect(state.isExpanded ? 0.92 : 1.0, anchor: .top)
                        .allowsHitTesting(!state.isExpanded)
                        .animation(.easeOut(duration: 0.14), value: state.isExpanded)
                }
            }
            .frame(width: currentWidth, height: currentHeight, alignment: .top)
            .background {
                if settings.translucentNotch {
                    VisualEffectNotchBackground()
                        .overlay(Color.black.opacity(0.20))
                        .allowsHitTesting(false)
                } else {
                    Color.black
                }
            }
            .clipShape(notchShape)
            .overlay(
                notchShape
                    .stroke(Color.clear, lineWidth: 0)
            )
            .shadow(
                color: .black.opacity(state.isShowingAnyExpandedUI ? 0.52 : 0.0),
                radius: state.isShowingAnyExpandedUI ? 22 : 0,
                y: state.isShowingAnyExpandedUI ? 10 : 0
            )
            .contentShape(notchShape)
            .onTapGesture {
                if !state.isExpanded && !state.isHoveringLeftArtwork {
                    state.expandForAutoOpen(hasTrayFiles: !tray.items.isEmpty, settings: settings)
                }
            }
            .animation(notchSpring, value: state.isExpanded)
            .animation(notchSpring, value: state.isDropPopupActive)
            .animation(notchSpring, value: effectiveExpandedWidth)
            .animation(.spring(response: 0.30, dampingFraction: 0.84), value: isShowingSongHoverPreview)
            .animation(.spring(response: 0.36, dampingFraction: 0.82), value: closedActivity)
            .animation(.easeInOut(duration: 0.14), value: state.hoveredDropZone)

            if hasDownloadBanner && !state.isShowingAnyExpandedUI {
                let frame = state.downloadFrame(notchWidth: currentWidth, detailed: downloads.expectedBytes != nil)
                DownloadBubble(downloads: downloads, accent: settings.accentTheme.color, expanded: state.isHoveringDownload)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.midX, y: frame.minY)
                    .animation(notchSpring, value: frame)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(notchSpring, value: hasDownloadBanner)
        .onChange(of: hasDownloadBanner) { _, visible in
            if !visible { state.isHoveringDownload = false }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Closed Live Activities (3-zone layout: Left Wing | Physical Notch Spacer | Right Wing)

    @ViewBuilder
    private var closedPillContent: some View {
        let wing = closedActivity.wingWidth
        if wing > 0 {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    leftWingView
                        .frame(width: wing, height: state.closedHeight, alignment: .leading)
                        .padding(.leading, 12)

                    // Exact clearance for the physical MacBook hardware notch
                    Spacer()
                        .frame(width: effectiveClosedWidth)

                    rightWingView
                        .frame(width: wing, height: state.closedHeight, alignment: .trailing)
                        .padding(.trailing, 12)
                }
                .frame(height: state.closedHeight)

                if isShowingSongHoverPreview {
                    HStack(spacing: 4) {
                        Text(media.title)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if !media.artist.isEmpty && media.artist != media.title && media.artist != media.activeAppName {
                            Text("— \(media.artist)")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.5))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(width: effectiveClosedWidth + (wing + 12) * 2, height: 22)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        } else {
            Color.clear.frame(height: state.closedHeight)
        }
    }

    @ViewBuilder
    private var leftWingView: some View {
        switch closedActivity {
        case let .volumeHUD(level, isMuted):
            HStack(spacing: 4) {
                Image(systemName: volumeSymbol(level: level, isMuted: isMuted))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isMuted ? .red : .white)
                Text(isMuted ? "Muted" : "\(Int(round(level * 100)))%")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .monospacedDigit()
            }

        case let .brightnessHUD(level):
            HStack(spacing: 4) {
                Image(systemName: level < 0.35 ? "sun.min.fill" : "sun.max.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.yellow)
                Text("\(Int(round(level * 100)))%")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .monospacedDigit()
            }

        case let .batteryHUD(_, isCharging):
            HStack(spacing: 4) {
                Image(systemName: isCharging ? "bolt.fill" : "battery.50")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isCharging ? .green : .white)
                Text(isCharging ? "Power" : "Battery")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isCharging ? .green : .white.opacity(0.8))
            }

        case .timer:
            Image(systemName: "timer")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(settings.accentTheme.color)

        case .music:
            Button {
                media.togglePlayPause()
            } label: {
                ZStack {
                    if settings.playerStyle == .vinyl {
                        VinylArtworkView(artwork: media.artwork, track: media.vinylTrack, skip: media.vinylSkip,
                                          playing: media.isPlaying, visible: !state.isExpanded,
                                          progress: media.progress, accent: musicAccentColor,
                                          glow: settings.ambientGlow, diameter: vinylSize)
                    } else {
                        CoinFlipArtworkView(
                            artwork: media.artwork,
                            trackChangeToken: media.artworkFlipToken,
                            isYouTube: media.source == .youtube,
                            accentColor: musicAccentColor,
                            cornerRadius: CGFloat(settings.artworkCornerRadius),
                            glowEnabled: settings.ambientGlow && media.isPlaying && !state.isExpanded
                        )
                    }

                    if state.isHoveringLeftArtwork {
                        Color.black.opacity(0.6)
                            .clipShape(RoundedRectangle(cornerRadius: CGFloat(settings.artworkCornerRadius), style: .continuous))
                        Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                    } else if !media.isPlaying {
                        Color.black.opacity(0.32)
                            .clipShape(RoundedRectangle(cornerRadius: CGFloat(settings.artworkCornerRadius), style: .continuous))
                        Image(systemName: "play.fill")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                .frame(width: settings.playerStyle == .vinyl ? vinylSize * 90 / 74 : 20,
                       height: settings.playerStyle == .vinyl ? vinylSize : 20)
                .scaleEffect(state.isHoveringLeftArtwork && settings.playerStyle != .vinyl ? 1.1 : 1.0)
                .animation(.easeOut(duration: 0.14), value: state.isHoveringLeftArtwork)
            }
            .buttonStyle(.plain)
            .help(media.isPlaying ? "Click to pause" : "Click to resume")

        case .trayCount:
            Image(systemName: "tray.full.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))

        case .idle:
            EmptyView()
        }
    }

    @ViewBuilder
    private var rightWingView: some View {
        switch closedActivity {
        case let .volumeHUD(level, isMuted):
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(height: 5)
                    Capsule()
                        .fill(isMuted ? Color.red : Color.white)
                        .frame(width: isMuted ? 0 : max(4, geo.size.width * CGFloat(level)), height: 5)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(width: 62, height: 12)

        case let .brightnessHUD(level):
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(height: 5)
                    Capsule()
                        .fill(Color.yellow)
                        .frame(width: max(4, geo.size.width * CGFloat(level)), height: 5)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(width: 62, height: 12)

        case let .batteryHUD(percent, isCharging):
            HStack(spacing: 3) {
                Text("\(percent)%")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(isCharging ? .green : .white)
                    .monospacedDigit()
                Image(systemName: isCharging ? "battery.100.bolt" : "battery.75")
                    .font(.system(size: 11))
                    .foregroundStyle(isCharging ? .green : .white.opacity(0.85))
            }

        case .timer:
            if let active = timerManager.primaryRunningTimer {
                Text(active.formattedRemaining)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(active.isPaused ? .white.opacity(0.55) : settings.accentTheme.color)
                    .monospacedDigit()
            }

        case .music:
            AudioVisualizerView(
                isPlaying: media.isPlaying,
                style: settings.visualizerStyle,
                barCount: 4,
                color: settings.coloredEffects ? musicAccentColor : .white.opacity(0.85),
                maxHeight: 13,
                barWidth: 2.2,
                spacing: 2.0
            )

        case .trayCount:
            HStack(spacing: 4) {
                Text("\(tray.items.count)")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.85))
            }

        case .idle:
            EmptyView()
        }
    }

    private func volumeSymbol(level: Float, isMuted: Bool) -> String {
        if isMuted || level <= 0.01 { return "speaker.slash.fill" }
        if level < 0.35 { return "speaker.wave.1.fill" }
        if level < 0.7 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    // MARK: - Dual-Zone Drop Popup (1:1 reference style: 50/50 Files Tray | AirDrop)

    private var dualZoneDropPopup: some View {
        let airDrop = state.hoveredDropZone == .airdrop
        let trayTarget = state.hoveredDropZone == .tray
        let accent = settings.accentTheme.color
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 9) {
                Image(systemName: trayTarget ? "tray.and.arrow.down.fill" : "tray.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(trayTarget ? accent : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                Text("Files Tray")
            }
            .foregroundStyle(trayTarget ? .white : settings.translucentNotch ? Color.white.opacity(0.85) : Color(white: 0.51))
            .padding(.leading, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(TrayOutline(accent: accent, targeted: trayTarget))

            VStack(alignment: .leading, spacing: 9) {
                AirDropIconView(color: Color(red: 0.10, green: 0.50, blue: 1))
                    .frame(width: 23, height: 23)
                Text("AirDrop")
                    .foregroundStyle(airDrop ? .white : Color(red: 0.65, green: 0.71, blue: 0.80))
            }
            .padding(.leading, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(airDrop ? Color(red: 0.06, green: 0.21, blue: 0.40)
                              : Color(red: 0.035, green: 0.13, blue: 0.25)))
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.top, max(state.closedHeight, 32) + 7)
        .padding(.horizontal, 43)
        .padding(.bottom, 17)
    }

    private var expandedHeader: some View {
        HStack(spacing: 2) {
            if settings.enableNookTab { headerTabButton(.nook) }
            headerTabButton(.tray)
            Spacer(minLength: 8)
            if activeTab == .tray {
                // Reserve the camera cutout, outer inset, settings and optional pin.
                let wing = (effectiveExpandedWidth - state.closedWidth) / 2
                TrayHeaderActions(tray: tray, accent: settings.accentTheme.color)
                    .frame(width: max(0, wing - 43 - 30 - 6 - (state.isPinned ? 24 : 0)), alignment: .trailing)
            }
            if activeTab == .nook || state.isPinned {
                Button { state.isPinned.toggle() } label: {
                    Image(systemName: state.isPinned ? "lock.fill" : "lock.open")
                        .foregroundStyle(state.isPinned ? .yellow : .white.opacity(0.5))
                }
                .help(state.isPinned ? "Unlock notch" : "Lock notch open")
            }
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 28, height: 26)
            }
            .help("Settings (⌘,)")
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .contextMenu {
            Button(state.isPinned ? "Unlock notch" : "Lock notch open") { state.isPinned.toggle() }
            if !tray.items.isEmpty {
                Button("Clear Tray", role: .destructive) { tray.clearAll() }
            }
        }
    }

    private func headerTabButton(_ tab: NotchTab) -> some View {
        Button {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                state.selectedTab = tab
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: tab.icon)
                Text(tab.rawValue)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(activeTab == tab ? Color(white: 0.13) : Color.clear))
            .contentShape(Capsule())
        }
    }

    // MARK: - Download Live Activity Banner

    @ViewBuilder
    private var downloadBanner: some View {
        if let dl = downloads.primaryDownload {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(settings.accentTheme.color)
                    .symbolEffect(.pulse, isActive: true)
                Text(downloads.activeDownloads.count == 1 ? dl.displayName : "\(downloads.activeDownloads.count) downloads")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text("\(downloads.sizeText) · \(downloads.speedText)")
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(settings.accentTheme.color)
                    .monospacedDigit()
                Button {
                    downloads.revealActiveDownloads()
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(settings.accentTheme.color.opacity(0.12))
            )
        } else if let completed = downloads.recentCompletedFile {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.green)
                Text(completed.lastPathComponent)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    tray.addFiles([completed])
                    state.selectedTab = .tray
                } label: {
                    Text("To Tray")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.green.opacity(0.65)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.green.opacity(0.12))
            )
        }
    }
}

private struct DownloadBubble: View {
    let downloads: DownloadMonitor
    let accent: Color
    let expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = downloads.isDownloading
        let tint: Color = active ? accent : .green
        let speed = downloads.speedText
        let size = downloads.sizeText
        let count = downloads.activeDownloads.count
        Button {
            if active {
                downloads.revealActiveDownloads()
            } else if let file = downloads.recentCompletedFile {
                downloads.revealInFinder(file)
            }
        } label: {
            HStack(spacing: 5) {
                ZStack {
                    Circle().stroke(tint.opacity(0.23), lineWidth: 1.6)
                    if let estimate = downloads.estimate, active {
                        Circle().trim(from: 0, to: estimate.fraction)
                            .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : .linear(duration: 0.35), value: estimate.fraction)
                    } else if active {
                        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion)) { tick in
                            let phase = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4)
                            Circle().trim(from: 0, to: 0.68)
                                .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                                .rotationEffect(.degrees(reduceMotion ? -90 : phase / 1.4 * 360))
                        }
                    }
                    Image(systemName: active ? "arrow.down" : "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(tint)
                }
                .aspectRatio(1, contentMode: .fit)
                .padding(4)
                if expanded {
                    if active {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(speed).foregroundStyle(tint)
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                            Text(count > 1 ? "\(count) files · \(size)" : size)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        .monospacedDigit()
                        .minimumScaleFactor(0.75)
                    } else {
                        Text(downloads.recentCompletedFile?.lastPathComponent ?? "Done")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
            }
            .lineLimit(1)
            .padding(.trailing, expanded ? 8 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.black, in: Capsule())
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(active ? "Downloads, \(speed)" : "Download complete")
        .accessibilityHint("Show in Finder")
    }
}

struct CoinFlipArtworkView: View {
    let artwork: NSImage?
    let trackChangeToken: Int
    let isYouTube: Bool
    let accentColor: Color
    let cornerRadius: CGFloat

    let glowEnabled: Bool

    @State private var settledToken: Int?
    @State private var frontArtwork: NSImage?
    @State private var backArtwork: NSImage?
    @State private var showingFront: Bool = true
    @State private var flipDegrees: Double = 0

    var body: some View {
        CoinFlipSurface(
            angle: flipDegrees,
            cornerRadius: cornerRadius,
            front: { faceView(image: frontArtwork) },
            back: { faceView(image: backArtwork) }
        )
        .artworkGlow(artwork, cornerRadius: cornerRadius, enabled: glowEnabled,
                     settled: settledToken == trackChangeToken)
        .onAppear {
            settledToken = trackChangeToken
            frontArtwork = artwork
            backArtwork = artwork
        }
        .onChange(of: Face(image: artwork, token: trackChangeToken)) { previous, next in
            if previous.token != next.token, next.image != nil {
                flip(to: next.image)
            } else {
                if next.image == nil { settledToken = next.token }
                if showingFront { frontArtwork = next.image } else { backArtwork = next.image }
            }
        }
    }

    private struct Face: Equatable {
        let image: NSImage?
        let token: Int
    }

    private func flip(to image: NSImage?) {
        if showingFront { backArtwork = image } else { frontArtwork = image }
        showingFront.toggle()
        let destination = flipDegrees - 180
        let token = trackChangeToken
        withAnimation(.timingCurve(0.3, 0, 0.2, 1, duration: 0.46), completionCriteria: .logicallyComplete) {
            flipDegrees = destination
        } completion: {
            // A previous animation can finish while another track is already turning.
            guard flipDegrees == destination else { return }
            settledToken = token
        }
    }

    @ViewBuilder
    private func faceView(image: NSImage?) -> some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if isYouTube {
                LinearGradient(
                    colors: [Color.red, Color.red.opacity(0.7)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
            } else {
                LinearGradient(
                    colors: [accentColor, accentColor.opacity(0.55)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "music.note")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

private struct CoinFlipSurface<Front: View, Back: View>: View, @MainActor Animatable {
    var angle: Double
    let cornerRadius: CGFloat
    @ViewBuilder let front: () -> Front
    @ViewBuilder let back: () -> Back

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let turns = (angle / 180).rounded()
        let visibleAngle = angle - turns * 180
        ZStack {
            if Int(turns).isMultiple(of: 2) { front() } else { back() }
        }
        .rotation3DEffect(.degrees(visibleAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
        .drawingGroup()
    }
}

private struct AirDropIconView: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2 + 1)
            let maxRadius = min(size.width, size.height) * 0.48
            let lineWidth: CGFloat = 1.05
            let ringFractions: [CGFloat] = [1.0, 0.74, 0.48, 0.24]

            for fraction in ringFractions {
                let r = maxRadius * fraction
                var arc = Path()
                arc.addArc(
                    center: center,
                    radius: r,
                    startAngle: .degrees(130),
                    endAngle: .degrees(410),
                    clockwise: false
                )
                context.stroke(
                    arc,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
            }

            let dotRect = CGRect(x: center.x - 0.95, y: center.y - 0.95, width: 1.9, height: 1.9)
            context.fill(Path(ellipseIn: dotRect), with: .color(color))
        }
    }
}

private struct VisualEffectNotchBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
