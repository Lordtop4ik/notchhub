import SwiftUI

struct AdjustmentStep: Equatable, Sendable {
    static let standard = AdjustmentStep(percent: 6.25)
    let percent: Double

    private init(percent: Double) { self.percent = percent }

    init(stored: Double) {
        self = (1...100).contains(stored)
            ? AdjustmentStep(percent: (stored * 100).rounded() / 100) : .standard
    }

    func delta(fine: Bool) -> Float {
        Float(percent / (fine ? 400 : 100))
    }

    enum InputError: Error, Equatable {
        case empty, format, precision, range

        func message(_ lang: AppLanguage) -> String {
            switch self {
            case .empty: lang.t("Enter a step.", "Введите шаг.")
            case .format: lang.t("Use a number such as 6.25.", "Введите число, например 6,25.")
            case .precision: lang.t("Use up to two decimal places.", "Не более двух знаков после запятой.")
            case .range: lang.t("Enter a value from 1 to 100.", "Введите значение от 1 до 100.")
            }
        }
    }

    static func parse(_ text: String) -> Result<Self, InputError> {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !value.isEmpty else { return .failure(.empty) }
        guard value.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?/) != nil,
              let number = Double(value) else { return .failure(.format) }
        if let point = value.firstIndex(of: "."), value[point...].count > 3 {
            return .failure(.precision)
        }
        guard (1...100).contains(number) else { return .failure(.range) }
        return .success(Self(percent: number))
    }
}

struct AdjustmentStepField: View {
    let title: String
    let lang: AppLanguage
    @Binding var step: AdjustmentStep
    @State private var draft: String?
    @FocusState private var focused: Bool
    @Environment(\.controlActiveState) private var activeState

    private var formatted: String {
        step.percent.formatted(.number.precision(.fractionLength(0...2))
            .locale(Locale(identifier: lang == .russian ? "ru_RU" : "en_US")))
    }

    private func commit() {
        guard let draft else { return }
        if case .success(let value) = AdjustmentStep.parse(draft) { step = value }
        self.draft = nil
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack {
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer()
                TextField(title, text: Binding(get: { draft ?? formatted }, set: { draft = $0 }))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 68)
                    .focused($focused)
                    .onSubmit {
                        if case .success = AdjustmentStep.parse(draft ?? formatted) {
                            commit()
                            focused = false
                        }
                    }
                    .onExitCommand {
                        draft = nil
                        focused = false
                    }
                    .onChange(of: focused) { _, active in if !active { commit() } }
                Text("%").foregroundStyle(.secondary)
                Stepper(title, value: Binding(get: { step.percent }, set: { value in
                    draft = nil
                    step = AdjustmentStep(stored: value)
                }), in: 1...100, step: 0.25)
                .labelsHidden()
                Button(lang.t("Reset", "Сбросить")) {
                    draft = nil
                    step = .standard
                }
                .controlSize(.small)
                .disabled(draft == nil && step == .standard)
            }
            if let draft, case .failure(let error) = AdjustmentStep.parse(draft) {
                Text(error.message(lang)).font(.caption).foregroundStyle(.red)
            }
        }
        .onChange(of: activeState) { _, state in if state == .inactive { commit() } }
        .onDisappear { commit() }
    }
}
