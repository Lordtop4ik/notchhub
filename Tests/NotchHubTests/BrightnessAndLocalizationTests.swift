import Foundation
import Testing
@testable import NotchHub

struct BrightnessAndLocalizationTests {
    @Test func manualOnlyIgnoresAutomaticBrightnessDrift() {
        let policy = BrightnessHUDPolicy(trigger: .manualOnly)
        let now = Date()

        #expect(!policy.shouldShowPolledBrightnessChange(
            previous: 0.50,
            current: 0.62,
            now: now,
            lastManualInputAt: nil
        ))

        #expect(!policy.shouldShowPolledBrightnessChange(
            previous: 0.50,
            current: 0.62,
            now: now,
            lastManualInputAt: now.addingTimeInterval(-1.2)
        ))
    }

    @Test func manualOnlyShowsRecentManualBrightnessKeyChange() {
        let policy = BrightnessHUDPolicy(trigger: .manualOnly)
        let now = Date()

        #expect(policy.shouldShowPolledBrightnessChange(
            previous: 0.50,
            current: 0.5625,
            now: now,
            lastManualInputAt: now.addingTimeInterval(-0.2)
        ))

        // Tiny sensor noise within threshold should still be ignored
        #expect(!policy.shouldShowPolledBrightnessChange(
            previous: 0.50,
            current: 0.504,
            now: now,
            lastManualInputAt: now.addingTimeInterval(-0.1)
        ))
    }

    @Test func allChangesShowsAutomaticBrightnessChange() {
        let policy = BrightnessHUDPolicy(trigger: .allChanges)
        let now = Date()

        #expect(policy.shouldShowPolledBrightnessChange(
            previous: 0.40,
            current: 0.55,
            now: now,
            lastManualInputAt: nil
        ))
    }

    @Test func languageTranslationHelper() {
        #expect(AppLanguage.english.t("Language", "Язык") == "Language")
        #expect(AppLanguage.russian.t("Language", "Язык") == "Язык")
        #expect(BrightnessHUDTrigger.manualOnly.label(for: .english) == "Manual only")
        #expect(BrightnessHUDTrigger.manualOnly.label(for: .russian) == "Только ручное")
    }

    @MainActor
    @Test func defaultsAreEnglishAndManualBrightness() {
        let langKey = "nh.language"
        let brightKey = "nh.brightnessHUDTrigger"
        let savedLang = UserDefaults.standard.object(forKey: langKey)
        let savedBright = UserDefaults.standard.object(forKey: brightKey)
        defer {
            if let savedLang { UserDefaults.standard.set(savedLang, forKey: langKey) }
            else { UserDefaults.standard.removeObject(forKey: langKey) }
            if let savedBright { UserDefaults.standard.set(savedBright, forKey: brightKey) }
            else { UserDefaults.standard.removeObject(forKey: brightKey) }
        }
        UserDefaults.standard.removeObject(forKey: langKey)
        UserDefaults.standard.removeObject(forKey: brightKey)

        let store = SettingsStore()
        #expect(store.language == .english)
        #expect(store.brightnessHUDTrigger == .manualOnly)
    }

    @MainActor
    @Test func appearanceEffectsAreOptIn() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        #expect(!store.translucentNotch && !store.ambientGlow)
        #expect(store.playerStyle == .classic)
        store.playerStyle = .vinyl
        store.translucentNotch = true
        store.ambientGlow = true
        let restored = SettingsStore(defaults: defaults)
        #expect(restored.translucentNotch && restored.ambientGlow)
        #expect(restored.playerStyle == .vinyl)
        restored.resetAllSettings()
        #expect(!restored.translucentNotch && !restored.ambientGlow)
        #expect(restored.playerStyle == .classic)
    }

    @MainActor
    @Test func onlyMusicPlayerIsEnabledByDefault() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        #expect(store.showMediaWidget)
        #expect(!store.showMirrorWidget)
        #expect(!store.showCalendarWidget)
        #expect(!store.showNotesWidget)
        #expect(!store.showTimerWidget)
        #expect(!store.showTasksWidget)
        #expect(!store.showClipboardWidget)
        #expect(!store.showShortcutsWidget)
    }

    @MainActor
    @Test func widgetPermissionsOnlyOnExplicitEnable() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        var requests: [String] = []
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: dir) }
        let view = SettingsView(settings: store, tray: FileTrayManager(defaults: defaults, storageDirectory: dir), onOpenOnboarding: {},
                                onEnableMirror: { requests.append("camera") },
                                onEnableCalendar: { requests.append("calendar") })
        #expect(!view.mirrorBinding.wrappedValue && !view.calendarBinding.wrappedValue)
        #expect(requests.isEmpty)
        view.mirrorBinding.wrappedValue = true
        view.mirrorBinding.wrappedValue = true
        view.mirrorBinding.wrappedValue = false
        #expect(requests == ["camera"])
        view.calendarBinding.wrappedValue = true
        store.resetAllSettings()
        #expect(requests == ["camera", "calendar"])
        #expect(!store.showCalendarWidget && !store.showMirrorWidget && store.showMediaWidget)
    }
}
