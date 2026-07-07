import Foundation
import ExportKit
import Security

// MARK: - External API Export Models

enum ExportDeliveryKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case localFolder
    case externalAPI

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .localFolder: return String(localized: "Local Folder")
        case .externalAPI: return String(localized: "External API")
        }
    }

    var systemImage: String {
        switch self {
        case .localFolder: return "folder"
        case .externalAPI: return "network"
        }
    }
}

enum ExportDeliveryDestination: Codable, Equatable, Sendable {
    case localFolder(path: String?)
    case externalAPI(ExternalAPIExportDestination)

    var kind: ExportDeliveryKind {
        switch self {
        case .localFolder: return .localFolder
        case .externalAPI: return .externalAPI
        }
    }

    var localFolderPath: String? {
        if case .localFolder(let path) = self { return path }
        return nil
    }

    var externalAPI: ExternalAPIExportDestination? {
        if case .externalAPI(let destination) = self { return destination }
        return nil
    }
}

enum ExternalAPIHTTPMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"

    var id: String { rawValue }
}

enum ExternalAPIBodyMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case jsonEnvelope
    case rawContent

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .jsonEnvelope: return String(localized: "JSON Envelope")
        case .rawContent: return String(localized: "Raw Export Body")
        }
    }

    var description: String {
        switch self {
        case .jsonEnvelope:
            return String(localized: "Wraps the export with filename, format, schema, and content metadata.")
        case .rawContent:
            return String(localized: "Sends only the rendered CSV/JSON/YAML/Markdown body.")
        }
    }
}

enum ExternalAPIAuthMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case bearerToken
    case apiKeyHeader

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return String(localized: "No Auth")
        case .bearerToken: return String(localized: "Bearer Token")
        case .apiKeyHeader: return String(localized: "API Key Header")
        }
    }

    var requiresSecret: Bool {
        switch self {
        case .none: return false
        case .bearerToken, .apiKeyHeader: return true
        }
    }
}

struct ExternalAPIHeaderField: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    var name: String
    var value: String
    var isEnabled: Bool = true

    init(id: UUID = UUID(), name: String = "", value: String = "", isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.value = value
        self.isEnabled = isEnabled
    }
}

struct ExternalAPIExportDestination: Codable, Equatable, Sendable {
    var endpointURLString: String
    var method: ExternalAPIHTTPMethod
    var authMode: ExternalAPIAuthMode
    var apiKeyHeaderName: String
    var bodyMode: ExternalAPIBodyMode
    var customHeaders: [ExternalAPIHeaderField]
    var timeoutSeconds: TimeInterval
    var retryCount: Int
    var allowInsecureHTTP: Bool
    var credentialID: String

    init(
        endpointURLString: String = "",
        method: ExternalAPIHTTPMethod = .post,
        authMode: ExternalAPIAuthMode = .none,
        apiKeyHeaderName: String = "X-API-Key",
        bodyMode: ExternalAPIBodyMode = .jsonEnvelope,
        customHeaders: [ExternalAPIHeaderField] = [],
        timeoutSeconds: TimeInterval = 30,
        retryCount: Int = 2,
        allowInsecureHTTP: Bool = false,
        credentialID: String = UUID().uuidString
    ) {
        self.endpointURLString = endpointURLString
        self.method = method
        self.authMode = authMode
        self.apiKeyHeaderName = apiKeyHeaderName
        self.bodyMode = bodyMode
        self.customHeaders = customHeaders
        self.timeoutSeconds = timeoutSeconds
        self.retryCount = retryCount
        self.allowInsecureHTTP = allowInsecureHTTP
        self.credentialID = credentialID
    }

    var trimmedEndpointURLString: String {
        endpointURLString.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var endpointURL: URL? {
        URL(string: trimmedEndpointURLString)
    }

    var sanitizedRetryCount: Int {
        max(0, min(retryCount, 5))
    }

    var sanitizedTimeoutSeconds: TimeInterval {
        max(5, min(timeoutSeconds, 120))
    }

    var displayEndpoint: String {
        guard !trimmedEndpointURLString.isEmpty else { return String(localized: "No endpoint configured") }
        return trimmedEndpointURLString
    }

    func validatingForSave() throws -> ExternalAPIExportDestination {
        var copy = self
        copy.endpointURLString = trimmedEndpointURLString
        copy.apiKeyHeaderName = apiKeyHeaderName.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.customHeaders = customHeaders
            .map { header in
                ExternalAPIHeaderField(
                    id: header.id,
                    name: header.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    value: header.value.trimmingCharacters(in: .whitespacesAndNewlines),
                    isEnabled: header.isEnabled
                )
            }
            .filter { !$0.name.isEmpty || !$0.value.isEmpty }
        _ = try ExternalAPIExportRequestBuilder.validatedEndpointURL(for: copy)
        if copy.authMode == .apiKeyHeader, copy.apiKeyHeaderName.isEmpty {
            throw ExternalAPIExportError.invalidConfiguration("API key header name is required.")
        }
        return copy
    }
}

struct ExportDeliveryResult: Equatable, Sendable {
    var kind: ExportDeliveryKind
    var filename: String
    var format: ExportFormat
    var bytesDelivered: Int
    var localURL: URL?
    var endpointURL: URL?
    var statusCode: Int?
    var responseIdentifier: String?
    var responseBodyPreview: String?

