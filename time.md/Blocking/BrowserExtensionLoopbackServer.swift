import Foundation
import Network

/// Minimal local-only HTTP endpoint used by the Chromium, Firefox, and Safari
/// browser extensions. It intentionally exposes ingestion only; browser history
/// can never be read back over this transport.
actor BrowserExtensionLoopbackServer {
    static let shared = BrowserExtensionLoopbackServer()
    static let defaultPort: UInt16 = 52_781

    private let port: UInt16
    private let processor: BrowserExtensionEventProcessor
    private let networkQueue = DispatchQueue(label: "time.md.browser-extension-loopback", qos: .utility)
    private var listener: NWListener?

    init(
        port: UInt16 = BrowserExtensionLoopbackServer.defaultPort,
        processor: BrowserExtensionEventProcessor = BrowserExtensionEventProcessor()
    ) {
        self.port = port
        self.processor = processor
    }

    var endpointDescription: String {
        "http://127.0.0.1:\(port)/v1/url-access"
    }

    func start() throws {
        guard listener == nil else { return }
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            throw BrowserExtensionLoopbackError.invalidPort
        }

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: endpointPort
        )

        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                PerformanceTrace.event("Browser extension loopback ready on 127.0.0.1:\(endpointPort.rawValue)")
            case .failed(let error):
                NSLog("[BrowserExtensionLoopback] Listener failed: \(error.localizedDescription)")
            default:
                break
            }
        }
        self.listener = listener
        listener.start(queue: networkQueue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        connection.stateUpdateHandler = { state in
            if case .failed = state {
                connection.cancel()
            }
        }
        connection.start(queue: networkQueue)
        receiveRequest(on: connection, accumulated: Data())
    }

    private func receiveRequest(on connection: NWConnection, accumulated: Data) {
        connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: BrowserExtensionHTTPRequest.maximumRequestBytes
        ) { [weak self] data, _, isComplete, error in
            Task {
                await self?.received(
                    data: data,
                    isComplete: isComplete,
                    error: error,
                    on: connection,
                    accumulated: accumulated
                )
            }
        }
    }

    private func received(
        data: Data?,
        isComplete: Bool,
        error: NWError?,
        on connection: NWConnection,
        accumulated: Data
    ) async {
        if error != nil {
            connection.cancel()
            return
        }

        var buffer = accumulated
        if let data { buffer.append(data) }
        if buffer.count > BrowserExtensionHTTPRequest.maximumRequestBytes {
            sendError(statusCode: 413, reason: "Request is too large.", origin: nil, on: connection)
            return
        }

        switch BrowserExtensionHTTPRequest.parse(buffer) {
        case .incomplete:
            if isComplete {
                sendError(statusCode: 400, reason: "Incomplete HTTP request.", origin: nil, on: connection)
            } else {
                receiveRequest(on: connection, accumulated: buffer)
            }

        case .failure(let statusCode, let reason, let origin):
            sendError(statusCode: statusCode, reason: reason, origin: origin, on: connection)

        case .request(let request):
            await handle(request, on: connection)
        }
    }

    private func handle(_ request: BrowserExtensionHTTPRequest, on connection: NWConnection) async {
        guard isAllowedHost(request.headers["host"]) else {
            sendError(statusCode: 403, reason: "Loopback Host header required.", origin: nil, on: connection)
            return
        }
        guard let origin = request.headers["origin"], isAllowedExtensionOrigin(origin) else {
            sendError(statusCode: 403, reason: "Supported browser extension origin required.", origin: nil, on: connection)
            return
        }
        guard request.path == "/v1/url-access" else {
            sendError(statusCode: 404, reason: "Unknown endpoint.", origin: origin, on: connection)
            return
        }

        if request.method == "OPTIONS" {
            send(
                statusCode: 204,
                body: Data(),
                contentType: "application/json",
                origin: origin,
                additionalHeaders: [
                    "Access-Control-Allow-Methods": "POST, OPTIONS",
                    "Access-Control-Allow-Headers": "Content-Type, X-TimeMd-Protocol",
                    "Access-Control-Allow-Private-Network": "true",
                    "Access-Control-Max-Age": "600"
                ],
                on: connection
            )
            return
        }

        guard request.method == "POST" else {
            sendError(statusCode: 405, reason: "Only POST is supported.", origin: origin, on: connection)
            return
        }
        guard request.headers["content-type"]?.lowercased().hasPrefix("application/json") == true else {
            sendError(statusCode: 415, reason: "Content-Type must be application/json.", origin: origin, on: connection)
            return
        }
        guard request.headers["x-timemd-protocol"] == "1" else {
            sendError(statusCode: 400, reason: "Unsupported browser extension protocol.", origin: origin, on: connection)
            return
        }

        let result = await processor.process(request.body)
        send(response: result.response, statusCode: result.statusCode, origin: origin, on: connection)
    }

    private func isAllowedHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "127.0.0.1:\(port)" || host == "127.0.0.1"
    }

    private func isAllowedExtensionOrigin(_ origin: String) -> Bool {
        guard let components = URLComponents(string: origin),
              let scheme = components.scheme?.lowercased(),
              let identifier = components.host,
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.path.isEmpty,
              components.query == nil,
              components.fragment == nil else { return false }

        switch scheme {
        case "chrome-extension":
            return identifier.count == 32
                && identifier.allSatisfy { ("a"..."p").contains(String($0)) }
        case "moz-extension", "safari-web-extension":
            return UUID(uuidString: identifier) != nil
        default:
            return false
        }
    }

    private func send(
        response: BrowserExtensionBridgeResponse,
        statusCode: Int,
        origin: String?,
        on connection: NWConnection
    ) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let body = (try? encoder.encode(response)) ?? Data("{}".utf8)
        send(statusCode: statusCode, body: body, contentType: "application/json", origin: origin, on: connection)
    }

    private func sendError(
        statusCode: Int,
        reason: String,
        origin: String?,
        on connection: NWConnection
    ) {
        send(response: .invalid(reason), statusCode: statusCode, origin: origin, on: connection)
    }

    private func send(
        statusCode: Int,
        body: Data,
        contentType: String,
        origin: String?,
        additionalHeaders: [String: String] = [:],
        on connection: NWConnection
    ) {
        var headers = [
            "HTTP/1.1 \(statusCode) \(Self.reasonPhrase(statusCode))",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Connection: close",
            "Cache-Control: no-store"
        ]
        if let origin {
            headers.append("Access-Control-Allow-Origin: \(origin)")
            headers.append("Vary: Origin")
        }
        for (name, value) in additionalHeaders.sorted(by: { $0.key < $1.key }) {
            headers.append("\(name): \(value)")
        }

        var payload = Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func reasonPhrase(_ statusCode: Int) -> String {
        switch statusCode {
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        case 415: return "Unsupported Media Type"
        case 503: return "Service Unavailable"
        default: return "Error"
        }
    }
}

