import AppKit
import SwiftUI

struct NookTabView: View {
    @GestureState private var scrubFraction: Double?
    let isNotchExpanded: Bool
    let media: MediaController
    let calendar: CalendarManager
    let notes: NotesManager
    let timerManager: TimerManager
    let tasks: TasksManager
    let clipboard: ClipboardManager
    let shortcuts: ShortcutsManager
    let settings: SettingsStore

    private var accentColor: Color {
        settings.accentTheme.color
    }

    private var hasAnyWidget: Bool {
        settings.showMediaWidget || settings.showMirrorWidget || settings.showCalendarWidget
            || settings.showNotesWidget || settings.showTimerWidget || settings.showTasksWidget
            || settings.showClipboardWidget || settings.showShortcutsWidget
    }

    var body: some View {
        if hasAnyWidget {
            GeometryReader { geo in
                let widgets = HStack(alignment: .center, spacing: 20) {
                    if settings.showMediaWidget {
                        musicWidget
                    }
                    if settings.showMirrorWidget {
                        InlineMirrorCircleWidget(isNotchExpanded: isNotchExpanded)
                    }
                    if settings.showCalendarWidget {
                        calendarWidget
                    }
                    if settings.showNotesWidget {
                        NotesWidgetView(notes: notes, accentColor: accentColor)
                    }
                    if settings.showTimerWidget {
                        TimerWidgetView(
                            timerManager: timerManager,
                            accentColor: accentColor,
                            onStepFeedback: settings.playFeedback
                        )
                    }
                    if settings.showTasksWidget {
                        TasksWidgetView(tasks: tasks, accentColor: accentColor)
                    }
                    if settings.showClipboardWidget {
                        ClipboardWidgetView(clipboard: clipboard, accentColor: accentColor)
                    }
                    if settings.showShortcutsWidget {
                        ShortcutsWidgetView(shortcuts: shortcuts, accentColor: accentColor)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)

                ViewThatFits(in: .horizontal) {
                    widgets.fixedSize(horizontal: true, vertical: false)
                    ScrollView(.horizontal, showsIndicators: false) {
                        widgets.frame(minHeight: geo.size.height)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 18))
                    .foregroundStyle(.white.opacity(0.45))
                Text("Enable Nook widgets in Settings (⌘,)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - 1. Music Widget

    private var previewFraction: Double? { scrubFraction ?? media.pendingSeekFraction }

    private var musicWidget: some View {
        let glowColor: Color = switch media.source {
        case .spotify: .green
        case .youtube: .red
        default: accentColor
        }

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 11) {
                Button {
                    media.openPlayerApp()
                } label: {
                    Group {
                        if settings.playerStyle == .vinyl {
                            VinylArtworkView(artwork: media.artwork, track: media.vinylTrack, skip: media.vinylSkip,
                                              playing: media.isPlaying, visible: isNotchExpanded,
                                              progress: media.progress, accent: glowColor,
                                              glow: settings.ambientGlow, diameter: 72)
                        } else if media.waitsForCover, let art = media.artwork {
                            CoinFlipArtworkView(artwork: art, trackChangeToken: media.artworkFlipToken,
                                                isYouTube: false, accentColor: glowColor, cornerRadius: 13,
                                                glowEnabled: settings.ambientGlow && media.isPlaying && isNotchExpanded)
                        } else {
                            ZStack {
                                if let art = media.artwork {
                                    Image(nsImage: art)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                } else if media.source == .youtube {
                                    LinearGradient(
                                        colors: [Color.red, Color.red.opacity(0.68)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    Image(systemName: "play.rectangle.fill")
                                        .font(.system(size: 24, weight: .medium))
                                        .foregroundStyle(.white)
                                } else {
                                    LinearGradient(
                                        colors: [glowColor.opacity(0.85), Color(white: 0.14)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    Image(systemName: "music.note")
                                        .font(.system(size: 22, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.9))
                                }
                            }
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .artworkGlow(media.artwork, cornerRadius: 13,
                                         enabled: settings.ambientGlow && media.isPlaying && isNotchExpanded)
                        }
                    }
                    .frame(width: settings.playerStyle == .vinyl ? 88 : 64,
                           height: settings.playerStyle == .vinyl ? 74 : 64)
                    .overlay(alignment: .bottomTrailing) {
                        if media.source != .none {
                            mediaSourceBadge
                                .offset(x: 4, y: 4)
                        }
                    }
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    Text(media.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(media.artist.isEmpty ? media.album : media.artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)

                    HStack(spacing: 14) {
                        Button { media.previousTrack() } label: {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        .buttonStyle(.plain)

                        Button { media.togglePlayPause() } label: {
                            Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)

                        Button { media.nextTrack() } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 3)
                }

                Spacer(minLength: 0)
            }

            VStack(spacing: 1) {
                GeometryReader { geo in
                    let trackWidth = max(geo.size.width, 1)
                    let filledWidth = trackWidth * (previewFraction ?? media.progress)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.22))
                            .frame(height: 3.5)
                        Capsule()
                            .fill(Color.white)
                            .frame(width: max(4, filledWidth), height: 3.5)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 11, height: 11)
                            .shadow(color: .black.opacity(0.45), radius: 2)
                            .offset(x: max(0, min(trackWidth - 11, filledWidth - 5.5)))
                    }
                    .frame(width: trackWidth, height: 18)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0)
                            .updating($scrubFraction) { value, fraction, _ in
                                guard media.duration > 0 else { return }
                                fraction = min(1, max(0, value.location.x / trackWidth))
                            }
                            .onEnded { value in
                                media.seek(toFraction: value.location.x / trackWidth)
                            }
                    )
                }
                .frame(height: 18)

                HStack {
                    Text(MediaController.formatTime(previewFraction.map { $0 * media.duration } ?? media.position))
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.4))
                        .monospacedDigit()
                    Spacer()
                    Text(MediaController.formatTime(media.duration))
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.4))
                        .monospacedDigit()
                }
            }
        }
        .frame(width: 214, height: 118)
    }

    private var mediaSourceBadge: some View {
        let (icon, bgColor): (String, Color) = switch media.source {
        case .music: ("music.note", Color(red: 0.98, green: 0.22, blue: 0.36))
        case .spotify: ("waveform", Color(red: 0.11, green: 0.73, blue: 0.33))
        case .youtube: ("play.fill", Color.red)
        case .browser: ("globe", Color.blue)
        case .otherApp:
            media.activeBundleID.localizedCaseInsensitiveContains("yandex")
                ? ("sparkle", Color(red: 0.98, green: 0.80, blue: 0.12))
                : ("speaker.wave.2.fill", settings.accentTheme.color)
        case .none: ("music.note", settings.accentTheme.color)
        }

        return ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(bgColor)
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(bgColor == Color(red: 0.98, green: 0.80, blue: 0.12) ? .black : .white)
        }
        .frame(width: 18, height: 18)
        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
    }

    // MARK: - 3. Calendar Widget

    private var calendarWidget: some View {
        VStack(alignment: .center, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text(calendar.monthShort)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(calendar.days) { day in
                            let isSelected = Calendar.current.isDate(day.date, inSameDayAs: calendar.selectedDate)
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    calendar.selectDay(day)
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Text(day.weekdayShort)
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundStyle(
                                            day.isToday
                                                ? accentColor
                                                : (isSelected ? .white.opacity(0.9) : .white.opacity(0.32))
                                        )
                                    Text(String(format: "%02d", day.dayNumber))
                                        .font(.system(size: (isSelected || day.isToday) ? 14 : 12.5, weight: (isSelected || day.isToday) ? .bold : .medium, design: .rounded))
                                        .foregroundStyle(
                                            day.isToday
                                                ? accentColor
                                                : (isSelected ? .white : .white.opacity(0.45))
                                        )
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.08),
                            .init(color: .black, location: 0.88),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            }

            if !calendar.hasCalendarAccess {
                VStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.38))
                    Text("Check Calendar access in Settings")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if calendar.eventsForSelectedDay.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.38))
                    Text(calendar.isSelectedToday ? "Nothing for today" : "No events")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(calendar.eventsForSelectedDay) { ev in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(accentColor)
                                .frame(width: 3, height: 14)
                            Text(ev.title)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(ev.timeRange)
                                .font(.system(size: 9.5, design: .rounded))
                                .foregroundStyle(.white.opacity(0.45))
                                .monospacedDigit()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(width: 214, height: 118)
    }
}

