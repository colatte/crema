import SwiftUI

/// The Accessibility permission on its own, reachable from the menu whenever
/// someone wants it back. First launch belongs to the welcome tour, which walks
/// this same permission as one of its steps (docs/DECISIONS.md:
/// the-tour-configures-instead-of-pointing), so this window is the MANUAL path
/// and nothing presents it automatically.
///
/// It explains why the permission is needed, deep-links to the exact Settings
/// pane, and reflects a grant live — the monitor keeps polling, so no relaunch
/// is needed. It says what the grant is for with the tour's own list
/// (`AccessibilityPurposeList`): one permission asked for in one set of words.
@MainActor
struct AccessibilityOnboardingView: View {
    let monitor: AccessibilityPermissionMonitor
    let openSettings: () -> Void
    let dismiss: () -> Void
    @State private var asked = false

    private var showsSteps: Bool { asked && !monitor.isGranted && PermissionPane.current.needsSteps }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: monitor.isGranted ? "checkmark.circle.fill" : "keyboard")
                .font(.system(size: 44))
                .foregroundStyle(monitor.isGranted ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))

            Text(String(localized: "tour.step.accessibility.title", defaultValue: "Let Crema notice the volume and brightness keys"))
                .font(.title2.bold())
                .multilineTextAlignment(.center)

            if showsSteps {
                PermissionSteps()
                    .padding(.vertical, 6)
            } else {
                AccessibilityPurposeList()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text(String(
                localized: "onboarding.grantDetection",
                defaultValue: "Crema notices the permission on its own, so there’s no need to restart. If the keys still don’t respond, quit and reopen Crema."
            ))
            .font(.footnote)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Button(String(localized: "onboarding.notNow", defaultValue: "Not Now")) {
                    dismiss()
                }
                // Esc dismisses, as it does out of any macOS sheet: this window asks
                // for a permission the app runs without, so the platform's own way
                // of declining has to reach the button that declines.
                .keyboardShortcut(.cancelAction)
                if monitor.isGranted {
                    Button(String(localized: "onboarding.done", defaultValue: "Done")) {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button(String(localized: "onboarding.openSettings", defaultValue: "Open System Settings…")) {
                        asked = true
                        openSettings()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.top, 6)
        }
        .padding(28)
        .frame(width: 440)
    }
}
