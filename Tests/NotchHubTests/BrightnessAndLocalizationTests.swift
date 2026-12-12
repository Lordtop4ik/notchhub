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
}
