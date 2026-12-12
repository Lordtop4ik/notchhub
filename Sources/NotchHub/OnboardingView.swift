import SwiftUI

struct OnboardingView: View {
    @Bindable var permissions: PermissionsManager
    let accentColor: Color
    let onAccessibilityGranted: () -> Void
    let onCalendarGranted: () -> Void
    let onFinish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [accentColor, accentColor.opacity(0.55)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "rectangle.topthird.inset.filled")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 50, height: 50)
                .shadow(color: accentColor.opacity(0.35), radius: 10, y: 4)

                Text("NotchHub Permissions")
                    .font(.system(size: 19, weight: .bold))

                liveStatusBanner
                    .padding(.horizontal, 22)
            }
            .padding(.top, 20)
            .padding(.bottom, 14)

            VStack(spacing: 10) {
                permissionRow(
                    icon: "accessibility",
                    tint: .blue,
                    title: "Accessibility (Required)",
                    subtitle: permissions.accessibilityGranted
                        ? "Active: media keys & browser/Yandex track titles enabled"
                        : "Missing: Pause/Play in browsers & YouTube/Yandex artwork won't work",
                    isGranted: permissions.accessibilityGranted,
                    actionTitle: "Grant Access"
                ) {
                    permissions.requestAccessibility()
                }

                permissionRow(
                    icon: "camera.fill",
                    tint: .purple,
                    title: "Camera (Optional)",
                    subtitle: permissions.cameraGranted
                        ? "Active: Mirror widget ready"
                        : "Missing: Inline Mirror widget won't show video",
                    isGranted: permissions.cameraGranted,
                    actionTitle: "Allow"
                ) {
                    permissions.requestCamera()
                }

                permissionRow(
                    icon: "calendar",
                    tint: .red,
                    title: "Calendar (Optional)",
                    subtitle: permissions.calendarGranted
                        ? "Active: Apple Calendar events synced"
                        : "Missing: Calendar widget won't list your events",
                    isGranted: permissions.calendarGranted,
                    actionTitle: "Allow"
                ) {
                    permissions.requestCalendar()
                }
            }
            .padding(.horizontal, 22)

            Spacer()

            HStack(spacing: 12) {
                Button("Automation Settings…") {
                    permissions.openAutomationSettings()
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))

                Button("Relaunch App") {
                    permissions.relaunchApp()
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))

                Spacer()

                Button(permissions.accessibilityGranted ? "Done" : "Continue Anyway") {
                    UserDefaults.standard.set(true, forKey: "nh.hasCompletedOnboarding")
                    onFinish()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(Color.primary.opacity(0.03))
        }
        .frame(width: 520, height: 470)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            permissions.startLivePolling()
        }
        .onDisappear {
            permissions.stopLivePolling()
        }
        .onChange(of: permissions.accessibilityGranted) { _, granted in
            if granted {
                onAccessibilityGranted()
            }
        }
        .onChange(of: permissions.calendarGranted) { _, granted in
            if granted {
                onCalendarGranted()
            }
        }
    }

    @ViewBuilder
    private var liveStatusBanner: some View {
        if permissions.accessibilityGranted {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(.green)
                Text("Core permissions active — everything is ready to use.")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.green)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.green.opacity(0.12))
            )
        } else {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                Text("Accessibility is missing. Click Grant Access to clear any stale rebuild entry and enable NotchHub in System Settings → Accessibility.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.orange.opacity(0.12))
            )
        }
    }

    private func permissionRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        isGranted: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(0.16))
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(isGranted ? Color.secondary : Color.orange.opacity(0.95))
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if isGranted {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Granted")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.green)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.green.opacity(0.12)))
            } else {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }
}
