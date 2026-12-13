import SwiftUI

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case general = "General"
    case liveActivities = "Live Activities"
    case nook = "Nook"
    case tray = "Tray"
    case appearance = "Appearance"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .liveActivities: return "waveform.path.ecg"
        case .nook: return "square.grid.2x2.fill"
        case .tray: return "tray.and.arrow.down.fill"
        case .appearance: return "paintbrush.fill"
        }
    }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .general: return language.t("General", "Основные")
        case .liveActivities: return language.t("Live Activities", "Активности")
        case .nook: return language.t("Nook", "Nook")
        case .tray: return language.t("Tray", "Лоток")
        case .appearance: return language.t("Appearance", "Вид")
        }
    }
}

struct SettingsView: View {
    @Bindable var settings: SettingsStore
    let tray: FileTrayManager
    let onOpenOnboarding: () -> Void
    var onEnableMirror: () -> Void = {}
    var onEnableCalendar: () -> Void = {}
    @State private var selectedCategory: SettingsCategory = .general
    @State private var liveSubTab: Int = 1 // 0 = General, 1 = Activity Options

    private var lang: AppLanguage { settings.language }

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()
            detailPane
        }
        .tint(settings.accentTheme.color)
        .frame(width: 600, height: 500)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Top macOS Icon Toolbar (matches reference 00:36-00:55)

    private var topToolbar: some View {
        HStack(spacing: 8) {
            ForEach(SettingsCategory.allCases) { category in
                let isSelected = selectedCategory == category
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        selectedCategory = category
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: category.icon)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(isSelected ? settings.accentTheme.color : .secondary)
                        Text(category.title(for: lang))
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                    }
                    .frame(width: 104, height: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isSelected ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.025))
    }

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch selectedCategory {
                case .general:
                    generalContent
                case .liveActivities:
                    liveActivitiesContent
                case .nook:
                    nookContent
                case .tray:
                    trayContent
                case .appearance:
                    appearanceContent
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - General

    private var generalContent: some View {
        VStack(spacing: 14) {
            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("Language", "Язык"))
                            .font(.system(size: 13, weight: .medium))
                        Text(lang.t("Interface language for NotchHub", "Язык интерфейса NotchHub"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: $settings.language) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                Divider()
                switchRow(
                    lang.t("Launch at login", "Запускать при входе"),
                    subtitle: lang.t("Start NotchHub automatically when you log in", "Автоматически запускать NotchHub при входе в систему"),
                    isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { settings.launchAtLogin = $0 }
                    )
                )
                Divider()
                switchRow(
                    lang.t("Open notch on hover", "Открывать при наведении"),
                    subtitle: lang.t("Expand automatically when cursor enters the notch", "Автоматически раскрывать панель при наведении курсора на вырез"),
                    isOn: $settings.hoverToOpen
                )
                Divider()
                switchRow(
                    lang.t("Enable Nook dashboard tab", "Включить вкладку Nook"),
                    subtitle: lang.t("Turn off to use the notch strictly as Tray + Live Activities", "Отключите, чтобы использовать вырез только как Лоток + Активности"),
                    isOn: $settings.enableNookTab
                )
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(lang.t("Haptic feedback", "Тактильный отклик"))
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Picker(lang.t("Pattern", "Режим"), selection: $settings.feedbackStyle) {
                            ForEach(FeedbackStyle.allCases, id: \.self) { style in
                                Text(style.label(lang)).tag(style)
                            }
                        }
                        .labelsHidden().frame(width: 124)
                        Button(lang.t("Test", "Проверить")) { settings.playFeedback() }
                            .disabled(settings.feedbackStyle == .off)
                    }
                    Text(lang.t("Fires when opening the notch or adjusting a timer. Keep a finger on the Force Touch trackpad.",
                                "При открытии острова и настройке таймера. Держите палец на трекпаде Force Touch."))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("Hover delay", "Задержка наведения"))
                            .font(.system(size: 13, weight: .medium))
                        Text(lang.t("Delay before expanding on hover", "Пауза перед раскрытием панели при наведении"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: $settings.hoverDelayOption) {
                        ForEach(HoverDelayOption.allCases) { option in
                            Text(option.label(for: lang)).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(lang.t("Content padding", "Внутренние отступы"))
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text("\(Int(settings.contentPadding)) pt")
                            .font(.system(size: 11.5, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $settings.contentPadding, in: 8...24, step: 1)
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(lang.t("Notch width fine-tuning", "Точная ширина выреза"))
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text("\(settings.notchWidthOffset >= 0 ? "+" : "")\(Int(settings.notchWidthOffset)) pt")
                            .font(.system(size: 11.5, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $settings.notchWidthOffset, in: -30...40, step: 1)
                }
            }

            settingsCard {
                AdjustmentStepField(title: lang.t("Volume step", "Шаг громкости"),
                                    lang: lang, step: $settings.volumeStep)
                Divider()
                AdjustmentStepField(title: lang.t("Brightness step", "Шаг яркости"),
                                    lang: lang, step: $settings.brightnessStep)
                Text(lang.t("1–100% per key press. Hold ⌥⇧ for a quarter step. Requires Accessibility access.",
                            "От 1 до 100% за нажатие клавиши. С ⌥⇧ шаг вчетверо меньше. Нужен универсальный доступ."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if Bundle.main.bundleURL.pathExtension == "app" {
                settingsCard { UpdateSettings(lang: lang) }
            }

            settingsCard { PrivacySettings(lang: lang) }

            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("Permissions & Reset", "Разрешения и сброс"))
                            .font(.system(size: 13, weight: .medium))
                        Text(lang.t("Review Accessibility or restore defaults", "Проверить универсальный доступ или сбросить настройки"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(lang.t("Permissions…", "Разрешения…")) {
                        onOpenOnboarding()
                    }
                    .controlSize(.small)

                    Button(lang.t("Reset All", "Сбросить"), role: .destructive) {
                        settings.resetAllSettings()
                        if Bundle.main.bundleURL.pathExtension == "app" {
                            AppUpdates.shared.updater.automaticallyChecksForUpdates = true
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Live Activities (with Live Notch Preview matching reference 00:52-00:55)

    private var liveActivitiesContent: some View {
        VStack(spacing: 14) {
            Picker("", selection: $liveSubTab) {
                Text(lang.t("Activities", "Активности")).tag(0)
                Text(lang.t("Effects & Preview", "Эффекты и превью")).tag(1)
            }
            .pickerStyle(.segmented)
            .frame(width: 300)
            .frame(maxWidth: .infinity)

            // Live Interactive Closed-Notch Preview
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.25, green: 0.45, blue: 0.78), Color(red: 0.75, green: 0.85, blue: 0.96)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(height: 66)

                HStack(spacing: 0) {
                    let cover = LinearGradient(
                        colors: [settings.accentTheme.color, settings.accentTheme.color.opacity(0.6)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    Group {
                        if settings.playerStyle == .vinyl {
                            VinylArtworkView(artwork: nil, track: "preview", playing: true, visible: true,
                                              progress: 0.3, accent: settings.accentTheme.color,
                                              glow: false, diameter: 26)
                        } else {
                            ZStack {
                                cover
                                Image(systemName: "music.note")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .frame(width: 20, height: 20)
                            .clipShape(RoundedRectangle(cornerRadius: CGFloat(settings.artworkCornerRadius), style: .continuous))
                            .artworkGlow(cornerRadius: CGFloat(settings.artworkCornerRadius), enabled: settings.ambientGlow) { cover }
                        }
                    }
                    .padding(.leading, 14)

                    Spacer()

                    AudioVisualizerView(
                        isPlaying: true,
                        style: settings.visualizerStyle,
                        barCount: 4,
                        color: settings.coloredEffects ? settings.accentTheme.color : .white.opacity(0.9),
                        maxHeight: 14,
                        barWidth: 2.3,
                        spacing: 2.0
                    )
                    .padding(.trailing, 14)
                }
                .frame(width: 250, height: 32)
                .background(Color.black.opacity(settings.translucentNotch ? 0.58 : 1))
                .clipShape(NotchShape(topCornerRadius: 6, bottomCornerRadius: 10))
            }

            if liveSubTab == 0 {
                settingsCard {
                    switchRow(
                        lang.t("Music & Browser Media", "Музыка и медиа в браузере"),
                        subtitle: lang.t("Artwork on left wing and animated visualizer on right wing", "Обложка слева и анимированный визуализатор справа от выреза"),
                        isOn: $settings.liveMusic
                    )
                    Divider()
                    switchRow(
                        lang.t("Song preview on artwork hover", "Название трека при наведении"),
                        subtitle: lang.t("Peek track title below the closed notch when hovering artwork", "Показывать название трека под закрытым вырезом при наведении на обложку"),
                        isOn: $settings.showSongPreviewOnHover
                    )
                    Divider()
                    switchRow(
                        lang.t("Downloads Speed & Progress", "Скорость и прогресс загрузок"),
                        subtitle: lang.t("Allow access to Downloads to see transfer speed and size.", "Разрешите доступ к папке «Загрузки», чтобы видеть скорость и объём скачивания."),
                        isOn: $settings.liveDownloads
                    )
                    Divider()
                    switchRow(
                        lang.t("Volume HUD", "Индикатор громкости"),
                        subtitle: lang.t("Show animated volume bar in notch when changing volume", "Показывать анимированную шкалу громкости в вырезе"),
                        isOn: $settings.liveVolumeHUD
                    )
                    Divider()
                    switchRow(
                        lang.t("Brightness HUD", "Индикатор яркости"),
                        subtitle: lang.t("Show animated brightness bar in notch when changing display brightness", "Показывать анимированную шкалу яркости в вырезе"),
                        isOn: $settings.liveBrightnessHUD
                    )
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lang.t("Brightness HUD trigger", "Показ индикатора яркости"))
                                .font(.system(size: 12.5, weight: .medium))
                            Text(lang.t("Ignore automatic ambient-light brightness adjustments", "Игнорировать автоматическую подстройку яркости датчиком света"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.brightnessHUDTrigger) {
                            ForEach(BrightnessHUDTrigger.allCases) { mode in
                                Text(mode.label(for: lang)).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                    }
                    .padding(.leading, 12)
                    .opacity(settings.liveBrightnessHUD ? 1 : 0.45)
                    .disabled(!settings.liveBrightnessHUD)
                    Divider()
                    switchRow(
                        lang.t("Battery & Charging", "Батарея и зарядка"),
                        subtitle: lang.t("Show charging bolt & battery % when plugging/unplugging power", "Показывать статус зарядки и % при подключении или отключении питания"),
                        isOn: $settings.liveBatteryHUD
                    )
                    Divider()
                    switchRow(
                        lang.t("Active Timer Countdown", "Активный таймер"),
                        subtitle: lang.t("Display running timer countdown on the right wing", "Отображать обратный отсчёт запущенного таймера справа от выреза"),
                        isOn: $settings.liveTimer
                    )
                    Divider()
                    switchRow(
                        lang.t("Tray Files Indicator", "Индикатор файлов в лотке"),
                        subtitle: lang.t("Show tray icon and stored file count on the notch wings", "Показывать иконку лотка и количество файлов по бокам выреза"),
                        isOn: $settings.liveTrayBadge
                    )
                }
            } else {
                settingsCard {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(lang.t("Artwork corner radius", "Скругление обложки"))
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text("\(Int(settings.artworkCornerRadius)) pt")
                                .font(.system(size: 11.5, design: .rounded))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.artworkCornerRadius, in: 0...10, step: 1)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(lang.t("Visualizer Effect", "Эффект визуализатора"))
                            .font(.system(size: 13, weight: .medium))
                        Picker("", selection: $settings.visualizerStyle) {
                            ForEach(VisualizerEffectStyle.allCases) { style in
                                Text(style.label(for: lang)).tag(style)
                            }
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                    }
                    Divider()
                    switchRow(
                        lang.t("Colored Effects", "Цветные эффекты"),
                        subtitle: lang.t("Tint the audio visualizer with the active app or accent color", "Окрашивать визуализатор в цвет активного приложения или акцента"),
                        isOn: $settings.coloredEffects
                    )
                }
            }
        }
    }

    // MARK: - Nook Widgets

    var mirrorBinding: Binding<Bool> {
        widgetBinding(\.showMirrorWidget, onEnable: onEnableMirror)
    }

    var calendarBinding: Binding<Bool> {
        widgetBinding(\.showCalendarWidget, onEnable: onEnableCalendar)
    }

    private func widgetBinding(_ key: ReferenceWritableKeyPath<SettingsStore, Bool>,
                               onEnable: @escaping () -> Void) -> Binding<Bool> {
        Binding(get: { settings[keyPath: key] }, set: { enabled in
            guard settings[keyPath: key] != enabled else { return }
            settings[keyPath: key] = enabled
            if enabled { onEnable() }
        })
    }

    private var nookContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(lang.t("The notch width automatically adapts to the widgets you enable.", "Ширина панели автоматически подстраивается под включённые виджеты."))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            settingsCard {
                switchRow(
                    lang.t("Music Player", "Музыкальный плеер"),
                    subtitle: lang.t("Album art with source badge, playback controls & scrubber", "Обложка с иконкой источника, управление воспроизведением и перемотка"),
                    isOn: $settings.showMediaWidget
                )
                Divider()
                switchRow(
                    lang.t("Inline Mirror", "Зеркало"),
                    subtitle: lang.t("Circular camera preview right inside Nook", "Круглый предпросмотр камеры прямо внутри Nook"),
                    isOn: mirrorBinding
                )
                Divider()
                switchRow(
                    lang.t("Calendar", "Календарь"),
                    subtitle: lang.t("Interactive date strip with Apple Calendar events", "Интерактивная лента дат с событиями Apple Календаря"),
                    isOn: calendarBinding
                )
                Divider()
                switchRow(
                    lang.t("Quick Notes", "Быстрые заметки"),
                    subtitle: lang.t("Multi-note scratchpad with colors & B/I/U formatting", "Блокнот для нескольких заметок с цветами и форматированием B/I/U"),
                    isOn: $settings.showNotesWidget
                )
                Divider()
                switchRow(
                    lang.t("Scroll-Wheel Timer", "Таймер с прокруткой"),
                    subtitle: lang.t("Trackpad scroll wheels, 1m/5m presets & multi-timers", "Прокрутка трекпадом, пресеты 1м/5м и несколько таймеров"),
                    isOn: $settings.showTimerWidget
                )
                Divider()
                switchRow(
                    lang.t("Tasks (To-Do)", "Задачи (To-Do)"),
                    subtitle: lang.t("Quick checklist directly inside Nook", "Быстрый список задач прямо внутри Nook"),
                    isOn: $settings.showTasksWidget
                )
                Divider()
                switchRow(
                    lang.t("Clipboard History", "История буфера обмена"),
                    subtitle: lang.t("Recent copied text snippets for 1-click re-copy", "Недавно скопированные фрагменты текста для копирования в 1 клик"),
                    isOn: $settings.showClipboardWidget
                )
                Divider()
                switchRow(
                    lang.t("macOS Shortcuts", "Команды macOS"),
                    subtitle: lang.t("Run your Apple Shortcuts with a single click", "Запускайте команды Apple Shortcuts в один клик"),
                    isOn: $settings.showShortcutsWidget
                )
            }
            .opacity(settings.enableNookTab ? 1 : 0.45)
            .disabled(!settings.enableNookTab)
        }
    }

    // MARK: - Tray

    private var trayContent: some View {
        VStack(spacing: 14) {
            settingsCard {
                switchRow(
                    lang.t("Auto-open Tray when files exist", "Открывать Лоток, если есть файлы"),
                    subtitle: lang.t("Hovering the notch opens Tray instead of Nook if files are stored", "При наведении на вырез откроется Лоток вместо Nook, если в нём есть файлы"),
                    isOn: $settings.autoOpenTrayWithFiles
                )
                Divider()
                switchRow(
                    lang.t("Dual-zone Drop Popup", "Двойная зона перетаскивания"),
                    subtitle: lang.t("Show compact Files Tray | AirDrop zones when dragging files to the notch", "Показывать компактные зоны Лоток | AirDrop при перетаскивании файлов"),
                    isOn: $settings.dualZoneDropPopup
                )
            }

            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("Stored Tray Files (\(tray.items.count))", "Файлы в лотке (\(tray.items.count))"))
                            .font(.system(size: 13, weight: .medium))
                        Text(lang.t("Drag multiple selected files out at once · ⌘A / ⌘C / ⌘V supported", "Перетаскивайте несколько файлов сразу · поддерживаются ⌘A / ⌘C / ⌘V"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(lang.t("Open Folder", "Открыть папку")) {
                        tray.openStorageFolder()
                    }
                    .controlSize(.small)

                    Button(lang.t("Clear Tray", "Очистить"), role: .destructive) {
                        tray.clearAll()
                    }
                    .controlSize(.small)
                    .disabled(tray.items.isEmpty)
                }
            }
        }
    }

    // MARK: - Appearance

    private var appearanceContent: some View {
        VStack(spacing: 14) {
            settingsCard {
                switchRow(
                    lang.t("Translucent notch background", "Полупрозрачный фон панели"),
                    subtitle: lang.t("Subtle dark frosted-glass blur instead of solid pitch black", "Тёмное матовое стекло вместо сплошного чёрного фона"),
                    isOn: $settings.translucentNotch
                )
                Divider()
                HStack {
                    Text(lang.t("Player style", "Стиль плеера"))
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Picker("", selection: $settings.playerStyle) {
                        Text(lang.t("Classic", "Классика")).tag(PlayerStyle.classic)
                        Text(lang.t("Vinyl", "Винил")).tag(PlayerStyle.vinyl)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }
                Divider()
                switchRow(
                    lang.t("Ambient Color Glow", "Фоновое свечение обложки"),
                    subtitle: lang.t("Subtle artwork glow around the active media player", "Мягкое свечение в тон обложки вокруг активного плеера"),
                    isOn: $settings.ambientGlow
                )
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("Accent Color", "Акцентный цвет"))
                            .font(.system(size: 13, weight: .medium))
                        Text(lang.t("Downloads, dates, timers and selection", "Загрузки, даты, таймеры и выделение"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        ForEach(NotchAccentTheme.allCases) { theme in
                            Button {
                                settings.accentTheme = theme
                            } label: {
                                Circle()
                                    .fill(theme.color)
                                    .frame(width: 20, height: 20)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.primary, lineWidth: settings.accentTheme == theme ? 2.5 : 0)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(theme.rawValue)
                        }
                    }
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("Animation Feel", "Стиль анимации"))
                            .font(.system(size: 13, weight: .medium))
                        Text(lang.t("Fluid matches cinematic Dynamic Island spring; Snappy opens faster", "Плавная — как в Dynamic Island; Быстрая — открывается мгновенно"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: $settings.animationStyle) {
                        ForEach(NotchAnimationStyle.allCases) { style in
                            Text(style.label(for: lang)).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
            }
        }
    }

    // MARK: - Helpers

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    private func switchRow(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}
