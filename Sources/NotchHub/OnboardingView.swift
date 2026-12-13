import SwiftUI

struct OnboardingView: View {
    let permissions: PermissionsManager
    @Binding var language: AppLanguage
    var returningToSettings = false
    let onFinish: () -> Void
    @State private var requested = false

    private var granted: Bool { permissions.accessibilityGranted }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                HStack(spacing: 2) {
                    ForEach(AppLanguage.allCases) { option in
                        Button {
                            language = option
                        } label: {
                            Text(option.rawValue.uppercased())
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 35, height: 22)
                                .background(.white.opacity(language == option ? 0.18 : 0), in: Capsule())
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.displayName)
                        .accessibilityAddTraits(language == option ? .isSelected : [])
                    }
                }
                .padding(3).background(.white.opacity(0.06), in: Capsule())
            }
            .padding(.top, 16)
            Text(language.t("Welcome to NotchHub", "Добро пожаловать в NotchHub"))
                .font(.system(size: 25, weight: .bold, design: .rounded))
                .padding(.top, 23)
            Text(language.t("Choose which features to enable.", "Выберите, какие функции включить."))
                .foregroundStyle(.secondary).padding(.top, 6)
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: granted ? "checkmark.circle.fill" : "accessibility")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(granted ? Color.mint : Color.cyan)
                    .frame(width: 42, height: 42)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 7) {
                    Text(language.t("Accessibility", "Универсальный доступ"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(requested && !granted
                         ? language.t("Already enabled? Remove the old entry in Accessibility and add this copy of NotchHub.",
                                      "Уже включено? Удалите старую запись в «Универсальном доступе» и добавьте эту копию NotchHub.")
                         : language.t("Enables media keys, browser track titles and cover art for Yandex Music.",
                                      "Для медиаклавиш, названий треков из браузера и обложек Яндекс Музыки."))
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if granted {
                        Text(language.t("Access granted", "Доступ разрешён")).foregroundStyle(.mint)
                    } else {
                        HStack {
                            Button(requested ? language.t("System Settings", "Настройки macOS") :
                                    language.t("Allow access", "Разрешить доступ")) {
                                if requested { permissions.openAccessibilitySettings() }
                                else { requested = true; permissions.requestAccessibility() }
                            }
                            if requested {
                                Button(language.t("Show in Finder", "Показать в Finder")) {
                                    permissions.revealAppInFinder()
                                }
                            }
                        }
                        .buttonStyle(.bordered).padding(.top, 3)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
            .frame(height: 148, alignment: .leading)
            .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.10)))
            .padding(.top, 23)
            Spacer()
            Button(returningToSettings ? language.t("Back to Settings", "Вернуться в настройки") :
                   language.t("Open NotchHub", "Открыть NotchHub")) { onFinish() }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.defaultAction)
            Text(language.t("Updates, crash reports and analytics default to on. Change in Settings → General.",
                            "Проверка обновлений, отчёты и статистика включены по умолчанию. Изменить их можно в «Настройки → Основные»."))
                .multilineTextAlignment(.center)
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 10)
                .padding(.bottom, 22)
        }
        .padding(.horizontal, 28)
        .frame(width: 540, height: 420)
        .background(MidnightBackdrop())
        .preferredColorScheme(.dark)
        .onAppear { permissions.startLivePolling() }
        .onDisappear { permissions.stopLivePolling() }
    }
}
