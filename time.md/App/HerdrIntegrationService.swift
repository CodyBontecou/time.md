import Foundation

struct HerdrCommandResult: Sendable, Equatable {
    let succeeded: Bool
    let output: String
}

final class HerdrIntegrationService {
    static let shared = HerdrIntegrationService()

    let pluginID = "local.herdr-telemetry-bridge"
    let localPluginPath = "/Users/codybontecou/dev/herdr-telemetry-bridge"
    let daemonCommand = "herdr plugin pane open --plugin local.herdr-telemetry-bridge --entrypoint daemon --placement split"

    private init() {}

    var isIntegrationEnabled: Bool {
        FeatureFlags.default.enableHerdrIntegration
    }

    var herdrExecutablePath: String? {
        guard isIntegrationEnabled else { return nil }
        return findExecutable(named: "herdr")
    }

    var isHerdrAvailable: Bool {
        herdrExecutablePath != nil
    }

    var localPluginSourceExists: Bool {
        isIntegrationEnabled && FileManager.default.fileExists(atPath: localPluginPath)
    }

    func configureForTimeMd(enabled: Bool, startDaemon: Bool) async -> HerdrCommandResult {
        guard isIntegrationEnabled else { return disabledInBuildResult }
        guard isHerdrAvailable else {
            return HerdrCommandResult(
                succeeded: false,
                output: "Herdr was not found in PATH. time.md will keep the preference, but Herdr cannot be configured automatically."
            )
        }

        let setup = await setupPlugin()
        guard setup.succeeded else { return setup }

        let configPatch = await patchPluginConfig(enabled: enabled)
        guard configPatch.succeeded else { return configPatch }

        return HerdrCommandResult(
            succeeded: true,
            output: enabled ? "Herdr telemetry is configured. time.md will collect snapshots in the background." : "Herdr telemetry consumption is off in time.md. The Herdr bridge config was also set to disabled for future starts."
        )
    }

    func setupPlugin() async -> HerdrCommandResult {
        guard isIntegrationEnabled else { return disabledInBuildResult }
        guard isHerdrAvailable else {
            return HerdrCommandResult(
                succeeded: false,
                output: "Herdr was not found in PATH. Install Herdr or add it to PATH, then try again."
            )
        }

        let link = await runHerdr(arguments: ["plugin", "link", localPluginPath], timeoutSeconds: 20)
        guard link.succeeded else { return link }

        let initConfig = await runHerdr(
            arguments: ["plugin", "action", "invoke", "\(pluginID).init-time-md-config"],
            timeoutSeconds: 20
        )
        guard initConfig.succeeded else { return initConfig }

        return HerdrCommandResult(
            succeeded: true,
            output: [link.output, initConfig.output]
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n")
        )
    }

    func emitSnapshot() async -> HerdrCommandResult {
        guard isIntegrationEnabled else { return disabledInBuildResult }
        guard isHerdrAvailable else {
            return HerdrCommandResult(
                succeeded: false,
                output: "Herdr was not found in PATH."
            )
        }

        return await runHerdr(
            arguments: ["plugin", "action", "invoke", "\(pluginID).snapshot"],
            timeoutSeconds: 20
        )
    }

    func openDaemonPane() async -> HerdrCommandResult {
        guard isIntegrationEnabled else { return disabledInBuildResult }
        guard isHerdrAvailable else {
            return HerdrCommandResult(
                succeeded: false,
                output: "Herdr was not found in PATH. Start the daemon manually from a shell that can run `herdr`, or add Herdr to PATH."
            )
        }

        return await runHerdr(
            arguments: ["plugin", "pane", "open", "--plugin", pluginID, "--entrypoint", "daemon", "--placement", "split"],
            timeoutSeconds: 20
        )
    }

    private var disabledInBuildResult: HerdrCommandResult {
        HerdrCommandResult(
            succeeded: false,
            output: "Herdr integration is disabled in this build. Use a Debug build to work on it locally."
        )
    }

