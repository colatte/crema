import Foundation
import Testing
@testable import Crema

/// Which pane a macOS version sends the person to. A wrong answer is a dead end
/// that reads as fine: macOS 27.3 still has a pane called Accessibility, and Crema
/// can never appear in it.
struct PermissionPaneTests {
    @Test(arguments: [
        (14, 0, PermissionPane.accessibility),
        (26, 9, .accessibility),
        (27, 0, .deviceControl),
        (27, 2, .deviceControl),
        (27, 3, .protectionOverride),
        (27, 10, .protectionOverride),
        (28, 0, .protectionOverride),
    ])
    func eachMacOSNamesItsOwnPane(major: Int, minor: Int, expected: PermissionPane) {
        let version = OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
        #expect(PermissionPane.on(version) == expected)
    }

    @Test func onlyThePaneWithAChoiceExplainsIt() {
        #expect(PermissionPane.protectionOverride.needsSteps)
        #expect(!PermissionPane.accessibility.needsSteps)
        #expect(!PermissionPane.deviceControl.needsSteps)
    }
}
