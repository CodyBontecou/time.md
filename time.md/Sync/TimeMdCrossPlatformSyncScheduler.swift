import Foundation

@MainActor
final class TimeMdCrossPlatformSyncScheduler {
    static let shared = TimeMdCrossPlatformSyncScheduler()

    private var observer: NSObjectProtocol?
    private var pendingTask: Task<Void, Never>?
    private var periodicTask: Task<Void, Never>?

    private init() {}

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: ActiveAppTracker.didRecordSessionNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                TimeMdCrossPlatformSyncScheduler.shared.scheduleSync(after: .seconds(90))
            }
        }

        scheduleSync(after: .seconds(25))
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(5 * 60))
                } catch {
                    return
                }
                await self?.syncIfEnabled()
            }
        }
    }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        pendingTask?.cancel()
        pendingTask = nil
        periodicTask?.cancel()
        periodicTask = nil
    }

    func scheduleSync(after delay: Duration = .seconds(5)) {
        pendingTask?.cancel()
        pendingTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await self?.syncIfEnabled()
        }
    }

    func syncIfEnabled() async {
        guard TimeMdCrossPlatformSyncStore.isEnabled else { return }
        do {
            _ = try await TimeMdCrossPlatformSyncService.shared.syncToday()
        } catch {
            NSLog("[TimeMdDeviceSync] Sync failed: \(error.localizedDescription)")
        }
    }
}
