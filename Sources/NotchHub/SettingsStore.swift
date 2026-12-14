import Foundation
import Observation
import Security
import ServiceManagement
import SwiftUI

enum NotchAccentTheme: String, CaseIterable, Identifiable {
    case blue = "Blue"
    case indigo = "Indigo"
    case purple = "Purple"
    case pink = "Pink"
    case mint = "Mint"
    case amber = "Amber"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .blue: return .blue
        case .indigo: return .indigo
        case .purple: return .purple
        case .pink: return .pink
        case .mint: return .mint
        case .amber: return .orange
        }
    }
}

enum HoverDelayOption: Int, CaseIterable, Identifiable {
    case instant = 0
    case fast = 80
    case medium = 160

    var id: Int { rawValue }

    var label: String {
        label(for: .english)
    }

    func label(for language: AppLanguage) -> String {
        switch self {
        case .instant: return language.t("Instant", "Сразу")
        case .fast: return language.t("80 ms", "80 мс")
        case .medium: return language.t("160 ms", "160 мс")
        }
    }
}

enum PlayerStyle: String { case classic, vinyl }

enum NotchAnimationStyle: String, CaseIterable, Identifiable {
    case fluid = "Fluid"
    case snappy = "Snappy"

    var id: String { rawValue }

    func label(for language: AppLanguage) -> String {
        switch self {
        case .fluid: return language.t("Fluid", "Плавная")
        case .snappy: return language.t("Snappy", "Быстрая")
        }
    }
}

enum VisualizerEffectStyle: String, CaseIterable, Identifiable {
    case spectrograph = "Audio Spectrograph"
    case wave = "Wave"
    case bars = "Bars"
    case vibratingCircle = "Vibrating Circle"

    var id: String { rawValue }

    func label(for language: AppLanguage) -> String {
        switch self {
        case .spectrograph: return language.t("Audio Spectrograph", "Аудиоспектрограф")
        case .wave: return language.t("Wave", "Волна")
        case .bars: return language.t("Bars", "Полосы")
        case .vibratingCircle: return language.t("Vibrating Circle", "Пульсирующий круг")
        }
    }
}

enum BrightnessHUDTrigger: String, CaseIterable, Identifiable, Sendable {
    case manualOnly = "manual"
    case allChanges = "all"

    var id: String { rawValue }

    func label(for language: AppLanguage) -> String {
        switch self {
        case .manualOnly: return language.t("Manual only", "Только ручное")
        case .allChanges: return language.t("All changes", "Любое")
        }
    }
}

@MainActor
@Observable
final class SettingsStore {
    private let defaults: UserDefaults

    // General / Behavior
    var languageRaw: String {
        didSet {
            defaults.set(languageRaw, forKey: "nh.language")
            onLanguageChanged?(language)
        }
    }
    var onLanguageChanged: ((AppLanguage) -> Void)?

    var hoverToOpen: Bool {
        didSet { defaults.set(hoverToOpen, forKey: "nh.hoverToOpen") }
    }
    var autoOpenTrayWithFiles: Bool {
        didSet { defaults.set(autoOpenTrayWithFiles, forKey: "nh.autoOpenTrayWithFiles") }
    }
    var enableNookTab: Bool {
        didSet { defaults.set(enableNookTab, forKey: "nh.enableNookTab") }
    }
    var dualZoneDropPopup: Bool {
        didSet { defaults.set(dualZoneDropPopup, forKey: "nh.dualZoneDropPopup") }
    }
    var hoverDelayMs: Int {
        didSet { defaults.set(hoverDelayMs, forKey: "nh.hoverDelayMs") }
    }
    private let feedback = TrackpadFeedback()
    var feedbackStyle: FeedbackStyle {
        didSet {
            defaults.set(feedbackStyle.rawValue, forKey: "nh.feedbackStyle")
            if feedbackStyle == .off { feedback.play(.off) }
        }
    }

    func playFeedback() { feedback.play(feedbackStyle) }

    var notchWidthOffset: Double {
        didSet { defaults.set(notchWidthOffset, forKey: "nh.notchWidthOffset") }
    }
    var contentPadding: Double {
        didSet { defaults.set(contentPadding, forKey: "nh.contentPadding") }
    }

