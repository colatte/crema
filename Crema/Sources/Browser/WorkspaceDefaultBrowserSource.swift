import AppKit

/// The default browser as NSWorkspace names it: "the default application that
/// would be used to open the given URL" (`NSWorkspace.h`,
/// `URLForApplicationToOpenURL:`), asked about a web address. The address is only
/// the question; nothing is opened or fetched.
///
/// Read on every call and never cached, so a browser changed in System Settings
/// counts from the next media event. The playing position ticks once a second and
/// each tick asks, which the cost allows: median 9 µs, 7 ms for the first call of
/// the process (500 calls, macOS 27.3, 2026-12-26). Invalidating signal: this call
/// showing up in a main-thread trace.
struct WorkspaceDefaultBrowserSource: DefaultBrowserSource {
    func bundleID() -> String? {
        guard let webAddress = URL(string: "https://example.com"),
              let browser = NSWorkspace.shared.urlForApplication(toOpen: webAddress) else { return nil }
        return Bundle(url: browser)?.bundleIdentifier
    }
}