private struct BrowserExtensionHTTPRequest: Sendable {
    static let maximumHeaderBytes = 16 * 1_024
    static let maximumBodyBytes = 64 * 1_024
    static let maximumRequestBytes = maximumHeaderBytes + maximumBodyBytes

    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    enum ParseResult {
        case incomplete
        case request(BrowserExtensionHTTPRequest)
        case failure(statusCode: Int, reason: String, origin: String?)
    }

    static func parse(_ data: Data) -> ParseResult {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: separator) else {
            return data.count > maximumHeaderBytes
                ? .failure(statusCode: 413, reason: "HTTP headers are too large.", origin: nil)
                : .incomplete
        }
        guard headerRange.lowerBound <= maximumHeaderBytes else {
            return .failure(statusCode: 413, reason: "HTTP headers are too large.", origin: nil)
        }

        let headerData = data[..<headerRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            return .failure(statusCode: 400, reason: "HTTP headers are not UTF-8.", origin: nil)
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return .failure(statusCode: 400, reason: "Missing request line.", origin: nil)
        }
        let requestParts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard requestParts.count == 3, requestParts[2] == "HTTP/1.1" else {
            return .failure(statusCode: 400, reason: "HTTP/1.1 request required.", origin: nil)
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else {
                return .failure(statusCode: 400, reason: "Malformed HTTP header.", origin: nil)
            }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, headers[name] == nil else {
                return .failure(statusCode: 400, reason: "Duplicate or empty HTTP header.", origin: nil)
            }
            headers[name] = value
        }

        let origin = headers["origin"]
        guard headers["transfer-encoding"] == nil else {
            return .failure(statusCode: 400, reason: "Transfer-Encoding is not supported.", origin: origin)
        }
        let method = String(requestParts[0]).uppercased()
        let contentLength: Int
        if let rawLength = headers["content-length"] {
            guard let parsed = Int(rawLength), parsed >= 0 else {
                return .failure(statusCode: 400, reason: "Invalid Content-Length.", origin: origin)
            }
            contentLength = parsed
        } else if method == "OPTIONS" {
            contentLength = 0
        } else {
            return .failure(statusCode: 411, reason: "Content-Length is required.", origin: origin)
        }

        guard contentLength <= maximumBodyBytes else {
            return .failure(statusCode: 413, reason: "Request body is too large.", origin: origin)
        }
        let bodyStart = headerRange.upperBound
        guard data.count >= bodyStart + contentLength else { return .incomplete }
        let body = data[bodyStart..<(bodyStart + contentLength)]

        return .request(BrowserExtensionHTTPRequest(
            method: method,
            path: String(requestParts[1]),
            headers: headers,
            body: Data(body)
        ))
    }
}

private enum BrowserExtensionLoopbackError: LocalizedError {
    case invalidPort

    var errorDescription: String? {
        "The browser extension loopback port is invalid."
    }
}