    // Nook widgets (8 modular widgets)
    var showMediaWidget: Bool {
        didSet {
            defaults.set(showMediaWidget, forKey: "nh.showMediaWidget")
            if showMediaWidget && !oldValue { Diagnostics.shared.record(.media) }
        }
    }
    var showMirrorWidget: Bool {
        didSet {
            defaults.set(showMirrorWidget, forKey: "nh.showMirrorWidget")
            if showMirrorWidget && !oldValue { Diagnostics.shared.record(.mirror) }
        }
    }
    var showCalendarWidget: Bool {
        didSet {
            defaults.set(showCalendarWidget, forKey: "nh.showCalendarWidget")
            if showCalendarWidget && !oldValue { Diagnostics.shared.record(.calendar) }
        }
    }
    var showNotesWidget: Bool {
        didSet {
            defaults.set(showNotesWidget, forKey: "nh.showNotesWidget")
            if showNotesWidget && !oldValue { Diagnostics.shared.record(.notes) }
        }
    }
    var showTimerWidget: Bool {
        didSet {
            defaults.set(showTimerWidget, forKey: "nh.showTimerWidget")
            if showTimerWidget && !oldValue { Diagnostics.shared.record(.timer) }
        }
    }
    var showTasksWidget: Bool {
        didSet {
            defaults.set(showTasksWidget, forKey: "nh.showTasksWidget")
            if showTasksWidget && !oldValue { Diagnostics.shared.record(.tasks) }
        }
    }
    var showClipboardWidget: Bool {
        didSet {
            defaults.set(showClipboardWidget, forKey: "nh.showClipboardWidget")
            if showClipboardWidget && !oldValue { Diagnostics.shared.record(.clipboard) }
        }
    }
    var showShortcutsWidget: Bool {
        didSet {
            defaults.set(showShortcutsWidget, forKey: "nh.showShortcutsWidget")
            if showShortcutsWidget && !oldValue { Diagnostics.shared.record(.shortcuts) }
        }
    }

    // Live Activities
    var volumeStep: AdjustmentStep {
        didSet { defaults.set(volumeStep.percent, forKey: "nh.volumeStep") }
    }
    var brightnessStep: AdjustmentStep {
        didSet { defaults.set(brightnessStep.percent, forKey: "nh.brightnessStep") }
    }
    var liveVolumeHUD: Bool {
        didSet { defaults.set(liveVolumeHUD, forKey: "nh.liveVolumeHUD") }
    }
    var liveBrightnessHUD: Bool {
        didSet { defaults.set(liveBrightnessHUD, forKey: "nh.liveBrightnessHUD") }
    }
    var brightnessHUDTriggerRaw: String {
        didSet { defaults.set(brightnessHUDTriggerRaw, forKey: "nh.brightnessHUDTrigger") }
    }
    var liveBatteryHUD: Bool {
        didSet { defaults.set(liveBatteryHUD, forKey: "nh.liveBatteryHUD") }
    }
    var onDownloadsChanged: ((Bool) -> Void)?
    private let downloadIdentity: Data?

    // Bind opt-in to the same code requirement macOS uses across updates.
    // For ad-hoc builds the requirement still identifies just one binary.
    private static func signingIdentity() -> Data? {
        var code: SecCode?
        var signed: SecStaticCode?
        var requirement: SecRequirement?
        var data: CFData?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &signed) == errSecSuccess, let signed,
              SecCodeCopyDesignatedRequirement(signed, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyData(requirement, [], &data) == errSecSuccess else { return nil }
        return data as Data?
    }

    var liveDownloads: Bool {
        didSet {
            defaults.set(liveDownloads, forKey: "nh.liveDownloads")
            defaults.set(liveDownloads ? downloadIdentity : nil, forKey: "nh.downloadConsent")
            if liveDownloads && !oldValue { Diagnostics.shared.record(.downloads) }
            if oldValue != liveDownloads { onDownloadsChanged?(liveDownloads) }
        }
    }
    var liveTimer: Bool {
        didSet { defaults.set(liveTimer, forKey: "nh.liveTimer") }
    }
    var liveMusic: Bool {
        didSet { defaults.set(liveMusic, forKey: "nh.liveMusic") }
    }
    var liveTrayBadge: Bool {
        didSet { defaults.set(liveTrayBadge, forKey: "nh.liveTrayBadge") }
    }
    var showSongPreviewOnHover: Bool {
        didSet { defaults.set(showSongPreviewOnHover, forKey: "nh.showSongPreviewOnHover") }
    }
    var artworkCornerRadius: Double {
        didSet { defaults.set(artworkCornerRadius, forKey: "nh.artworkCornerRadius") }
    }
    var visualizerStyleRaw: String {
        didSet { defaults.set(visualizerStyleRaw, forKey: "nh.visualizerStyle") }
    }
    var coloredEffects: Bool {
        didSet { defaults.set(coloredEffects, forKey: "nh.coloredEffects") }
    }

