import Foundation

/// Thin bridge from the current SwiftUI app lifecycle into the vNext runtime.
///
/// This lets us migrate collectors one-by-one without breaking the current app:
/// existing services keep writing the legacy stores while vNext collectors write
/// the new transparent raw event stream in `Application Support/time.md/vnext`.
actor TimeMdVNextService {
    nonisolated static let shared = TimeMdVNextService()

    private var runtime: TimeMdRuntime?
    private var isStarting = false

    func start() async {
        guard runtime == nil, !isStarting else { return }
        isStarting = true

        let deviceID = await MainActor.run { DeviceInfo.current().id }
        let configuration = TimeMdTrackingConfigurationStore.load()

        do {
            let browsingHistoryService = await MainActor.run { SQLiteBrowsingHistoryService() }
            let runtime = try TimeMdVNextBootstrap.makeRuntime(
                configuration: configuration,
                collectors: [
                    TimeMdPowerMonitorCollector(),
                    TimeMdAppFocusCollector(),
                    TimeMdBrowserHistoryCollector(historyService: browsingHistoryService),
                    TimeMdInputEventCollector()
                ],
                source: .app,
                deviceIDProvider: { deviceID }
            )

            self.runtime = runtime
            self.isStarting = false
            try await runtime.start()
        } catch {
            self.runtime = nil
            self.isStarting = false
            NSLog("[TimeMdVNextService] Failed to start vNext runtime: \(error.localizedDescription)")
        }
    }

    func stop() async {
        let runtime = self.runtime
        self.runtime = nil
        self.isStarting = false

        guard let runtime else { return }
        do {
            try await runtime.stop()
        } catch {
            NSLog("[TimeMdVNextService] Failed to stop vNext runtime: \(error.localizedDescription)")
        }
    }

    func restart() async {
        await stop()
        await start()
    }

    func pause(reason: TimeMdPauseReason = .manual, duration: TimeInterval? = 30 * 60) async {
        do {
            try TimeMdPauseStateStore.pause(reason: reason, duration: duration, source: .app)
            try await runtime?.pause(reason: reason)
        } catch {
            NSLog("[TimeMdVNextService] Failed to pause vNext runtime: \(error.localizedDescription)")
        }
    }

    func resume() async {
        do {
            try TimeMdPauseStateStore.resume(source: .app)
            try await runtime?.resume()
        } catch {
            NSLog("[TimeMdVNextService] Failed to resume vNext runtime: \(error.localizedDescription)")
        }
    }

    func currentState() async -> TimeMdRuntimeState? {
        await runtime?.currentState()
    }
}
