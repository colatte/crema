import Testing
@testable import Crema

/// The onboarding's one job, in the right order.
///
/// The request is what makes macOS OFFER the app in the pane, as a switch up to
/// 27.2 and under the + button from 27.3; the deep link only takes the user there.
/// Ask first and they find Crema waiting. Skip the ask — a mutation deleting it leaves
/// every other test green — and they land on a list the app is not in, with nothing
/// to turn on and no hint why, which is a dead end the app itself created.
@MainActor
struct AccessibilityRequestSeamTests {

    private final class Steps {
        private(set) var order: [String] = []
        func record(_ step: String) { order.append(step) }
    }

    private final class RecordingPermission: AccessibilityPermission, @unchecked Sendable {
        let steps: Steps
        init(_ steps: Steps) { self.steps = steps }
        func isGranted() -> Bool { false }
        func requestAccess() { steps.record("prompt") }
    }

    @Test func theSystemPromptComesBeforeTheSettingsPane() {
        let steps = Steps()
        AppCore.requestAccessibility(RecordingPermission(steps)) { steps.record("settings") }
        #expect(steps.order == ["prompt", "settings"])
    }
}
