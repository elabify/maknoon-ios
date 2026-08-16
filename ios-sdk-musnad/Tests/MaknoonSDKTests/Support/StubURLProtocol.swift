import Foundation

/// A `URLProtocol` that answers from a per-session handler, so the HTTP layers
/// can be tested without a network.
///
/// Registered per `URLSession` configuration rather than globally, so tests can
/// run in parallel: a global registration would make one test's handler answer
/// another's request.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {

    struct Response: Sendable {
        var status: Int = 200
        var body: Data = Data()
        /// When set, the request fails at the transport layer instead.
        var transportError: (any Error)?

        static func json(_ text: String, status: Int = 200) -> Response {
            Response(status: status, body: Data(text.utf8))
        }
    }

    /// Handler keyed by the session's identifying header, since `URLProtocol`
    /// gets no reference to its session.
    private static let registry = Registry()

    static func session(_ handler: @escaping @Sendable (URLRequest) -> Response) -> URLSession {
        let token = UUID().uuidString
        registry.set(token, handler)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        config.httpAdditionalHeaders = ["X-Stub-Token": token]
        return URLSession(configuration: config)
    }

    /// Requests seen by a session, for asserting on what was actually sent.
    static func recorded(_ token: String) -> [URLRequest] { registry.recorded(token) }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let token = request.value(forHTTPHeaderField: "X-Stub-Token") ?? ""
        guard let handler = Self.registry.handler(token) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        Self.registry.record(token, request)
        let response = handler(request)
        if let error = response.transportError {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let http = HTTPURLResponse(
            url: request.url!,
            statusCode: response.status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var handlers: [String: @Sendable (URLRequest) -> Response] = [:]
        private var seen: [String: [URLRequest]] = [:]

        func set(_ token: String, _ handler: @escaping @Sendable (URLRequest) -> Response) {
            lock.withLock { handlers[token] = handler }
        }
        func handler(_ token: String) -> (@Sendable (URLRequest) -> Response)? {
            lock.withLock { handlers[token] }
        }
        func record(_ token: String, _ request: URLRequest) {
            lock.withLock { seen[token, default: []].append(request) }
        }
        func recorded(_ token: String) -> [URLRequest] {
            lock.withLock { seen[token] ?? [] }
        }
    }
}

extension URLSession {
    /// The token this session stamps on its requests, so a test can read back
    /// what was sent.
    var stubToken: String {
        (configuration.httpAdditionalHeaders?["X-Stub-Token"] as? String) ?? ""
    }
}