    // Appearance
    var accentThemeRaw: String {
        didSet { defaults.set(accentThemeRaw, forKey: "nh.accentTheme") }
    }
    var translucentNotch: Bool {
        didSet { defaults.set(translucentNotch, forKey: "nh.translucentNotch") }
    }
    var playerStyle: PlayerStyle {
        didSet {
            defaults.set(playerStyle.rawValue, forKey: "nh.playerStyle")
            if playerStyle == .vinyl && oldValue != .vinyl { Diagnostics.shared.record(.vinyl_enabled) }
        }
    }
    var ambientGlow: Bool {
        didSet { defaults.set(ambientGlow, forKey: "nh.ambientGlow") }
    }
    var animationStyleRaw: String {
        didSet { defaults.set(animationStyleRaw, forKey: "nh.animationStyle") }
    }

    var language: AppLanguage {
        get { AppLanguage(rawValue: languageRaw) ?? .english }
        set { languageRaw = newValue.rawValue }
    }

    var brightnessHUDTrigger: BrightnessHUDTrigger {
        get { BrightnessHUDTrigger(rawValue: brightnessHUDTriggerRaw) ?? .manualOnly }
        set { brightnessHUDTriggerRaw = newValue.rawValue }
    }

    var accentTheme: NotchAccentTheme {
        get { NotchAccentTheme(rawValue: accentThemeRaw) ?? .blue }
        set { accentThemeRaw = newValue.rawValue }
    }

    var hoverDelayOption: HoverDelayOption {
        get { HoverDelayOption(rawValue: hoverDelayMs) ?? .instant }
        set { hoverDelayMs = newValue.rawValue }
    }

    var animationStyle: NotchAnimationStyle {
        get { NotchAnimationStyle(rawValue: animationStyleRaw) ?? .fluid }
        set { animationStyleRaw = newValue.rawValue }
    }

