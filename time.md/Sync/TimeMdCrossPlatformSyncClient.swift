import Foundation

final class TimeMdCrossPlatformSyncClient: @unchecked Sendable {
    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    nonisolated init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 30
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration)
        }
        encoder = JSONEncoder()
        decoder = JSONDecoder()
    }

    func createSpace(apiURL: URL, deviceId: String, platform: String) async throws -> SpaceResponse {
        try TimeMdCrossPlatformEndpoint.validate(apiURL)
        return try await request(
            apiURL: apiURL,
            path: "/v1/spaces",
            method: "POST",
            body: CreateSpaceRequest(deviceId: deviceId, platform: platform),
            configuration: nil,
            response: SpaceResponse.self
        )
    }

    func createPairingToken(configuration: TimeMdCrossPlatformConfiguration) async throws -> PairingTokenResponse {
        try await request(
            apiURL: configuration.apiURL,
            path: "/v1/pairing-tokens",
            method: "POST",
            body: EmptyRequest(),
            configuration: configuration,
            response: PairingTokenResponse.self
        )
    }

    func listDevices(configuration: TimeMdCrossPlatformConfiguration) async throws -> [TimeMdCrossPlatformDevice] {
        let response = try await requestWithoutBody(
            apiURL: configuration.apiURL,
            path: "/v1/devices",
            method: "GET",
            configuration: configuration,
            response: DevicesResponse.self
        )
        return response.devices
    }

    func upload(
        _ envelope: TimeMdEncryptedDailySnapshotEnvelope,
        configuration: TimeMdCrossPlatformConfiguration
    ) async throws {
        _ = try await request(
            apiURL: configuration.apiURL,
            path: "/v1/snapshots/\(envelope.localDay)",
            method: "PUT",
            body: envelope,
            configuration: configuration,
            response: UpsertResponse.self
        )
    }

    func fetch(
        localDay: String,
        configuration: TimeMdCrossPlatformConfiguration
    ) async throws -> [TimeMdEncryptedDailySnapshotEnvelope] {
        let response = try await requestWithoutBody(
            apiURL: configuration.apiURL,
            path: "/v1/snapshots/\(localDay)",
            method: "GET",
            configuration: configuration,
            response: SnapshotsResponse.self
        )
        return response.snapshots
    }

    func revokeDevice(
        deviceId: String,
        configuration: TimeMdCrossPlatformConfiguration
    ) async throws {
        var request = try makeRequest(
            apiURL: configuration.apiURL,
            path: "/v1/devices/\(deviceId)",
            method: "DELETE",
            configuration: configuration
        )
        request.httpBody = nil
        let (data, response) = try await session.data(for: request)
        try validateHTTP(response: response, data: data)
    }

    func deleteSpace(configuration: TimeMdCrossPlatformConfiguration) async throws {
        var request = try makeRequest(
            apiURL: configuration.apiURL,
            path: "/v1/spaces/current",
            method: "DELETE",
            configuration: configuration
        )
        request.httpBody = nil
        let (data, response) = try await session.data(for: request)
        try validateHTTP(response: response, data: data)
    }

    private func request<Body: Encodable, Response: Decodable>(
        apiURL: URL,
        path: String,
        method: String,
        body: Body,
        configuration: TimeMdCrossPlatformConfiguration?,
        response: Response.Type
    ) async throws -> Response {
        var urlRequest = try makeRequest(
            apiURL: apiURL,
            path: path,
            method: method,
            configuration: configuration
        )
        urlRequest.httpBody = try encoder.encode(body)
        let (data, urlResponse) = try await session.data(for: urlRequest)
        try validateHTTP(response: urlResponse, data: data)
        guard let decoded = try? decoder.decode(Response.self, from: data) else {
            throw TimeMdCrossPlatformSyncError.invalidResponse
        }
        return decoded
    }

    private func requestWithoutBody<Response: Decodable>(
        apiURL: URL,
        path: String,
        method: String,
        configuration: TimeMdCrossPlatformConfiguration,
        response: Response.Type
    ) async throws -> Response {
        let urlRequest = try makeRequest(
            apiURL: apiURL,
            path: path,
            method: method,
            configuration: configuration
        )
        let (data, urlResponse) = try await session.data(for: urlRequest)
        try validateHTTP(response: urlResponse, data: data)
        guard let decoded = try? decoder.decode(Response.self, from: data) else {
            throw TimeMdCrossPlatformSyncError.invalidResponse
        }
        return decoded
    }

    private func makeRequest(
        apiURL: URL,
        path: String,
        method: String,
        configuration: TimeMdCrossPlatformConfiguration?
    ) throws -> URLRequest {
        try TimeMdCrossPlatformEndpoint.validate(apiURL)
        guard var components = URLComponents(url: apiURL, resolvingAgainstBaseURL: false) else {
            throw TimeMdCrossPlatformSyncError.invalidEndpoint
        }
        components.path = path
        guard let url = components.url else {
            throw TimeMdCrossPlatformSyncError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let configuration {
            request.setValue("Bearer \(configuration.credential)", forHTTPHeaderField: "Authorization")
            request.setValue(configuration.spaceId, forHTTPHeaderField: "X-TimeMD-Space-ID")
            request.setValue(configuration.deviceId, forHTTPHeaderField: "X-TimeMD-Device-ID")
        }
        return request
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let response = response as? HTTPURLResponse else {
            throw TimeMdCrossPlatformSyncError.invalidResponse
        }
        guard (200..<300).contains(response.statusCode) else {
            let serverError = try? decoder.decode(ServerError.self, from: data)
            throw TimeMdCrossPlatformSyncError.requestFailed(
                response.statusCode,
                serverError?.message ?? serverError?.error?.message ?? ""
            )
        }
    }
}

extension TimeMdCrossPlatformSyncClient {
    struct SpaceResponse: Codable, Sendable {
        var spaceId: String
        var deviceId: String
        var credential: String
    }

    struct PairingTokenResponse: Codable, Sendable {
        var pairingToken: String
        var expiresAt: String
    }
}

private struct CreateSpaceRequest: Codable {
    var deviceId: String
    var platform: String
}

private struct EmptyRequest: Codable {}

private struct DevicesResponse: Codable {
    var devices: [TimeMdCrossPlatformDevice]
}

private struct SnapshotsResponse: Codable {
    var snapshots: [TimeMdEncryptedDailySnapshotEnvelope]
}

private struct UpsertResponse: Codable {
    var stored: Bool
}

private struct ServerError: Codable {
    struct Detail: Codable {
        var code: String?
        var message: String?
    }

    var error: Detail?
    var message: String?
}
