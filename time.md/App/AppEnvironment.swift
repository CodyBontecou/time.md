import SwiftUI

struct AppEnvironment: Sendable {
    let mode: AppMode
    let dataService: any ScreenTimeDataServing
    let exportCoordinator: any ExportCoordinating
    let browsingHistoryService: any BrowsingHistoryServing
    let blockingRuleStore: any BlockingRuleStoring
    let blockingHelperStatusProvider: any BlockingHelperStatusProviding
    let featureFlags: FeatureFlags

    static let live: AppEnvironment = {
        let dataService = SQLiteScreenTimeDataService()
        return AppEnvironment(
            mode: .live,
            dataService: dataService,
            exportCoordinator: ExportCoordinator(dataService: dataService),
            browsingHistoryService: SQLiteBrowsingHistoryService(),
            blockingRuleStore: LiveBlockingRuleStore(),
            blockingHelperStatusProvider: LiveBlockingHelperStatusProvider(),
            featureFlags: .default
        )
    }()

    static let demo: AppEnvironment = {
        let dataService = DemoScreenTimeDataService()
        return AppEnvironment(
            mode: .demo,
            dataService: dataService,
            exportCoordinator: ExportCoordinator(dataService: dataService),
            browsingHistoryService: DemoBrowsingHistoryService(),
            blockingRuleStore: DemoBlockingRuleStore(),
            blockingHelperStatusProvider: StaticBlockingHelperStatusProvider(
                DomainBlockHelperStatus(
                    installState: .installed,
                    helperVersion: "demo",
                    appVersion: "demo",
                    activeDomains: ["youtube.com"],
                    lastAppliedAt: Date(),
                    lastErrorDescription: nil
                )
            ),
            featureFlags: .default
        )
    }()

    static let preview: AppEnvironment = .demo
}

/// Process-wide singletons for the scheduled-export feature. Lives outside
/// `AppEnvironment` because it owns mutable state and a Timer.
@MainActor
enum ScheduledExportEnvironment {
    static let store = ExportScheduleStore()
    static let runner = ScheduledExportRunner(
        store: store,
        dataService: AppEnvironment.live.dataService
    )
}

private struct AppEnvironmentKey: EnvironmentKey {
    static var defaultValue: AppEnvironment { .preview }
}

extension EnvironmentValues {
    var appEnvironment: AppEnvironment {
        get { self[AppEnvironmentKey.self] }
        set { self[AppEnvironmentKey.self] = newValue }
    }
}
