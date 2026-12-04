// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum NetworkError: Error { case invalidURL, invalidResponse, httpStatus(Int), bodyTooLarge, invalidConfiguration }
public enum RequestMethod: String, Sendable { case get = "GET", post = "POST", head = "HEAD" }

public struct SourceRequest: Sendable {
    public let url: URL
    public var method: RequestMethod
    public var headers: [String: String]
    public var body: Data?
    public var charset: String?
    public init(url: URL, method: RequestMethod = .get, headers: [String: String] = [:], body: Data? = nil, charset: String? = nil) {
        self.url = url; self.method = method; self.headers = headers; self.body = body; self.charset = charset
    }
}
public struct SourceResponse: Sendable {
    public let data: Data
    public let url: URL
    public let status: Int
    public let contentType: String?
    public let charset: String?
    public func text() throws -> String { try ResponseTextDecoder.decode(data, explicit: charset, contentType: contentType) }
}

/// Do not forward custom headers, cookies or credentials to a different origin automatically.
/// Cross-origin redirect compatibility is deferred to an explicitly controlled adapter.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private func origin(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        return "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let from = origin(response.url)
        completionHandler(from != nil && from == origin(request.url) ? request : nil)
    }
}

/// One instance per source identity. Cookie jar is in-memory only, not shared with other sources.
public actor SourceHTTPClient {
    private let session: URLSession
    private let gate: RateGate
    private let maxConcurrent: Int
    private let maxBytes: Int
    private var active = 0
    public init(rate: RatePolicy? = nil, cookiesEnabled: Bool = true, maxConcurrent: Int = 4, maxBytes: Int = 16 * 1024 * 1024, protocolClasses: [AnyClass]? = nil) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = cookiesEnabled
        if !cookiesEnabled { config.httpCookieStorage = nil }
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        if let protocolClasses { config.protocolClasses = protocolClasses }
        self.maxConcurrent = max(1, maxConcurrent)
        self.maxBytes = max(1, maxBytes)
        session = URLSession(configuration: config, delegate: RedirectGuard(), delegateQueue: nil)
        gate = RateGate(policy: rate)
    }
    deinit { session.invalidateAndCancel() }
    public func perform(_ input: SourceRequest) async throws -> SourceResponse {
        guard let scheme = input.url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              input.url.host != nil, input.url.user == nil, input.url.password == nil else { throw NetworkError.invalidURL }
        while active >= maxConcurrent { try await Task.sleep(nanoseconds: 20_000_000) }
        try Task.checkCancellation()
        active += 1
        defer { active -= 1 }
        try await gate.acquire()
        var request = URLRequest(url: input.url)
        request.httpMethod = input.method.rawValue
        request.httpBody = input.body
        for (key, value) in input.headers {
            guard !key.contains("\r"), !key.contains("\n"), !value.contains("\r"), !value.contains("\n") else { throw NetworkError.invalidConfiguration }
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw NetworkError.httpStatus(http.statusCode) }
        guard data.count <= maxBytes else { throw NetworkError.bodyTooLarge }
        return SourceResponse(data: data, url: http.url ?? input.url, status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"), charset: input.charset)
    }
}
