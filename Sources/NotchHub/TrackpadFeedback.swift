import AppKit

enum FeedbackStyle: String, CaseIterable {
    case off, light, standard, double

    func label(_ language: AppLanguage) -> String {
        switch self {
        case .off: language.t("Off", "Выкл.")
        case .light: language.t("Light", "Лёгкий")
        case .standard: language.t("Standard", "Обычный")
        case .double: language.t("Double", "Двойной")
        }
    }
}

@MainActor
final class TrackpadFeedback {
    private var repeatTask: Task<Void, Never>?
    private let pulse: (NSHapticFeedbackManager.FeedbackPattern) -> Void

    init(pulse: @escaping (NSHapticFeedbackManager.FeedbackPattern) -> Void = {
        NSHapticFeedbackManager.defaultPerformer.perform($0, performanceTime: .now)
    }) {
        self.pulse = pulse
    }

    func play(_ style: FeedbackStyle) {
        repeatTask?.cancel()
        guard style != .off else { return }
        pulse(style == .light ? .alignment : .generic)
        if style == .double {
            repeatTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(95))
                if !Task.isCancelled { self?.pulse(.generic) }
            }
        }
    }
}
