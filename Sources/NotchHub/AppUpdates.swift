import Sparkle
import SwiftUI

@MainActor
final class AppUpdates {
    static let shared = AppUpdates()
    private let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
    )

    var updater: SPUUpdater { controller.updater }

    func check() {
        Diagnostics.shared.record(.update_check)
        controller.checkForUpdates(nil)
    }
}

struct UpdateSettings: View {
    let lang: AppLanguage
    private let updates = AppUpdates.shared
    @State private var canCheck = false
    @State private var automatic = false

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Label(lang.t("Software Updates", "Обновления"), systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13, weight: .medium))
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(lang.t("Check Now", "Проверить сейчас")) { updates.check() }
                    .controlSize(.small)
                    .disabled(!canCheck)
            }
            Divider()
            Toggle(isOn: Binding(get: { automatic }, set: { updates.updater.automaticallyChecksForUpdates = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t("Check for updates daily", "Проверять обновления ежедневно"))
                        .font(.system(size: 13, weight: .medium))
                    Text(lang.t("Checks GitHub in the background. You choose when to install.",
                                "Фоновая проверка на GitHub. Вы сами решаете, когда установить обновление."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .onReceive(updates.updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
        .onReceive(updates.updater.publisher(for: \.automaticallyChecksForUpdates)) { automatic = $0 }
    }
}
