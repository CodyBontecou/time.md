import Foundation

nonisolated enum TimeMdStoragePaths {
    static let applicationDirectoryName = "time.md"
    static let vNextDirectoryName = "vnext"

    static func managedDataDirectory(fileManager: FileManager = .default) throws -> URL {
        guard let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw TimeMdStorageError.unavailableApplicationSupportDirectory
        }

        let directory = applicationSupport
            .appendingPathComponent(applicationDirectoryName, isDirectory: true)
            .appendingPathComponent(vNextDirectoryName, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func dataDirectory(
        for configuration: TimeMdStorageConfiguration,
        fileManager: FileManager = .default
    ) throws -> URL {
        switch configuration.directoryMode {
        case .managed:
            return try managedDataDirectory(fileManager: fileManager)
        case .userSelected:
            guard let path = configuration.customDirectoryPath, !path.isEmpty else {
                return try managedDataDirectory(fileManager: fileManager)
            }
            let directory = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath, isDirectory: true)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        }
    }

    static func databaseURL(
        for configuration: TimeMdStorageConfiguration,
        fileManager: FileManager = .default
    ) throws -> URL {
        try dataDirectory(for: configuration, fileManager: fileManager)
            .appendingPathComponent(configuration.databaseFilename)
    }
}