    static func local(url: URL, format: ExportFormat, bytes: Int) -> ExportDeliveryResult {
        ExportDeliveryResult(
            kind: .localFolder,
            filename: url.lastPathComponent,
            format: format,
            bytesDelivered: bytes,
            localURL: url,
            endpointURL: nil,
            statusCode: nil,
            responseIdentifier: nil,
            responseBodyPreview: nil
        )
    }

    static func remote(
        file: PlannedExportFile,
        format: ExportFormat,
        endpointURL: URL,
        response: ExternalAPIExportResponse
    ) -> ExportDeliveryResult {
        ExportDeliveryResult(
            kind: .externalAPI,
            filename: (file.relativePath as NSString).lastPathComponent,
            format: format,
            bytesDelivered: response.bytesSent,
            localURL: nil,
            endpointURL: endpointURL,
            statusCode: response.statusCode,
            responseIdentifier: response.responseIdentifier,
            responseBodyPreview: response.bodyPreview
        )
    }

    var summaryTitle: String {
        switch kind {
        case .localFolder: return String(localized: "Export Complete")
        case .externalAPI: return String(localized: "Export Delivered")
        }
    }

    var summaryDetail: String {
        switch kind {
        case .localFolder:
            return filename
        case .externalAPI:
            let status = statusCode.map { "HTTP \($0)" } ?? String(localized: "Delivered")
            if let responseIdentifier, !responseIdentifier.isEmpty {
                return "\(status) · \(responseIdentifier)"
            }
            return status
        }
    }
}

struct ExternalAPIExportResponse: Equatable, Sendable {
    var statusCode: Int
    var bytesSent: Int
    var responseIdentifier: String?
    var bodyPreview: String?
    var headers: [String: String]
}

enum ExternalAPIExportError: LocalizedError, Equatable {
    case invalidConfiguration(String)
    case invalidEndpoint(String)
    case insecureEndpoint(URL)
    case missingCredential(ExternalAPIAuthMode)
    case invalidHeader(String)
    case requestFailed(statusCode: Int, responsePreview: String?)
    case transport(String)
    case keychain(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message):
            return message
        case .invalidEndpoint(let value):
            return "External API endpoint is invalid: \(value)"
        case .insecureEndpoint(let url):
            return "External API endpoint must use HTTPS: \(url.absoluteString)"
        case .missingCredential(let mode):
            return "A saved \(mode.displayName.lowercased()) secret is required before exporting to this API."
        case .invalidHeader(let message):
            return "External API header is invalid: \(message)"
        case .requestFailed(let statusCode, let responsePreview):
            if let responsePreview, !responsePreview.isEmpty {
                return "External API returned HTTP \(statusCode): \(responsePreview)"
            }
            return "External API returned HTTP \(statusCode)."
        case .transport(let message):
            return "External API request failed: \(message)"
        case .keychain(let message):
            return message
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .insecureEndpoint:
            return "Use an HTTPS endpoint. HTTP is only intended for local development/test configurations."
        case .missingCredential:
            return "Paste the secret in Destination → External API and save it to Keychain."
        case .requestFailed:
            return "Check the endpoint, authentication, and server logs, then try again."
        default:
            return nil
        }
    }
}

// MARK: - External API Request Building

struct ExternalAPIExportRequestBuilder {
    static let userAgent = "time.md Exporter"