// MARK: - 4. Quick Notes Widget

private struct NotesWidgetView: View {
    @Bindable var notes: NotesManager
    let accentColor: Color

    var body: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    if notes.currentNote.text.isEmpty {
                        Text("Notes for me.")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.32))
                            .padding(.top, 2)
                            .padding(.leading, 4)
                    }
                    TextEditor(
                        text: Binding(
                            get: { notes.currentNote.text },
                            set: { newText in
                                var n = notes.currentNote
                                n.text = newText
                                notes.currentNote = n
                            }
                        )
                    )
                    .font(.system(size: 12, weight: notes.currentNote.isBold ? .bold : .regular))
                    .italic(notes.currentNote.isItalic)
                    .underline(notes.currentNote.isUnderlined)
                    .foregroundStyle(.white.opacity(0.92))
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 11) {
                    Button {
                        notes.cycleColor()
                    } label: {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(notes.currentNote.colorTag.color)
                            .frame(width: 12, height: 12)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button { notes.toggleBold() } label: {
                        Text("B")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(notes.currentNote.isBold ? .white : .white.opacity(0.4))
                    }
                    .buttonStyle(.plain)

                    Button { notes.toggleItalic() } label: {
                        Text("I")
                            .font(.system(size: 11, weight: .medium))
                            .italic()
                            .foregroundStyle(notes.currentNote.isItalic ? .white : .white.opacity(0.4))
                    }
                    .buttonStyle(.plain)

                    Button { notes.toggleUnderline() } label: {
                        Text("U")
                            .font(.system(size: 11, weight: .medium))
                            .underline()
                            .foregroundStyle(notes.currentNote.isUnderlined ? .white : .white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(white: 0.10))
            )

            VStack(spacing: 5) {
                Button { notes.previousNote() } label: {
                    Image(systemName: "diamond.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(notes.currentIndex == 0 ? accentColor : accentColor.opacity(0.45))
                        .frame(width: 24, height: 34)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(white: 0.11)))
                }
                .buttonStyle(.plain)

                Button { notes.nextNote() } label: {
                    Image(systemName: "triangle.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(notes.currentIndex == 1 ? accentColor : accentColor.opacity(0.45))
                        .frame(width: 24, height: 34)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(white: 0.11)))
                }
                .buttonStyle(.plain)

                Button { notes.cycleColor() } label: {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(notes.currentNote.colorTag.color)
                        .frame(width: 24, height: 34)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(white: 0.11)))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 226, height: 118)
    }
}

