import Foundation

/// Spaces out an availability probe that keeps answering no, for a probe whose
/// asking is itself felt outside the app.
///
/// The adapter's `test` is one: when MediaRemote reports nothing it publishes a
/// fake track that briefly appears as the Mac's now-playing app (see
/// `MediaRemoteAdapterProbe`). At the chain's own cadence, on a Mac where macOS
/// blocks the adapter, that is every 30 s over the music the fallback is showing,
/// or every 2 s with no source at all.
///
/// So each consecutive no doubles the wait before the probe may run again, up to
/// `longestWait`; asked earlier, the answer is the last one, no, without running.
/// A yes clears the wait. The price is recovery time: an adapter that comes back
/// after a long outage is noticed up to `longestWait` later
/// (docs/DECISIONS.md: promotion-quiet-boundary).
final class SpacedAvailabilityProbe: @unchecked Sendable {
    /// The chain's own retry interval, so a first failure costs no recovery time.
    static let firstWait: Double = 2
    /// A choice, not a measurement: long enough that a blocked adapter stops
    /// intruding on playback, short enough to recover without a relaunch.
    static let longestWait: Double = 300

    private let probe: @Sendable () async -> Bool
    private let now: @Sendable () -> ContinuousClock.Instant
    private let lock = NSLock()
    private var nextWait = SpacedAvailabilityProbe.firstWait
    private var closedUntil: ContinuousClock.Instant?

    init(
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        probe: @escaping @Sendable () async -> Bool
    ) {
        self.now = now
        self.probe = probe
    }

    func isAvailable() async -> Bool {
        let asked = now()
        if lock.withLock({ closedUntil.map { asked < $0 } ?? false }) { return false }
        let available = await probe()
        // Read after the probe: a no that took its whole deadline still earns a
        // full wait.
        let answered = now()
        lock.withLock {
            if available {
                nextWait = Self.firstWait
                closedUntil = nil
            } else {
                closedUntil = answered.advanced(by: .seconds(nextWait))
                nextWait = min(nextWait * 2, Self.longestWait)
            }
        }
        return available
    }
}
