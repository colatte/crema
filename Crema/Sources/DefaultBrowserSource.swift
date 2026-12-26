/// Capability: which app this Mac opens web links with, by bundle ID.
///
/// It exists for the browser filter, whose fixed list cannot name every browser.
/// `nil` is an answer, not an error (nothing handles web links, or the app says
/// no bundle ID), and the filter then goes by its list alone.
@MainActor
protocol DefaultBrowserSource {
    func bundleID() -> String?
}