// MARK: - 5. Scroll-Wheel Timer Widget

private struct TimerWidgetView: View {
    @Bindable var timerManager: TimerManager
    let accentColor: Color
    let onStepFeedback: () -> Void

    var body: some View {
        Group {
            if timerManager.shouldShowPicker {
                pickerView
            } else {
                runningTimersView
            }
        }
        .frame(width: 226, height: 118)
    }

    private var pickerView: some View {
        HStack(spacing: 8) {
            ZStack {
                Capsule()
                    .fill(Color(white: 0.12))
                    .frame(height: 34)

                HStack(spacing: 4) {
                    ScrollWheelDigitColumn(
                        value: timerManager.pickerHours,
                        maxValue: 24,
                        suffix: "h",
                        accentColor: accentColor
                    ) { delta in
                        timerManager.adjustHours(by: delta)
                        onStepFeedback()
                    }

                    Text(":")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white.opacity(0.35))

                    ScrollWheelDigitColumn(
                        value: timerManager.pickerMinutes,
                        maxValue: 60,
                        suffix: "m",
                        accentColor: accentColor
                    ) { delta in
                        timerManager.adjustMinutes(by: delta)
                        onStepFeedback()
                    }

                    Text(":")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white.opacity(0.35))

                    ScrollWheelDigitColumn(
                        value: timerManager.pickerSeconds,
                        maxValue: 60,
                        suffix: "s",
                        accentColor: accentColor
                    ) { delta in
                        timerManager.adjustSeconds(by: delta)
                        onStepFeedback()
                    }
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.22),
                            .init(color: .black, location: 0.78),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay(alignment: .topLeading) {
                if timerManager.hasActiveTimers {
                    Button {
                        timerManager.isAddingTimer = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Color(white: 0.14)))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: 6) {
                Button { timerManager.startPreset(minutes: 1) } label: {
                    Text("1m")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 28, height: 24)
                        .background(Circle().fill(Color(white: 0.14)))
                }
                .buttonStyle(.plain)

                Button { timerManager.startPreset(minutes: 5) } label: {
                    Text("5m")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 28, height: 24)
                        .background(Circle().fill(Color(white: 0.14)))
                }
                .buttonStyle(.plain)

                Button { timerManager.startPickedTimer() } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(accentColor))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var runningTimersView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                    timerManager.isAddingTimer = true
                }
            } label: {
                Label("Add Timer", systemImage: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color(white: 0.14)))
            }
            .buttonStyle(.plain)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(timerManager.timers) { item in
                        HStack(spacing: 8) {
                            Image(systemName: "clock")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.65))
                            Text(item.formattedRemaining)
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .monospacedDigit()
                            Spacer()
                            Button {
                                timerManager.togglePause(item)
                            } label: {
                                Image(systemName: item.isPaused ? "play.fill" : "pause.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                            Button {
                                timerManager.remove(item)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color(white: 0.11))
                        )
                    }
                }
            }
        }
    }
}

private struct ScrollWheelDigitColumn: View {
    let value: Int
    let maxValue: Int
    let suffix: String
    let accentColor: Color
    let onStep: (Int) -> Void

