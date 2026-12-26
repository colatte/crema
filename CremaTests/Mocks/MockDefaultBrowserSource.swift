@testable import Crema

/// A Mac whose default browser is whatever the test says, changeable mid-test
/// the way System Settings changes it.
@MainActor
final class MockDefaultBrowserSource: DefaultBrowserSource {
    var browser: String?

    init(browser: String? = nil) { self.browser = browser }

    func bundleID() -> String? { browser }
}
