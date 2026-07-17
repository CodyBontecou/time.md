import Foundation

@MainActor
final class TimeMdCloudSyncScheduler {
    static let shared = TimeMdCloudSyncScheduler()

    private var observer: NSObjectProtocol?
    private var pendingPushTask: Task<Void, Never>?
    private var periodicTask: Task<Void, Never>?

    private init() {}

    func start() {
        guard observer == nil else { return }

        observer = NotificationCenter.default.addObserver(
            forName: ActiveAppTracker.didRecordSessionNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.schedulePush(after: .seconds(90))
            }
        }

        schedulePush(after: .seconds(20))
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(5 * 60))
                } catch {
                    return
                }
                await self?.pushTodayIfEnabled()
                await self?.importTodayIfEnabled()
            }
        }
    }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        pendingPushTask?.cancel()
        pendingPushTask = nil
        periodicTask?.cancel()
        periodicTask = nil
    }

    func schedulePush(after delay: Duration = .seconds(5)) {
        pendingPushTask?.cancel()
        pendingPushTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await self?.pushTodayIfEnabled()
        }
    }

    func pushTodayIfEnabled() async {
        guard TimeMdCloudSyncStore.isEnabled else { return }

        do {
            _ = try await TimeMdCloudKitSyncService.shared.pushToday()
        } catch {
            NSLog("[TimeMdCloudSync] Push failed: \(error.localizedDescription)")
        }
    }

    func importTodayIfEnabled() async {
        guard TimeMdCloudSyncStore.isEnabled else { return }

        do {
            let snapshots = try await TimeMdCloudKitSyncService.shared.fetchSnapshots()
            _ = try TimeMdCloudSyncSnapshotImporter.importSnapshots(snapshots)
        } catch {
            NSLog("[TimeMdCloudSync] Import failed: \(error.localizedDescription)")
        }
    }
}
