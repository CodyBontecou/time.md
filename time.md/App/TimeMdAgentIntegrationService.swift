import Foundation

/// App-side bridge for the bundled headless vNext tracker.
///
/// `timemd-agent` owns LaunchAgent install/uninstall so the same behavior is
/// available from the UI, Terminal, and future CLI. This service only locates
/// the bundled tool, asks it for machine-readable status, and invokes its
/// lifecycle commands.
@MainActor
final class TimeMdAgentIntegrationService {
    static let shared = TimeMdAgentIntegrationService()

    enum Status: Equatable {
        case missingBinary
        case notInstalled
        case installedStopped
        case running
        case unknown(message: String)
    }

    struct StatusSnapshot: Equatable {
        var status: Status
        var plistPath: String?
        var databasePath: String?
        var sharedPause: SharedPauseSnapshot? = nil
        var heartbeat: AgentHeartbeatSnapshot? = nil
    }

    struct SharedPauseSnapshot: Equatable {
        var isPaused: Bool
        var effective: Bool
        var reason: String?
        var resumeAt: String?
        var remainingSeconds: Double?
    }

    struct AgentHeartbeatSnapshot: Equatable {
        var present: Bool
        var fresh: Bool
        var processAlive: Bool
        var pid: Int?
        var state: String?
        var updatedAt: String?
        var ageSeconds: Double?
        var launchedByLaunchd: Bool
    }

    nonisolated static let launchAgentLabel = "com.bontecou.time.md.agent"

    private init() {}

    var bundledBinaryPath: String? {
        guard let resourceURL = Bundle.main.resourceURL else { return nil }
        let url = resourceURL.appendingPathComponent("timemd-agent")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url.path
    }

    func status() -> StatusSnapshot {
        guard bundledBinaryPath != nil else {
            return StatusSnapshot(status: .missingBinary, plistPath: nil, databasePath: nil)
        }

        do {
            let output = try runAgent(["status"])
            guard let data = output.data(using: .utf8),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return StatusSnapshot(status: .unknown(message: "Unable to parse timemd-agent status output."), plistPath: nil, databasePath: nil)
            }

            let installed = json["launch_agent_installed"] as? Bool ?? false
            let loaded = json["launch_agent_loaded"] as? Bool ?? false
            let status: Status = !installed ? .notInstalled : (loaded ? .running : .installedStopped)
            return StatusSnapshot(
                status: status,
                plistPath: json["launch_agent_plist"] as? String,
                databasePath: json["database_path"] as? String,
                sharedPause: parseSharedPause(json["shared_pause_state"] as? [String: Any]),
                heartbeat: parseHeartbeat(json["agent_heartbeat"] as? [String: Any])
            )
        } catch {
            return StatusSnapshot(status: .unknown(message: error.localizedDescription), plistPath: nil, databasePath: nil)
        }
    }

    func install() throws {
        _ = try runAgent(["install"])
    }

    func uninstall() throws {
        _ = try runAgent(["uninstall"])
    }

    func start() throws {
        _ = try runAgent(["start"])
    }

    func stop() throws {
        _ = try runAgent(["stop"])
    }

    func restart() throws {
        _ = try runAgent(["restart"])
    }

    func reloadConfiguration() throws {
        _ = try runAgent(["reload"])
    }

    func pause(minutes: Int = 30) throws {
        _ = try runAgent(["pause", "--minutes", String(minutes)])
    }

    func resume() throws {
        _ = try runAgent(["resume"])
    }

    private func parseSharedPause(_ json: [String: Any]?) -> SharedPauseSnapshot? {
        guard let json else { return nil }
        return SharedPauseSnapshot(
            isPaused: json["is_paused"] as? Bool ?? false,
            effective: json["effective"] as? Bool ?? false,
            reason: json["reason"] as? String,
            resumeAt: json["resume_at"] as? String,
            remainingSeconds: json["remaining_seconds"] as? Double
        )
    }

    private func parseHeartbeat(_ json: [String: Any]?) -> AgentHeartbeatSnapshot? {
        guard let json else { return nil }
        return AgentHeartbeatSnapshot(
            present: json["present"] as? Bool ?? false,
            fresh: json["fresh"] as? Bool ?? false,
            processAlive: json["process_alive"] as? Bool ?? false,
            pid: json["pid"] as? Int,
            state: json["state"] as? String,
            updatedAt: json["updated_at"] as? String,
            ageSeconds: json["age_seconds"] as? Double,
            launchedByLaunchd: json["launched_by_launchd"] as? Bool ?? false
        )
    }

    @discardableResult
    private func runAgent(_ arguments: [String]) throws -> String {
        guard let bundledBinaryPath else {
            throw TimeMdAgentIntegrationError.missingBinary
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: bundledBinaryPath)
        process.arguments = arguments

        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        try process.run()
        process.waitUntilExit()

        let stdout = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            throw TimeMdAgentIntegrationError.commandFailed(stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return stdout
    }
}

enum TimeMdAgentIntegrationError: LocalizedError {
    case missingBinary
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingBinary:
            return "The bundled timemd-agent binary was not found. Rebuild or reinstall time.md."
        case .commandFailed(let message):
            return message.isEmpty ? "timemd-agent command failed." : message
        }
    }
}
