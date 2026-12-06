// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum NetworkError: Error { case invalidURL, invalidResponse, httpStatus(Int), bodyTooLarge, invalidConfiguration, authorizationDenied, authorizationQuota }
public enum RequestMethod: String, Sendable { case get = "GET", post = "POST", head = "HEAD" }
public enum RedirectPolicy:Sendable{case sameOrigin,reject}

public struct SourceRequest: Sendable {
    public let url: URL
    public var method: RequestMethod
    public var headers: [String: String]
    public var body: Data?
    public var charset: String?
    public var retry: Int
    public var redirectPolicy:RedirectPolicy
    public init(url: URL, method: RequestMethod = .get, headers: [String: String] = [:], body: Data? = nil, charset: String? = nil, retry:Int=0,redirectPolicy:RedirectPolicy = .sameOrigin) {
        self.url = url; self.method = method; self.headers = headers; self.body = body; self.charset = charset; self.retry=retry;self.redirectPolicy=redirectPolicy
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
final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock=NSLock()
    private let validate:(@Sendable (URLRequest)throws->Void)?
    private var hops=0
    private var rejected:NetworkError?
    private let policy:RedirectPolicy
    init(policy:RedirectPolicy = .sameOrigin,validate:(@Sendable (URLRequest)throws->Void)?=nil){self.policy=policy;self.validate=validate}
    private func origin(_ url: URL?) -> String? {
        guard let url, url.user==nil,url.password==nil,
              let scheme=url.scheme?.lowercased(),["http","https"].contains(scheme),
              let host=url.host?.lowercased() else{return nil}
        return "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
    }
    func failure()->NetworkError?{lock.lock();defer{lock.unlock()};return rejected}
    // Kept independent of URLSession so quota, same-origin and denial
    // semantics can be regression-tested without external network.
    func follow(from:URL?,request:URLRequest)->URLRequest?{
        lock.lock();defer{lock.unlock()}
        guard rejected==nil else{return nil}
        if case .reject=policy{return nil}
        guard let from=origin(from),from==origin(request.url),hops<10 else{
            if validate != nil{rejected = .authorizationDenied}
            return nil
        }
        do{try validate?(request)}
        catch let error as NetworkError{rejected=error;return nil}
        catch{rejected = .authorizationDenied;return nil}
        hops+=1
        return request
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(follow(from:response.url,request:request))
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
    private let loginOrigin:HTTPSOrigin?
    private var restored = false
    private var invalidated = false
    private var active = 0
    public init(rate: RatePolicy? = nil, cookiesEnabled: Bool = true, maxConcurrent: Int = 4, maxBytes: Int = 16 * 1024 * 1024, protocolClasses: [AnyClass]? = nil, sourceID: String? = nil, cookieVault: (any CookieVault)? = nil, loginOrigin:HTTPSOrigin?=nil) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = cookiesEnabled
        if !cookiesEnabled { config.httpCookieStorage = nil }
        config.urlCache = nil
        config.urlCredentialStorage = nil
        cookieStorage = cookiesEnabled ? config.httpCookieStorage : nil
        self.sourceID = sourceID
        self.loginOrigin=loginOrigin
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
        guard !invalidated else{throw NetworkError.authorizationDenied}
        guard !restored else { return }
        if let vault {
            guard let sourceID, !sourceID.isEmpty, let cookieStorage else { throw NetworkError.invalidConfiguration }
            if let data = try vault.load(sourceID: sourceID) {
                for cookie in try CookieSnapshot.decode(data) where loginOrigin?.accepts(cookie) ?? true { cookieStorage.setCookie(cookie) }
            }
        }
        restored = true
    }
    private func persistCookies() throws {
        if let vault, let sourceID, let cookieStorage {
            let cookies=cookieStorage.cookies ?? []
            try vault.save(CookieSnapshot.encode(loginOrigin?.filtered(cookies) ?? cookies), sourceID: sourceID)
        }
    }
    /// Only a host-created origin-bound client can accept a browser login session.
    public func replaceLoginCookies(_ cookies:[HTTPCookie]) throws {
        guard active==0,let loginOrigin,let cookieStorage,cookies.count<=128 else { throw NetworkError.invalidConfiguration }
        let filtered=loginOrigin.filtered(cookies)
        guard filtered.count==cookies.count else { throw NetworkError.invalidConfiguration }
        try restoreCookies()
        for cookie in cookieStorage.cookies ?? [] { cookieStorage.deleteCookie(cookie) }
        for cookie in filtered { cookieStorage.setCookie(cookie) }
    }
    /// Host-only API. Never expose this to JavaScript.
    public func loginCookies() throws -> [HTTPCookie] {
        guard active==0,let loginOrigin,let cookieStorage else { throw NetworkError.invalidConfiguration }
        try restoreCookies()
        return loginOrigin.filtered(cookieStorage.cookies ?? [])
    }
    /// Permanently retire an old-generation client, including active requests.
    /// A new generation must use a new client, never restore this jar.
    public func invalidateAndClearCookies()throws{
        invalidated=true
        session.invalidateAndCancel()
        if let cookieStorage{
            for cookie in cookieStorage.cookies ?? []{cookieStorage.deleteCookie(cookie)}
        }
        restored=true
        if let vault,let sourceID{try vault.remove(sourceID:sourceID)}
    }
    public func clearCookies() throws {
        guard active == 0 else { throw NetworkError.invalidConfiguration }
        if let vault, let sourceID { try vault.remove(sourceID: sourceID) }
        if let cookieStorage {
            for cookie in cookieStorage.cookies ?? [] { cookieStorage.deleteCookie(cookie) }
        }
        restored = true
    }
    /// Required-lease entry for all migrated book-source network calls.
    public func performAuthorized(_ input:SourceRequest,authorization:SourceAuthorizationLease,capability:SourceAuthorizationCapability = .page,acceptHTTPError:Bool=false,responseLimit:Int?=nil,additionalCheck:(@Sendable ()->Bool)?=nil)async throws->SourceResponse{
        guard (0...2).contains(input.retry),input.retry==0 || (input.method == .get && input.body==nil) else{throw NetworkError.invalidConfiguration}
        var attempt=0
        while true{
            do{
                let response=try await performAuthorizedAttempt(input,authorization:authorization,capability:capability,acceptHTTPError:acceptHTTPError,responseLimit:responseLimit,additionalCheck:additionalCheck)
                if attempt<input.retry,[502,503,504].contains(response.status){
                    attempt+=1
                }else{return response}
            }catch{
                let transient:Bool
                if case NetworkError.httpStatus(let status)=error{transient=[502,503,504].contains(status)}
                else if let urlError=error as? URLError{transient=[.timedOut,.networkConnectionLost,.cannotConnectToHost].contains(urlError.code)}
                else{transient=false}
                guard transient,attempt<input.retry else{throw error}
                attempt+=1
            }
            try Task.checkCancellation()
            guard authorization.allows(input,capability:capability),additionalCheck?() ?? true else{throw NetworkError.authorizationDenied}
            try await Task.sleep(nanoseconds:UInt64(attempt)*250_000_000)
        }
    }
    private func performAuthorizedAttempt(_ input:SourceRequest,authorization:SourceAuthorizationLease,capability:SourceAuthorizationCapability,acceptHTTPError:Bool,responseLimit:Int?,additionalCheck:(@Sendable ()->Bool)?)async throws->SourceResponse{
        let check:@Sendable ()->Bool={
            authorization.allows(input,capability:capability) && (additionalCheck?() ?? true)
        }
        guard check() else{throw NetworkError.authorizationDenied}
        let events=authorization.generationInvalidations()
        do{
            let result=try await withThrowingTaskGroup(of:SourceResponse.self){group in
                group.addTask{
                    try await self.performCore(input,acceptHTTPError:acceptHTTPError,responseLimit:responseLimit,authorizationCheck:check,reserve:{
                        do{return try authorization.reserveRequest(input,capability:capability)}
                        catch SourceAuthorizationError.quota{throw NetworkError.authorizationQuota}
                        catch{throw NetworkError.authorizationDenied}
                    },redirectCheck:{redirect in
                        guard check(),let url=redirect.url,
                              let method=RequestMethod(rawValue:redirect.httpMethod ?? "GET"),
                              redirect.httpBodyStream==nil,
                              authorization.allows(SourceRequest(url:url,method:method,headers:redirect.allHTTPHeaderFields ?? [:],body:redirect.httpBody),capability:capability) else{
                            throw NetworkError.authorizationDenied
                        }
                    })
                }
                // Source-wide invalidation cancels the structured URLSession
                // task, including the wait for response headers.
                group.addTask{
                    for await _ in events{throw NetworkError.authorizationDenied}
                    throw CancellationError()
                }
                // Clock changes, expiry and external host-confirmation state
                // are not epoch events. Poll only while the request is active.
                group.addTask{
                    while check(){try await Task.sleep(nanoseconds:100_000_000)}
                    throw NetworkError.authorizationDenied
                }
                defer{group.cancelAll()}
                guard let response=try await group.next() else{throw NetworkError.invalidResponse}
                return response
            }
            guard check() else{throw NetworkError.authorizationDenied}
            return result
        }catch{
            if !check(){throw NetworkError.authorizationDenied}
            throw error
        }
    }
    // Legacy host API: explicitly separate from the mandatory book-source path.
    // Direct user-confirmed non-source downloads and existing fixtures still use it.
    public func perform(_ input:SourceRequest,acceptHTTPError:Bool=false,responseLimit:Int?=nil,authorizationCheck:(@Sendable ()->Bool)?=nil)async throws->SourceResponse{
        try await performCore(input,acceptHTTPError:acceptHTTPError,responseLimit:responseLimit,authorizationCheck:authorizationCheck,reserve:nil,redirectCheck:nil)
    }
    private func performCore(_ input:SourceRequest,acceptHTTPError:Bool,responseLimit:Int?,authorizationCheck:(@Sendable ()->Bool)?,reserve:(@Sendable ()throws->SourceRequestReservation)?,redirectCheck:(@Sendable (URLRequest)throws->Void)?)async throws->SourceResponse{
        func checkAuthorization()throws{
            guard !invalidated,authorizationCheck?() ?? true else{throw NetworkError.authorizationDenied}
        }
        try checkAuthorization()
        guard let scheme = input.url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              input.url.host != nil, input.url.user == nil, input.url.password == nil,
              loginOrigin?.allows(input.url) ?? true else { throw NetworkError.invalidURL }
        let limit=min(maxBytes,max(1,responseLimit ?? maxBytes))
        while active >= maxConcurrent {
            try await Task.sleep(nanoseconds: 20_000_000)
            try checkAuthorization()
        }
        try checkAuthorization()
        try Task.checkCancellation()
        active += 1
        defer { active -= 1 }
        try restoreCookies()
        try await gate.acquire()
        try checkAuthorization()
        var request = URLRequest(url: input.url)
        request.httpMethod = input.method.rawValue
        request.httpBody = input.body
        for (key, value) in input.headers {
            guard !key.contains("\r"), !key.contains("\n"), !value.contains("\r"), !value.contains("\n") else { throw NetworkError.invalidConfiguration }
            request.setValue(value, forHTTPHeaderField: key)
        }
        let data: Data
        let response: URLResponse
        try Task.checkCancellation()
        try checkAuthorization()
        let reservation=try reserve?()
        defer{reservation?.release()}
        try checkAuthorization()
        let redirect=RedirectGuard(policy:input.redirectPolicy,validate:{next in
            guard authorizationCheck?() ?? true else{throw NetworkError.authorizationDenied}
            try redirectCheck?(next)
            do{try reservation?.chargeRedirect()}
            catch SourceAuthorizationError.quota{throw NetworkError.authorizationQuota}
            catch{throw NetworkError.authorizationDenied}
        })
        #if canImport(Darwin)
        let (bytes, metadata) = try await session.bytes(for: request,delegate:redirect)
        if let failure=redirect.failure(){bytes.task.cancel();throw failure}
        response = metadata
        do{try checkAuthorization()}catch{bytes.task.cancel();throw error}
        guard metadata.expectedContentLength <= Int64(limit) else {
            bytes.task.cancel()
            throw NetworkError.bodyTooLarge
        }
        var body = Data()
        var pendingBytes=0
        func account()throws{
            let count=pendingBytes;pendingBytes=0
            do{try reservation?.consumeBytes(count)}
            catch SourceAuthorizationError.quota{throw NetworkError.authorizationQuota}
            catch{throw NetworkError.authorizationDenied}
        }
        do {
            for try await byte in bytes {
                pendingBytes+=1
                if pendingBytes>=4096{try account()}
                try Task.checkCancellation()
                if body.count % 4096 == 0{try checkAuthorization()}
                guard body.count < limit else { throw NetworkError.bodyTooLarge }
                body.append(byte)
            }
            try account()
        } catch {
            try? account()
            bytes.task.cancel()
            throw error
        }
        data = body
        #else
        (data, response) = try await session.data(for: request,delegate:redirect)
        do{try reservation?.consumeBytes(data.count)}
        catch SourceAuthorizationError.quota{throw NetworkError.authorizationQuota}
        catch{throw NetworkError.authorizationDenied}
        if let failure=redirect.failure(){throw failure}
        #endif
        try checkAuthorization()
        if let loginOrigin,let cookieStorage {
            for cookie in cookieStorage.cookies ?? [] where !loginOrigin.accepts(cookie) { cookieStorage.deleteCookie(cookie) }
        }
        try persistCookies()
        guard let http = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
        guard acceptHTTPError || (200..<300).contains(http.statusCode) else { throw NetworkError.httpStatus(http.statusCode) }
        guard data.count <= limit else { throw NetworkError.bodyTooLarge }
        var headers:[String:String]=[:]
        for (key,value) in http.allHeaderFields {
            guard let name=key as? String else { continue }
            headers[name.lowercased()]=String(describing:value)
        }
        try checkAuthorization()
        return SourceResponse(data: data, url: http.url ?? input.url, status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"), charset: input.charset,headers:headers)
    }
}
