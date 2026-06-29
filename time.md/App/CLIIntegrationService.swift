import Foundation

/// Installs the bundled time.md command-line helper into a user-writable PATH
/// directory. The app bundle ships the executable as `timemd`.
@MainActor
final class CLIIntegrationService {
    static let shared = CLIIntegrationService()

    enum InstallStatus: Equatable {
        case missingBinary
        case notInstalled
        case installed
        case conflict(path: String)
    }

    nonisolated static let command = "timemd"

    private init() {}

    var bundledBinaryPath: String? {
        guard let resourceURL = Bundle.main.resourceURL else { return nil }
        let url = resourceURL.appendingPathComponent(Self.command)
        guard FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url.path
    }

    var bundledSkillsDirectory: URL? {
        guard let resourceURL = Bundle.main.resourceURL else { return nil }
        let url = resourceURL.appendingPathComponent("skills", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return url
    }

    var installDirectory: URL {
        realHomeDirectory().appendingPathComponent(".local/bin", isDirectory: true)
    }

    var commandPath: URL {
        installDirectory.appendingPathComponent(Self.command)
    }

    var pathSnippet: String {
        "echo 'export PATH=\"$HOME/.local/bin:$PATH\"' >> ~/.zshrc && source ~/.zshrc"
    }

    func agentSkillsInstallPrompt(skillsDirectory: URL) -> String {
        """
        I use time.md and want you to install its agent skills for future CLI-based screen-time analysis.

        The bundled skills folder is:
        \(skillsDirectory.path)

        Please inspect that folder, read skills/README.md and each SKILL.md, then install or symlink the skill directories into the appropriate skills/custom-instructions location for this agent environment. Keep the skills agent-agnostic, preserve the folder names, and do not modify the original files inside the time.md app bundle. After installing, tell me where you placed them and how I can verify they are available.
        """
    }

    var isInstallDirectoryOnPATH: Bool {
        let installPath = installDirectory.standardizedFileURL.path
        let pathEntries = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { String($0) }
        return pathEntries.contains { entry in
            URL(fileURLWithPath: (entry as NSString).expandingTildeInPath)
                .standardizedFileURL
                .path == installPath
        }
    }

    func status() -> InstallStatus {
        guard bundledBinaryPath != nil else { return .missingBinary }

        switch linkState(at: commandPath) {
        case .missing:
            return .notInstalled
        case .owned:
            return .installed
        case .conflict:
            return .conflict(path: commandPath.path)
        }
    }

    func install() throws {
        guard let bundledBinaryPath else {
            throw CLIInstallError.missingBinary
        }

        try FileManager.default.createDirectory(
            at: installDirectory,
            withIntermediateDirectories: true
        )

        switch linkState(at: commandPath) {
        case .missing:
            break
        case .owned:
            try FileManager.default.removeItem(at: commandPath)
        case .conflict:
            throw CLIInstallError.conflict(path: commandPath.path)
        }

        try FileManager.default.createSymbolicLink(
            at: commandPath,
            withDestinationURL: URL(fileURLWithPath: bundledBinaryPath)
        )
    }

    func uninstall() throws {
        switch linkState(at: commandPath) {
        case .missing:
            return
        case .owned:
            try FileManager.default.removeItem(at: commandPath)
        case .conflict:
            throw CLIInstallError.conflict(path: commandPath.path)
        }
    }

    private enum LinkState {
        case missing
        case owned
        case conflict
    }

    private func linkState(at url: URL) -> LinkState {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .missing
        }

        guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else {
            return .conflict
        }

        let resolvedDestination: String
        if destination.hasPrefix("/") {
            resolvedDestination = destination
        } else {
            resolvedDestination = url.deletingLastPathComponent().appendingPathComponent(destination).path
        }

        let standardizedDestinationURL = URL(fileURLWithPath: resolvedDestination).standardizedFileURL
        let currentBinary = bundledBinaryPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        if standardizedDestinationURL.path == currentBinary {
            return .owned
        }

        return .conflict
    }
}

enum CLIInstallError: LocalizedError {
    case missingBinary
    case conflict(path: String)

    var errorDescription: String? {
        switch self {
        case .missingBinary:
            return "The bundled timemd binary was not found. Rebuild or reinstall time.md."
        case .conflict(let path):
            return "A different file already exists at \(path). Remove it or choose a different install location."
        }
    }
}