    private var prevValue: Int { (value - 1 + maxValue) % maxValue }
    private var nextValue: Int { (value + 1) % maxValue }

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                Button { onStep(-1) } label: {
                    Text(String(format: "%02d%@", prevValue, suffix))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.32))
                        .monospacedDigit()
                }
                .buttonStyle(.plain)

                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(String(format: "%02d", value))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(accentColor)
                        .monospacedDigit()
                    Text(suffix)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(accentColor.opacity(0.75))
                }

                Button { onStep(1) } label: {
                    Text(String(format: "%02d%@", nextValue, suffix))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.32))
                        .monospacedDigit()
                }
                .buttonStyle(.plain)
            }

            ScrollWheelCatcher(onStep: onStep)
        }
        .frame(width: 46, height: 102)
    }
}

private struct ScrollWheelCatcher: NSViewRepresentable {
    let onStep: (Int) -> Void

    func makeNSView(context: Context) -> ScrollWheelNSView {
        let view = ScrollWheelNSView()
        view.onStep = onStep
        return view
    }

    func updateNSView(_ nsView: ScrollWheelNSView, context: Context) {
        nsView.onStep = onStep
    }
}

private final class ScrollWheelNSView: NSView {
    var onStep: ((Int) -> Void)?
    private var accumulator: CGFloat = 0

    override func scrollWheel(with event: NSEvent) {
        let dy = event.scrollingDeltaY
        guard abs(dy) > 0.1 else { return }
        accumulator += dy
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 14 : 1
        if accumulator >= threshold {
            accumulator = 0
            onStep?(-1)
        } else if accumulator <= -threshold {
            accumulator = 0
            onStep?(1)
        }
    }
}

// MARK: - 6. Quick Tasks Widget

private struct TasksWidgetView: View {
    @Bindable var tasks: TasksManager
    let accentColor: Color
    @State private var draftTitle: String = ""

    var body: some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 1, height: 96)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.45))
                    TextField("New task...", text: $draftTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                        .onSubmit {
                            tasks.addTask(draftTitle)
                            draftTitle = ""
                        }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(white: 0.11))
                )

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(tasks.tasks) { task in
                            HStack(spacing: 7) {
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        tasks.toggle(task)
                                    }
                                } label: {
                                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 13))
                                        .foregroundStyle(task.isCompleted ? accentColor : .white.opacity(0.5))
                                }
                                .buttonStyle(.plain)

                                Text(task.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(task.isCompleted ? .white.opacity(0.35) : .white.opacity(0.9))
                                    .strikethrough(task.isCompleted)
                                    .lineLimit(1)

                                Spacer(minLength: 2)

                                Button {
                                    tasks.remove(task)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.3))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 2)
                        }
                    }
                }
            }
        }
        .frame(width: 196, height: 118)
    }
}

// MARK: - 7. Clipboard History Widget

private struct ClipboardWidgetView: View {
    let clipboard: ClipboardManager
    let accentColor: Color

    var body: some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 1, height: 96)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Clipboard", systemImage: "doc.on.clipboard")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    if !clipboard.entries.isEmpty {
                        Button("Clear") {
                            clipboard.clear()
                        }
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                        .buttonStyle(.plain)
                    }
                }

                if clipboard.entries.isEmpty {
                    Text("Copy text to see history")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.38))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(clipboard.entries.prefix(6)) { entry in
                                let copied = clipboard.lastCopiedID == entry.id
                                Button {
                                    clipboard.copyEntry(entry)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(entry.text.replacingOccurrences(of: "\n", with: " "))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(copied ? .white : .white.opacity(0.8))
                                            .lineLimit(1)
                                        Spacer(minLength: 2)
                                        if copied {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.green)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(copied ? accentColor.opacity(0.28) : Color(white: 0.11))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 204, height: 118)
    }
}

// MARK: - 8. macOS Shortcuts Widget

private struct ShortcutsWidgetView: View {
    let shortcuts: ShortcutsManager
    let accentColor: Color

    var body: some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 1, height: 96)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Shortcuts", systemImage: "square.stack.3d.up.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Button {
                        shortcuts.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }

                if shortcuts.shortcuts.isEmpty {
                    Text("No Apple Shortcuts found")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.38))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(shortcuts.shortcuts, id: \.self) { name in
                                let isRunning = shortcuts.runningName == name
                                Button {
                                    shortcuts.runShortcut(name)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: isRunning ? "hourglass" : "play.fill")
                                            .font(.system(size: 9))
                                            .foregroundStyle(accentColor)
                                        Text(name)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.85))
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(Color(white: 0.11))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 194, height: 118)
    }
}
