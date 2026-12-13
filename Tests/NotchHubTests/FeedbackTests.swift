import AppKit
import Testing
@testable import NotchHub

@MainActor
struct FeedbackTests {
    @Test func previewStaysOpenUntilInteractionAndFiresOnce() {
        let state = NotchState()
        var openings = 0
        state.onExpand = { openings += 1 }
        state.previewAfterSetup(tab: .nook)
        state.collapseIfUnpinned()
        #expect(state.isExpanded && state.selectedTab == .nook)
        state.expand(tab: .tray)
        #expect(openings == 1)
        state.finishPreview()
        state.collapseIfUnpinned()
        #expect(!state.isExpanded)
        state.expand(tab: .tray)
        #expect(openings == 2)
    }

    @Test func hoverFiresImmediatelyOncePerOpening() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        let state = NotchState()
        var pulses = 0
        state.onExpand = { pulses += 1 }
        for opening in 1...2 {
            state.isHoveringNotch = true
            for _ in 0..<3 {
                state.scheduleHoverExpand(delayMs: 0, hasTrayFiles: false, settings: settings)
            }
            #expect(state.isExpanded && pulses == opening)
            state.collapseIfUnpinned()
        }
    }

    @Test func feedbackPatternsAndCancellation() async throws {
        var pulses: [NSHapticFeedbackManager.FeedbackPattern] = []
        let feedback = TrackpadFeedback { pulses.append($0) }
        feedback.play(.off)
        feedback.play(.light)
        feedback.play(.standard)
        #expect(pulses == [.alignment, .generic])
        feedback.play(.double)
        // Offscreen AppKit layout can temporarily occupy the main actor.
        let deadline = ContinuousClock.now + .seconds(1)
        while pulses.count < 4 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(pulses == [.alignment, .generic, .generic, .generic])
        feedback.play(.double)
        feedback.play(.off)
        try await Task.sleep(for: .milliseconds(210))
        #expect(pulses.count == 5)
    }

    @Test func oldOptOutSurvivesUpgrade() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "nh.hapticFeedback")
        let settings = SettingsStore(defaults: defaults)
        #expect(settings.feedbackStyle == .off)
        settings.feedbackStyle = .double
        #expect(SettingsStore(defaults: defaults).feedbackStyle == .double)
        settings.resetAllSettings()
        #expect(settings.feedbackStyle == .standard)
    }
}
