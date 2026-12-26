import ApplicationServices

/// Real Accessibility permission over the AX API.
struct AXAccessibilityPermission: AccessibilityPermission {
    func isGranted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Asks macOS for the grant. Up to 27.2 that prompts and lists the app in the
    /// pane; from 27.3 no prompt appears for an app without Apple's entitlement,
    /// and the app is offered under the pane's + button (docs/DECISIONS.md:
    /// the-grant-asks-for-one-app).
    func requestAccess() {
        // The literal stands in for kAXTrustedCheckOptionPrompt: the SDK leaves
        // that C global without concurrency annotations, so Swift 6 rejects any
        // reference to it. Apple documents the SYMBOL and never its value, so
        // this literal is MEASURED from the SDK's symbol rather than read off a
        // reference page: scripts/probes/ax-prompt-key.swift, 2026-10-15, macOS
        // 27.0.1; invalidated by a run of that probe printing another value.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }
}