    private func patchPluginConfig(enabled: Bool) async -> HerdrCommandResult {
        guard isIntegrationEnabled else { return disabledInBuildResult }
        let dirResult = await runHerdr(arguments: ["plugin", "config-dir", pluginID], timeoutSeconds: 10)
        guard dirResult.succeeded else { return dirResult }

        let configDirectory = dirResult.output
            .split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .last { !$0.isEmpty } ?? ""
        guard !configDirectory.isEmpty else {
            return HerdrCommandResult(succeeded: false, output: "Herdr did not return a plugin config directory.")
        }

        return await Task.detached(priority: .utility) {
            let configURL = URL(fileURLWithPath: (configDirectory as NSString).expandingTildeInPath)
                .appendingPathComponent("config.json")
            do {
                var payload: [String: Any] = [:]
                if FileManager.default.fileExists(atPath: configURL.path) {
                    let data = try Data(contentsOf: configURL)
                    payload = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                }
                payload["enabled"] = enabled
                // time.md's built-in dashboard only needs aggregate metadata. Keep this
                // privacy-first and lightweight even if an older Herdr config opted into
                // raw transcript export.
                payload["redactTraceText"] = true
                payload["includeRawTranscripts"] = false
                payload["includeRawHerdrEvents"] = false
                payload["includeAgentSnapshots"] = false
                payload["includeTraceSummaries"] = false
                payload["includeSnapshotEvents"] = false
                payload["emitActiveFocusIntervalsOnSnapshot"] = true
                payload["sinks"] = [[
                    "type": "ndjson",
                    "path": "~/Library/Application Support/time.md/herdr-telemetry/events.ndjson"
                ]]

                let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
                try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: configURL, options: .atomic)
                return HerdrCommandResult(succeeded: true, output: "Updated Herdr plugin config at \(configURL.path).")
            } catch {
                return HerdrCommandResult(succeeded: false, output: "Could not update Herdr plugin config: \(error.localizedDescription)")
            }
        }.value
    }

    private func runHerdr(arguments: [String], timeoutSeconds: TimeInterval) async -> HerdrCommandResult {
        guard isIntegrationEnabled else { return disabledInBuildResult }
        guard let executable = herdrExecutablePath else {
            return HerdrCommandResult(succeeded: false, output: "Herdr was not found in PATH.")
        }

        return await Task.detached(priority: .utility) {
            Self.runProcess(executable: executable, arguments: arguments, timeoutSeconds: timeoutSeconds)
        }.value
    }

    private func findExecutable(named name: String) -> String? {
        var entries = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        entries.append(contentsOf: ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"])

        for entry in entries {
            let path = URL(fileURLWithPath: (entry as NSString).expandingTildeInPath)
                .appendingPathComponent(name)
                .path
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        timeoutSeconds: TimeInterval
    ) -> HerdrCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice

        var environment = ProcessInfo.processInfo.environment
        environment["NO_COLOR"] = "1"
        environment["TERM"] = "dumb"
        if environment["PATH"]?.isEmpty ?? true {
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        }
        process.environment = environment

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            return HerdrCommandResult(succeeded: false, output: error.localizedDescription)
        }

        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            process.waitUntilExit()
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            process.terminate()
            return HerdrCommandResult(
                succeeded: false,
                output: "`herdr \(arguments.joined(separator: " "))` timed out after \(Int(timeoutSeconds)) seconds."
            )
        }

        let stdout = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let combined = [stdout, stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let command = "herdr \(arguments.joined(separator: " "))"

        if process.terminationStatus == 0 {
            return HerdrCommandResult(succeeded: true, output: combined.isEmpty ? "Ran `\(command)` successfully." : combined)
        }
        return HerdrCommandResult(
            succeeded: false,
            output: combined.isEmpty ? "`\(command)` exited with status \(process.terminationStatus)." : combined
        )
    }
}