    static func buildRequest(
        file: PlannedExportFile,
        destination: ExternalAPIExportDestination,
        credential: String?,
        isTest: Bool = false
    ) throws -> URLRequest {
        let url = try validatedEndpointURL(for: destination)
        var request = URLRequest(url: url, timeoutInterval: destination.sanitizedTimeoutSeconds)
        request.httpMethod = destination.method.rawValue
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue((file.relativePath as NSString).lastPathComponent, forHTTPHeaderField: "X-time-md-Filename")
        request.setValue(file.format?.id ?? "unknown", forHTTPHeaderField: "X-time-md-Format")
        request.setValue(String(ExportSchema.currentVersion), forHTTPHeaderField: "X-time-md-Schema-Version")
        request.setValue(stableIdempotencyKey(for: file, isTest: isTest), forHTTPHeaderField: "Idempotency-Key")
        if isTest {
            request.setValue("true", forHTTPHeaderField: "X-time-md-Test")
        }

        for header in destination.customHeaders where header.isEnabled {
            let name = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = header.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            guard isAllowedHeaderName(name) else {
                throw ExternalAPIExportError.invalidHeader("\(name) is not a valid HTTP header name.")
            }
            guard isAllowedHeaderValue(value) else {
                throw ExternalAPIExportError.invalidHeader("\(name) contains a newline, which is not allowed.")
            }
            guard !isReservedSecretHeader(name) else {
                throw ExternalAPIExportError.invalidHeader("Use the Auth controls instead of storing \(name) as a custom header.")
            }
            request.setValue(value, forHTTPHeaderField: name)
        }

        switch destination.authMode {
        case .none:
            break
        case .bearerToken:
            guard let credential, !credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ExternalAPIExportError.missingCredential(.bearerToken)
            }
            request.setValue("Bearer \(credential)", forHTTPHeaderField: "Authorization")
        case .apiKeyHeader:
            let headerName = destination.apiKeyHeaderName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isAllowedHeaderName(headerName) else {
                throw ExternalAPIExportError.invalidHeader("API key header name is invalid.")
            }
            guard let credential, !credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ExternalAPIExportError.missingCredential(.apiKeyHeader)
            }
            request.setValue(credential, forHTTPHeaderField: headerName)
        }

        switch destination.bodyMode {
        case .rawContent:
            request.httpBody = Data(file.content.utf8)
            request.setValue(file.contentType ?? file.format?.contentType ?? "text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        case .jsonEnvelope:
            request.httpBody = try JSONSerialization.data(
                withJSONObject: envelope(for: file, isTest: isTest),
                options: [.prettyPrinted, .sortedKeys]
            )
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }

        return request
    }

    static func validatedEndpointURL(for destination: ExternalAPIExportDestination) throws -> URL {
        let raw = destination.trimmedEndpointURLString
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              !scheme.isEmpty,
              url.host != nil else {
            throw ExternalAPIExportError.invalidEndpoint(raw.isEmpty ? String(localized: "missing URL") : raw)
        }

        guard scheme == "https" || (scheme == "http" && destination.allowInsecureHTTP) else {
            throw ExternalAPIExportError.insecureEndpoint(url)
        }

        return url
    }

    static func envelope(for file: PlannedExportFile, isTest: Bool = false) -> [String: Any] {
        [
            "schema_version": ExportSchema.currentVersion,
            "source": "time.md",
            "test": isTest,
            "filename": (file.relativePath as NSString).lastPathComponent,
            "relative_path": file.relativePath,
            "format_id": file.format?.id ?? "unknown",
            "format_name": file.format?.displayName ?? file.displayName ?? "Export",
            "content_type": file.contentType ?? file.format?.contentType ?? "text/plain",
            "byte_count": file.content.utf8.count,
            "content": file.content
        ]
    }

    static func stableIdempotencyKey(for file: PlannedExportFile, isTest: Bool = false) -> String {
        let prefix = isTest ? "timemd-test" : "timemd-export"
        let safeID = file.id
            .replacingOccurrences(of: "[^A-Za-z0-9_.-]", with: "-", options: .regularExpression)
            .prefix(120)
        return "\(prefix)-\(safeID)"
    }

    private static func isAllowedHeaderName(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!#$%&'*+-.^_`|~")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func isAllowedHeaderValue(_ value: String) -> Bool {
        !value.contains("\r") && !value.contains("\n")
    }

    private static func isReservedSecretHeader(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "authorization"
            || lower == "proxy-authorization"
            || lower == "x-api-key"
            || lower == "api-key"
    }
}

// MARK: - External API Client

protocol ExternalAPIExportSending: Sendable {
    func send(
        file: PlannedExportFile,
        destination: ExternalAPIExportDestination,
        credential: String?,
        isTest: Bool
    ) async throws -> ExternalAPIExportResponse
}

