import Foundation

/// File-backed vNext configuration store shared by app, agent, and future CLI.
///
/// The config intentionally lives beside the managed vNext data directory even
/// when the user chooses a custom data directory. That gives the app a stable
/// place to find the pointer to the custom storage location on launch.
nonisolated enum TimeMdTrackingConfigurationStore {
    static let filename = "tracking-config.json"

    static func configurationURL(fileManager: FileManager = .default) throws -> URL {
        try TimeMdStoragePaths.managedDataDirectory(fileManager: fileManager)
            .appendingPathComponent(filename)
    }

    static func load(fileManager: FileManager = .default) -> TimeMdTrackingConfiguration {
        do {
            let url = try configurationURL(fileManager: fileManager)
            guard fileManager.fileExists(atPath: url.path) else {
                return TimeMdTrackingConfiguration()
            }
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            return try decoder.decode(TimeMdTrackingConfiguration.self, from: data)
        } catch {
            NSLog("[TimeMdTrackingConfigurationStore] Falling back to defaults: \(error.localizedDescription)")
            return TimeMdTrackingConfiguration()
        }
    }

    static func save(_ configuration: TimeMdTrackingConfiguration, fileManager: FileManager = .default) throws {
        let url = try configurationURL(fileManager: fileManager)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(configuration)
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }
}
