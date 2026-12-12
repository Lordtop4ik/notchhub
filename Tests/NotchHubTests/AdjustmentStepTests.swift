import Foundation
import Testing
@testable import NotchHub

struct AdjustmentStepTests {
    @Test func validation() {
        #expect(AdjustmentStep.parse(" 6,25 ") == .success(.standard))
        #expect(AdjustmentStep.parse("1") == .success(.init(stored: 1)))
        #expect(AdjustmentStep.parse("100.00") == .success(.init(stored: 100)))
        #expect(AdjustmentStep.parse(" ") == .failure(.empty))
        for value in ["1e2", "NaN", "4..5", "1,2.3", "7%", "5.", "abc"] {
            #expect(AdjustmentStep.parse(value) == .failure(.format))
        }
        for value in ["100.01", "-1", "0", "0,99"] {
            #expect(AdjustmentStep.parse(value) == .failure(.range))
        }
        #expect(AdjustmentStep.parse("1.234") == .failure(.precision))
        #expect(AdjustmentStep(stored: .nan) == .standard)
        #expect(AdjustmentStep(stored: .infinity) == .standard)
    }

    @MainActor @Test func independentStepsSurviveRelaunchAndReset() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(-2, forKey: "nh.brightnessStep")
        let settings = SettingsStore(defaults: defaults)
        #expect(settings.volumeStep.delta(fine: false) == 1.0 / 16)
        #expect(settings.brightnessStep.delta(fine: true) == 1.0 / 64)
        settings.volumeStep = try AdjustmentStep.parse("2,5").get()
        settings.brightnessStep = try AdjustmentStep.parse("10").get()
        let restored = SettingsStore(defaults: defaults)
        #expect(restored.volumeStep.delta(fine: false) == 0.025)
        #expect(restored.brightnessStep.delta(fine: true) == 0.025)
        #expect(restored.brightnessStep.delta(fine: false) == 0.1)
        restored.resetAllSettings()
        #expect(restored.volumeStep == .standard && restored.brightnessStep == .standard)
    }
}
