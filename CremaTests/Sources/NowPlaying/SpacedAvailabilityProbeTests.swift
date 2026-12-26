import Foundation
import Testing
@testable import Crema

/// The spacing that keeps a failing adapter from publishing its fake track at the
/// chain's cadence. The probe is a counter here: what matters is how often it RUNS,
/// not only what is answered.
struct SpacedAvailabilityProbeTests {

    private final class Bench: @unchecked Sendable {
        private let lock = NSLock()
        private let start = ContinuousClock.now
        private var elapsed: Double = 0
        private var answer = false
        private var runCount = 0

        var runs: Int { lock.withLock { runCount } }

        func now() -> ContinuousClock.Instant { lock.withLock { start.advanced(by: .seconds(elapsed)) } }
        func advance(_ seconds: Double) { lock.withLock { elapsed += seconds } }
        func answers(_ value: Bool) { lock.withLock { answer = value } }
        func run() -> Bool { lock.withLock { runCount += 1; return answer } }

        func makeProbe() -> SpacedAvailabilityProbe {
            SpacedAvailabilityProbe(now: { self.now() }, probe: { self.run() })
        }
    }

    @Test func aRepeatedNoWaitsTwiceAsLongUpToTheCeiling() async {
        let bench = Bench()
        let probe = bench.makeProbe()
        #expect(await !probe.isAvailable())

        for (index, wait) in [2.0, 4, 8, 16, 32, 64, 128, 256, 300, 300].enumerated() {
            bench.advance(wait - 0.5)
            #expect(await !probe.isAvailable())
            #expect(bench.runs == index + 1, "ran \(wait - 0.5) s into a \(wait) s wait")

            bench.advance(0.5)
            #expect(await !probe.isAvailable())
            #expect(bench.runs == index + 2, "did not run once the \(wait) s wait was over")
        }
    }

    @Test func aRecoveryIsSeenAtTheFirstRunAfterTheWait() async {
        let bench = Bench()
        let probe = bench.makeProbe()
        #expect(await !probe.isAvailable())

        bench.answers(true)
        #expect(await !probe.isAvailable())
        bench.advance(2)
        #expect(await probe.isAvailable())
    }

    @Test func aYesIsAskedAgainEveryTimeAndClearsTheWait() async {
        let bench = Bench()
        let probe = bench.makeProbe()
        for wait in [0.0, 2, 4] {
            bench.advance(wait)
            #expect(await !probe.isAvailable())
        }
        bench.answers(true)
        bench.advance(8)
        #expect(await probe.isAvailable())
        #expect(await probe.isAvailable())
        #expect(bench.runs == 5)

        // The next outage starts from the first wait, not from where the last one
        // left off.
        bench.answers(false)
        #expect(await !probe.isAvailable())
        bench.advance(2)
        #expect(await !probe.isAvailable())
        #expect(bench.runs == 7)
    }

    @Test func theWaitCountsFromTheAnswerNotFromTheQuestion() async {
        let bench = Bench()
        let probe = SpacedAvailabilityProbe(now: { bench.now() }, probe: {
            bench.advance(10)
            return bench.run()
        })
        #expect(await !probe.isAvailable())
        bench.advance(1)
        #expect(await !probe.isAvailable())
        #expect(bench.runs == 1)
    }
}
