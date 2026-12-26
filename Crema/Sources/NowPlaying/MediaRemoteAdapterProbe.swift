import Foundation

/// Availability probe for the adapter, via its `test` command (exit 0 = the
/// adapter can use MediaRemote).
///
/// `test` reads MediaRemote first and stops there when something comes back. When
/// nothing does, it starts a helper that publishes a fake playing track, and reads
/// again; the track "will briefly appear as the now playing application" (upstream
/// README v0.7.6, `test`). So it is used only here, for availability, never in the
/// normal stream flow, and the chain asks through `SpacedAvailabilityProbe`: a
/// blocked adapter reads nothing even while music plays, and would publish the
/// fake track on every ask.
struct MediaRemoteAdapterProbe {
    let paths: MediaRemoteAdapterPaths
    /// A generous ceiling: cold-start off disk is legitimately slow, so this
    /// only bounds the rare hang (the MediaRemote XPC never returning), keeping
    /// a stuck probe from wedging the chain's selection forever.
    var timeout: Double = 10
    var clock: any SleepClock = ContinuousSleepClock()

    func isAvailable() async -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: MediaRemoteAdapterProcess.perlPath)
        process.environment = ChildProcessEnvironment.current
        // Test-client path is the second argument (the script routes any arg
        // containing a slash to MEDIAREMOTEADAPTER_TEST_CLIENT_PATH).
        process.arguments = [paths.script, paths.framework, paths.testClient, "test"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        return await runChildProcess(process, timeout: timeout, clock: clock, failureValue: false) { finished, _ in
            finished.terminationStatus == 0
        }
    }
}
