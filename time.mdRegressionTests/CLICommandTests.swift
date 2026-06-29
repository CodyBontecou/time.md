import XCTest

final class CLICommandTests: XCTestCase {
    func testListCommandsPrintsCatalogWithoutOpeningDatabase() throws {
        let response = try runProcess(arguments: ["list-commands"])

        XCTAssertEqual(response.exitStatus, 0, response.stderr)
        let commands = try XCTUnwrap(response.jsonArray as? [[String: Any]])
        let names = Set(commands.compactMap { $0["name"] as? String })
        XCTAssertTrue(names.contains("get_today"))
        XCTAssertTrue(names.contains("raw_query"))
        XCTAssertFalse(response.stderr.contains("Failed to open database"))
    }

    func testNoArgumentsPrintsHelpWithoutOpeningDatabase() throws {
        let response = try runProcess(arguments: [])

        XCTAssertEqual(response.exitStatus, 0, response.stderr)
        XCTAssertTrue(response.stdout.contains("timemd queries local time.md data"))
        XCTAssertTrue(response.stdout.contains("timemd list-commands"))
        XCTAssertFalse(response.stderr.contains("Failed to open database"))
    }

    func testUnknownCommandReturnsFailure() throws {
        let response = try runProcess(arguments: ["does-not-exist"])

        XCTAssertEqual(response.exitStatus, 1)
        XCTAssertTrue(response.stderr.contains("Unknown command: does-not-exist"))
        XCTAssertTrue(response.stderr.contains("Run `timemd help` for usage."))
    }

    func testBundledAgentSkillsArePackagedWithApp() throws {
        let resources = try XCTUnwrap(Bundle.main.resourceURL)
        let skillsDirectory = resources.appendingPathComponent("skills", isDirectory: true)
        let expectedSkillFiles = [
            "timemd-cli/SKILL.md",
            "timemd-cli-sql/SKILL.md",
            "timemd-cli-reports/SKILL.md",
            "timemd-cli-input/SKILL.md",
            "timemd-cli-troubleshooting/SKILL.md"
        ]

        for relativePath in expectedSkillFiles {
            let url = skillsDirectory.appendingPathComponent(relativePath)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing bundled skill: \(relativePath)")
        }
    }

    private struct CLIRunResponse {
        let stdout: String
        let stderr: String
        let exitStatus: Int32
        let jsonArray: Any?
    }

    private func runProcess(arguments: [String]) throws -> CLIRunResponse {
        let process = Process()
        process.executableURL = try bundledCLIBinaryURL()
        process.arguments = arguments
        process.environment = [:]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        try process.run()
        process.waitUntilExit()

        let stdoutText = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderrText = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let jsonArray: Any?
        if let data = stdoutText.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) {
            jsonArray = object
        } else {
            jsonArray = nil
        }

        return CLIRunResponse(
            stdout: stdoutText,
            stderr: stderrText,
            exitStatus: process.terminationStatus,
            jsonArray: jsonArray
        )
    }

    private func bundledCLIBinaryURL() throws -> URL {
        let fileManager = FileManager.default
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("timemd"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/timemd"),
            Bundle(for: Self.self).bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/timemd")
        ]

        for candidate in candidates.compactMap({ $0 }) where fileManager.isExecutableFile(atPath: candidate.path) {
            return candidate
        }

        throw XCTSkip("Bundled timemd executable was not found in the test host app")
    }
}
