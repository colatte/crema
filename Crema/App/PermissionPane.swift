import AppKit
import SwiftUI

/// The Privacy & Security pane that holds the key tap's grant, by the name the
/// running macOS gives it. The name appears only where it helps someone find the
/// pane; the buttons say what the grant is for instead (docs/DECISIONS.md:
/// the-grant-asks-for-one-app).
enum PermissionPane: Equatable {
    /// macOS 26 and earlier.
    case accessibility
    /// macOS 27.0 to 27.2.
    case deviceControl
    /// macOS 27.3 on. It still has a pane called Accessibility, and that one lists
    /// assistive apps only: sending anyone there is a dead end.
    case protectionOverride

    static func on(_ version: OperatingSystemVersion) -> Self {
        switch (version.majorVersion, version.minorVersion) {
        case (..<27, _): .accessibility
        case (27, ..<3): .deviceControl
        default: .protectionOverride
        }
    }

    static var current: Self { on(ProcessInfo.processInfo.operatingSystemVersion) }

    /// Only this pane offers a grant narrower than the whole Mac, behind a choice
    /// that needs explaining; the other two are one switch.
    var needsSteps: Bool { self == .protectionOverride }

    var name: String {
        switch self {
        case .accessibility:
            String(localized: "permission.pane.accessibility", defaultValue: "Accessibility")
        case .deviceControl:
            String(localized: "permission.pane.deviceControl", defaultValue: "Device Control and Data Access")
        case .protectionOverride:
            String(localized: "permission.pane.protectionOverride", defaultValue: "System & App Protection Override")
        }
    }
}

/// Calculator's own icon, the one the person is about to look for. Read outside
/// the view, so the view calls no system API (AGENTS.md, golden rule).
@MainActor
private enum CalculatorIcon {
    static let image: NSImage? = NSWorkspace.shared
        .urlForApplication(withBundleIdentifier: "com.apple.calculator")
        .map { NSWorkspace.shared.icon(forFile: $0.path) }
}

/// The way through the pane, as pictures of what to click: shown once the person
/// has asked and System Settings is open, never before, so the screen that asks
/// stays about why. One view for every place that asks.
struct PermissionSteps: View {
    /// The default fits the narrowest place that shows them, the permission window.
    var tileWidth: CGFloat = 120

    var body: some View {
        VStack(spacing: 14) {
            // Where the tiles happen, for whoever closed System Settings or landed
            // on another pane.
            Text(String(
                localized: "permission.steps.where",
                defaultValue: "Privacy & Security › \(PermissionPane.current.name)"
            ))
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                PermissionStepTile(width: tileWidth, caption: String(
                    localized: "permission.steps.add",
                    defaultValue: "Click + and choose Crema"
                )) {
                    AppIconPicture(image: AppIdentity.icon, badge: "plus.circle.fill")
                }
                PermissionStepTile(width: tileWidth, caption: String(
                    localized: "permission.steps.chooseApps",
                    defaultValue: "Click Choose Apps"
                )) {
                    ChooseAppsPicture()
                }
                PermissionStepTile(width: tileWidth, caption: String(
                    localized: "permission.steps.calculator",
                    defaultValue: "Choose Calculator and click OK"
                )) {
                    AppIconPicture(image: CalculatorIcon.image, badge: "checkmark.circle.fill")
                }
            }
            Text(String(
                localized: "permission.steps.why",
                defaultValue: "macOS wants an app on this list, and any will do. Crema doesn’t control any of them."
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}

/// One step: the picture, and the sentence under it that VoiceOver reads.
private struct PermissionStepTile<Picture: View>: View {
    let width: CGFloat
    let caption: String
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        VStack(spacing: 8) {
            picture()
                .frame(width: width, height: width * 0.7)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            Text(caption)
                .font(.callout)
                .multilineTextAlignment(.center)
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AppIconPicture: View {
    let image: NSImage?
    let badge: String

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable()
            } else {
                Image(systemName: "app.fill").resizable().foregroundStyle(.secondary)
            }
        }
        .frame(width: 52, height: 52)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: badge)
                .font(.system(size: 20))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .tint)
                .offset(x: 6, y: 4)
        }
    }
}

/// macOS's dialog in miniature: three buttons, and only the one to click is
/// drawn as itself.
private struct ChooseAppsPicture: View {
    var body: some View {
        VStack(spacing: 6) {
            Capsule().fill(.quaternary).frame(width: 92, height: 14)
            Capsule().fill(.quaternary).frame(width: 92, height: 14)
            Text(String(localized: "permission.steps.chooseApps.button", defaultValue: "Choose Apps"))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 92, height: 18)
                .background(.tint, in: .capsule)
        }
    }
}