struct URLSessionExternalAPIExportClient: ExternalAPIExportSending {
    var session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func send(
        file: PlannedExportFile,
        destination: ExternalAPIExportDestination,
        credential: String?,
        isTest: Bool = false
    ) async throws -> ExternalAPIExportResponse {
        let request = try ExternalAPIExportRequestBuilder.buildRequest(
            file: file,
            destination: destination,
            credential: credential,
            isTest: isTest
        )
        let bytesSent = request.httpBody?.count ?? 0
        let maxAttempts = destination.sanitizedRetryCount + 1
        var lastError: Error?

        for attempt in 1...maxAttempts {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ExternalAPIExportError.transport("The server did not return an HTTP response.")
                }

                if (200...299).contains(http.statusCode) {
                    return ExternalAPIExportResponse(
                        statusCode: http.statusCode,
                        bytesSent: bytesSent,
                        responseIdentifier: responseIdentifier(from: http),
                        bodyPreview: bodyPreview(data),
                        headers: normalizedHeaders(from: http)
                    )
                }

                let error = ExternalAPIExportError.requestFailed(
                    statusCode: http.statusCode,
                    responsePreview: bodyPreview(data)
                )
                guard attempt < maxAttempts, shouldRetry(statusCode: http.statusCode) else { throw error }
                lastError = error
                try await sleepBeforeRetry(attempt: attempt, response: http)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard attempt < maxAttempts, shouldRetry(error: error) else {
                    if let exportError = error as? ExternalAPIExportError { throw exportError }
                    throw ExternalAPIExportError.transport(error.localizedDescription)
                }
                lastError = error
                try await sleepBeforeRetry(attempt: attempt, response: nil)
            }
        }

        if let exportError = lastError as? ExternalAPIExportError { throw exportError }
        throw ExternalAPIExportError.transport(lastError?.localizedDescription ?? "Unknown transport error")
    }

    private func shouldRetry(statusCode: Int) -> Bool {
        statusCode == 408 || statusCode == 425 || statusCode == 429 || (500...599).contains(statusCode)
    }

    private func shouldRetry(error: Error) -> Bool {
        if error is ExternalAPIExportError { return false }
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return true }
        switch nsError.code {
        case NSURLErrorCancelled, NSURLErrorUserCancelledAuthentication:
            return false
        default:
            return true
        }
    }

    private func sleepBeforeRetry(attempt: Int, response: HTTPURLResponse?) async throws {
        if let retryAfter = response?.value(forHTTPHeaderField: "Retry-After"),
           let seconds = TimeInterval(retryAfter), seconds > 0 {
            try await Task.sleep(nanoseconds: UInt64(min(seconds, 10) * 1_000_000_000))
            return
        }
        let delay = min(pow(2.0, Double(attempt - 1)), 8.0)
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
    }

    private func bodyPreview(_ data: Data) -> String? {
        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return nil }
        let singleLine = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return nil }
        return String(singleLine.prefix(500))
    }

    private func responseIdentifier(from response: HTTPURLResponse) -> String? {
        let headers = normalizedHeaders(from: response)
        for key in ["x-request-id", "x-requestid", "request-id", "x-correlation-id", "cf-ray"] {
            if let value = headers[key], !value.isEmpty { return value }
        }
        return nil
    }

    private func normalizedHeaders(from response: HTTPURLResponse) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            guard let key = key as? String else { continue }
            result[key.lowercased()] = String(describing: value)
        }
        return result
    }
}

// MARK: - External API Credentials

protocol ExternalAPIExportCredentialStoring: Sendable {
    func readSecret(credentialID: String) throws -> String?
    func saveSecret(_ secret: String, credentialID: String) throws
    func deleteSecret(credentialID: String) throws
}

final class KeychainExternalAPIExportCredentialStore: ExternalAPIExportCredentialStoring, @unchecked Sendable {
    private let service = "com.bontecou.time.md.export.external-api"

    func readSecret(credentialID: String) throws -> String? {
        try readString(account: credentialID)
    }

    func saveSecret(_ secret: String, credentialID: String) throws {
        try saveString(secret, account: credentialID)
    }

    func deleteSecret(credentialID: String) throws {
        try deleteString(account: credentialID)
    }

    private func readString(account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw ExternalAPIExportError.keychain(keychainMessage(status: status, action: "read"))
        }

        guard let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw ExternalAPIExportError.keychain("Keychain returned unreadable external API credential data.")
        }
        return value
    }

    private func saveString(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        var addQuery = baseQuery(account: account)
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let updateQuery = baseQuery(account: account)
            let attributes: [String: Any] = [kSecValueData as String: data]
            let updateStatus = SecItemUpdate(updateQuery as CFDictionary, attributes as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw ExternalAPIExportError.keychain(keychainMessage(status: updateStatus, action: "update"))
            }
            return
        }

        guard status == errSecSuccess else {
            throw ExternalAPIExportError.keychain(keychainMessage(status: status, action: "save"))
        }
    }

    private func deleteString(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        if status == errSecItemNotFound { return }
        guard status == errSecSuccess else {
            throw ExternalAPIExportError.keychain(keychainMessage(status: status, action: "delete"))
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func keychainMessage(status: OSStatus, action: String) -> String {
        if let message = SecCopyErrorMessageString(status, nil) as String? {
            return "Could not \(action) external API credential in Keychain: \(message)"
        }
        return "Could not \(action) external API credential in Keychain (OSStatus \(status))."
    }
}