    var visualizerStyle: VisualizerEffectStyle {
        get { VisualizerEffectStyle(rawValue: visualizerStyleRaw) ?? .spectrograph }
        set { visualizerStyleRaw = newValue.rawValue }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // Ad-hoc signed dev builds may require moving to /Applications
            }
        }
    }

    var naturalNookWidth: CGFloat {
        var widths: [CGFloat] = []
        if showMediaWidget { widths.append(228) }
        if showMirrorWidget { widths.append(120) }
        if showCalendarWidget { widths.append(216) }
        if showNotesWidget { widths.append(228) }
        if showTimerWidget { widths.append(228) }
        if showTasksWidget { widths.append(198) }
        if showClipboardWidget { widths.append(206) }
        if showShortcutsWidget { widths.append(196) }

        guard !widths.isEmpty else { return 360 }
        let contentSum = widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * 20
        let padded = contentSum + CGFloat(contentPadding) * 2 + 44
        return max(340, padded)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let identity = Self.signingIdentity()
        self.downloadIdentity = identity
        self.languageRaw = defaults.string(forKey: "nh.language") ?? AppLanguage.english.rawValue
        self.hoverToOpen = defaults.object(forKey: "nh.hoverToOpen") as? Bool ?? true
        self.autoOpenTrayWithFiles = defaults.object(forKey: "nh.autoOpenTrayWithFiles") as? Bool ?? true
        self.enableNookTab = defaults.object(forKey: "nh.enableNookTab") as? Bool ?? true
        self.dualZoneDropPopup = defaults.object(forKey: "nh.dualZoneDropPopup") as? Bool ?? true
        self.hoverDelayMs = defaults.object(forKey: "nh.hoverDelayMs") as? Int ?? 0
        let previouslyEnabled = defaults.object(forKey: "nh.hapticFeedback") as? Bool ?? true
        self.feedbackStyle = FeedbackStyle(rawValue: defaults.string(forKey: "nh.feedbackStyle") ?? "")
            ?? (previouslyEnabled ? .standard : .off)
        self.notchWidthOffset = defaults.object(forKey: "nh.notchWidthOffset") as? Double ?? 0
        self.contentPadding = defaults.object(forKey: "nh.contentPadding") as? Double ?? 16

        self.showMediaWidget = defaults.object(forKey: "nh.showMediaWidget") as? Bool ?? true
        self.showMirrorWidget = defaults.object(forKey: "nh.showMirrorWidget") as? Bool ?? false
        self.showCalendarWidget = defaults.object(forKey: "nh.showCalendarWidget") as? Bool ?? false
        self.showNotesWidget = defaults.object(forKey: "nh.showNotesWidget") as? Bool ?? false
        self.showTimerWidget = defaults.object(forKey: "nh.showTimerWidget") as? Bool ?? false
        self.showTasksWidget = defaults.object(forKey: "nh.showTasksWidget") as? Bool ?? false
        self.showClipboardWidget = defaults.object(forKey: "nh.showClipboardWidget") as? Bool ?? false
        self.showShortcutsWidget = defaults.object(forKey: "nh.showShortcutsWidget") as? Bool ?? false

        self.volumeStep = AdjustmentStep(stored: defaults.double(forKey: "nh.volumeStep"))
        self.brightnessStep = AdjustmentStep(stored: defaults.double(forKey: "nh.brightnessStep"))
        self.liveVolumeHUD = defaults.object(forKey: "nh.liveVolumeHUD") as? Bool ?? true
        self.liveBrightnessHUD = defaults.object(forKey: "nh.liveBrightnessHUD") as? Bool ?? true
        self.brightnessHUDTriggerRaw = defaults.string(forKey: "nh.brightnessHUDTrigger") ?? BrightnessHUDTrigger.manualOnly.rawValue
        self.liveBatteryHUD = defaults.object(forKey: "nh.liveBatteryHUD") as? Bool ?? true
        self.liveDownloads = defaults.bool(forKey: "nh.liveDownloads") && identity != nil
            && defaults.data(forKey: "nh.downloadConsent") == identity
        self.liveTimer = defaults.object(forKey: "nh.liveTimer") as? Bool ?? true
        self.liveMusic = defaults.object(forKey: "nh.liveMusic") as? Bool ?? true
        self.liveTrayBadge = defaults.object(forKey: "nh.liveTrayBadge") as? Bool ?? true
        self.showSongPreviewOnHover = defaults.object(forKey: "nh.showSongPreviewOnHover") as? Bool ?? true
        self.artworkCornerRadius = defaults.object(forKey: "nh.artworkCornerRadius") as? Double ?? 5
        self.visualizerStyleRaw = defaults.string(forKey: "nh.visualizerStyle") ?? VisualizerEffectStyle.spectrograph.rawValue
        self.coloredEffects = defaults.object(forKey: "nh.coloredEffects") as? Bool ?? true

        self.accentThemeRaw = defaults.string(forKey: "nh.accentTheme") ?? NotchAccentTheme.blue.rawValue
        self.translucentNotch = defaults.object(forKey: "nh.translucentNotch") as? Bool ?? false
        self.playerStyle = PlayerStyle(rawValue: defaults.string(forKey: "nh.playerStyle") ?? "") ?? .classic
        self.ambientGlow = defaults.object(forKey: "nh.ambientGlow") as? Bool ?? false
        self.animationStyleRaw = defaults.string(forKey: "nh.animationStyle") ?? NotchAnimationStyle.fluid.rawValue
    }

    func resetAllSettings() {
        hoverToOpen = true
        autoOpenTrayWithFiles = true
        enableNookTab = true
        dualZoneDropPopup = true
        hoverDelayMs = 0
        feedbackStyle = .standard
        notchWidthOffset = 0
        contentPadding = 16

        showMediaWidget = true
        showMirrorWidget = false
        showCalendarWidget = false
        showNotesWidget = false
        showTimerWidget = false
        showTasksWidget = false
        showClipboardWidget = false
        showShortcutsWidget = false

        volumeStep = .standard
        brightnessStep = .standard
        liveVolumeHUD = true
        liveBrightnessHUD = true
        brightnessHUDTrigger = .manualOnly
        liveBatteryHUD = true
        liveDownloads = false
        liveTimer = true
        liveMusic = true
        liveTrayBadge = true
        showSongPreviewOnHover = true
        artworkCornerRadius = 5
        visualizerStyle = .spectrograph
        coloredEffects = true

        accentTheme = .blue
        translucentNotch = false
        playerStyle = .classic
        ambientGlow = false
        animationStyle = .fluid
    }
}
