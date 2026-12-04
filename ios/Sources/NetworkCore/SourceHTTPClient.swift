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
    public let headers:[String:String]
    public init(data:Data,url:URL,status:Int,contentType:String?,charset:String?,headers:[String:String]=[:]) {
        self.data=data;self.url=url;self.status=status;self.contentType=contentType;self.charset=charset;self.headers=headers
    }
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
    private let cookieStorage: HTTPCookieStorage?
    private let vault: (any CookieVault)?
    private let sourceID: String?
    private var restored = false
    private var active = 0
    public init(rate: RatePolicy? = nil, cookiesEnabled: Bool = true, maxConcurrent: Int = 4, maxBytes: Int = 16 * 1024 * 1024, protocolClasses: [AnyClass]? = nil, sourceID: String? = nil, cookieVault: (any CookieVault)? = nil) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = cookiesEnabled
        if !cookiesEnabled { config.httpCookieStorage = nil }
        config.urlCache = nil
        config.urlCredentialStorage = nil
        cookieStorage = cookiesEnabled ? config.httpCookieStorage : nil
        self.sourceID = sourceID
        vault = cookiesEnabled ? cookieVault : nil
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
    private func restoreCookies() throws {
        guard !restored else { return }
        if let vault {
            guard let sourceID, !sourceID.isEmpty, let cookieStorage else { throw NetworkError.invalidConfiguration }
            if let data = try vault.load(sourceID: sourceID) {
                for cookie in try CookieSnapshot.decode(data) { cookieStorage.setCookie(cookie) }
            }
        }
        restored = true
    }
    private func persistCookies() throws {
        if let vault, let sourceID, let cookieStorage {
            try vault.save(CookieSnapshot.encode(cookieStorage.cookies ?? []), sourceID: sourceID)
        }
    }
    public func clearCookies() throws {
        guard active == 0 else { throw NetworkError.invalidConfiguration }
        if let vault, let sourceID { try vault.remove(sourceID: sourceID) }
        if let cookieStorage {
            for cookie in cookieStorage.cookies ?? [] { cookieStorage.deleteCookie(cookie) }
        }
        restored = true
    }
    public func perform(_ input: SourceRequest, acceptHTTPError:Bool=false) async throws -> SourceResponse {
        guard let scheme = input.url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              input.url.host != nil, input.url.user == nil, input.url.password == nil else { throw NetworkError.invalidURL }
        while active >= maxConcurrent { try await Task.sleep(nanoseconds: 20_000_000) }
        try Task.checkCancellation()
        active += 1
        defer { active -= 1 }
        try restoreCookies()
        try await gate.acquire()
        var request = URLRequest(url: input.url)
        request.httpMethod = input.method.rawValue
        request.httpBody = input.body
        for (key, value) in input.headers {
            guard !key.contains("\r"), !key.contains("\n"), !value.contains("\r"), !value.contains("\n") else { throw NetworkError.invalidConfiguration }
            request.setValue(value, forHTTPHeaderField: key)
        }
        let data: Data
        let response: URLResponse
        #if canImport(Darwin)
        let (bytes, metadata) = try await session.bytes(for: request)
        response = metadata
        guard metadata.expectedContentLength <= Int64(maxBytes) else {
            bytes.task.cancel()
            throw NetworkError.bodyTooLarge
        }
        var body = Data()
        do {
            for try await byte in bytes {
                try Task.checkCancellation()
                guard body.count < maxBytes else { throw NetworkError.bodyTooLarge }
                body.append(byte)
            }
        } catch {
            bytes.task.cancel()
            throw error
        }
        data = body
        #else
        (data, response) = try await session.data(for: request)
        #endif
        try persistCookies()
        guard let http = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
        guard acceptHTTPError || (200..<300).contains(http.statusCode) else { throw NetworkError.httpStatus(http.statusCode) }
        guard data.count <= maxBytes else { throw NetworkError.bodyTooLarge }
        var headers:[String:String]=[:]
        for (key,value) in http.allHeaderFields {
            guard let name=key as? String else { continue }
            headers[name.lowercased()]=String(describing:value)
        }
        return SourceResponse(data: data, url: http.url ?? input.url, status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"), charset: input.charset,headers:headers)
    }
}
