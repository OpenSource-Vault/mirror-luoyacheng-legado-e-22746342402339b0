// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SigmaCore
import JavaScriptRuntime
import ScriptContextCore
import NetworkCore
import RuleEngine
import JavaCompat

public enum ScriptNetworkError:Error { case denied,quota,invalid,timeout,httpStatus }
/// Host grants exact HTTPS origins, never a wildcard. No grants by default.
/// This is not a DNS/IP firewall; the host must grant only trusted public origins.
public struct ScriptNetworkPolicy: Sendable {
    private let origins:Set<HTTPSOrigin>
    public let allowPOST:Bool
    public let maxRequests:Int
    private let authorization:SourceAuthorizationLease?
    private let capability:SourceAuthorizationCapability
    public init(approvedOrigins:[URL]=[],allowPOST:Bool=false,maxRequests:Int=6,authorization:SourceAuthorizationLease?=nil,capability:SourceAuthorizationCapability = .script) {
        origins=Set(approvedOrigins.compactMap{HTTPSOrigin($0)})
        self.allowPOST=allowPOST;self.maxRequests=min(12,max(0,maxRequests));self.authorization=authorization;self.capability=capability
    }
    public var active:Bool {authorization?.isActive(capability:capability) ?? true}
    public func allows(_ request:SourceRequest)->Bool {
        guard authorization?.allows(request,capability:capability) ?? true else{return false}
        guard let origin=HTTPSOrigin(request.url),origins.contains(origin) else { return false }
        return request.method != .post || allowPOST
    }
}
public protocol ScriptHTTPTransport:Sendable {
    func send(_ request:SourceRequest) async throws -> SourceResponse
}
/// Keep one transport per source; cookies default off. Never share between sources.
public struct SourceHTTPTransport:ScriptHTTPTransport {
    private let client:SourceHTTPClient
    public init(rate:RatePolicy?=nil,cookiesEnabled:Bool=false) {
        client=SourceHTTPClient(rate:rate,cookiesEnabled:cookiesEnabled,maxConcurrent:2,maxBytes:256*1024);authorization=nil
    }
    /// Host may reuse an origin-bound login client; never inject across sources.
    public init(client:SourceHTTPClient) { self.client=client;self.authorization=nil }
    private let authorization:SourceAuthorizationLease?
    public init(client:SourceHTTPClient,authorization:SourceAuthorizationLease) {self.client=client;self.authorization=authorization}
    public func send(_ request:SourceRequest) async throws -> SourceResponse {
        if let authorization{
            return try await client.performAuthorized(request,authorization:authorization,capability:.login,acceptHTTPError:true)
        }
        return try await client.perform(request,acceptHTTPError:true)
    }
}
private final class ResponseBox:@unchecked Sendable {
    private let lock=NSLock()
    private var result:Result<SourceResponse,Error>?
    func set(_ value:Result<SourceResponse,Error>) { lock.lock();result=value;lock.unlock() }
    func get()->Result<SourceResponse,Error>? { lock.lock();defer{lock.unlock()};return result }
}
/// Per-evaluation quota. The synchronous Rhino-compatible API waits on the
/// QuickJS serial dispatch queue, never the UI actor; the transport is async.
public final class SourceScriptNetwork:ScriptUtilityProvider,@unchecked Sendable {
    public let additionalMethods=["ajax","ajaxAll","ajaxTestAll","connect","get","head","post","getZipByteArrayContent","getZipStringContent"]
    private let policy:ScriptNetworkPolicy
    private let transport:any ScriptHTTPTransport
    private let baseURL:URL?
    private let lock=NSLock()
    private var remaining:Int
    private var revoked=false
    /// Host-only, permanent for this instance. A fresh explicit grant requires
    /// a new bridge. In-flight transports are cancelled on the next poll.
    public func revoke(){
        lock.lock();defer{lock.unlock()};revoked=true
    }
    private func checkGrant()throws{
        lock.lock();defer{lock.unlock()}
        guard !revoked,policy.active else{throw ScriptNetworkError.denied}
    }
    public init(policy:ScriptNetworkPolicy,transport:any ScriptHTTPTransport,baseURL:URL?=nil) {
        self.policy=policy;self.transport=transport;self.baseURL=baseURL;remaining=policy.maxRequests
    }
    public func invoke(_ request:String)->String { ScriptEnvelope.fail("Network requires a controlled script invocation") }
    public func invoke(_ request:String,control:ScriptCallControl)->String {
        do {
            guard !control.isCancelled else { throw ScriptNetworkError.timeout }
            try checkGrant()
            let (name,args)=try ScriptEnvelope.decode(request)
            if name=="getZipByteArrayContent" || name=="getZipStringContent"{
                guard (name=="getZipByteArrayContent" ? args.count==2:(2...3).contains(args.count)),let input=args[0].string,let path=args[1].string else{throw ScriptNetworkError.invalid}
                if args.count==3,args[2].string==nil{throw ScriptNetworkError.invalid}
                let bytes:Data
                if input.lowercased().hasPrefix("https://") || input.lowercased().hasPrefix("http://"){
                    let req=try makeRequest("get",[.string(input),.null])
                    try reserve(1)
                    let response=try send(req,control:control)
                    guard (200..<300).contains(response.status) else{throw ScriptNetworkError.httpStatus}
                    bytes=try JavaUtilities.zipContent(response.data,path:path)
                }else{bytes=try JavaUtilities.zipContent(input,path:path)}
                guard !control.isCancelled else{throw ScriptNetworkError.timeout}
                if name=="getZipStringContent"{return ScriptEnvelope.ok(.string(try JavaUtilities.zipText(bytes,charset:args.count==3 ? args[2].string:nil)))}
                return ScriptEnvelope.ok(.array(bytes.map{.integer(Int64(Int8(bitPattern:$0)))}))
            }
            if name=="ajaxTestAll"{
                guard (2...3).contains(args.count),case .array(let urls)=args[0],urls.count<=6,let timeout=args[1].int,timeout>0,
                      args.count==2 || args[2] == .bool(false) else{throw ScriptNetworkError.invalid}
                let requests=try urls.map{try makeRequest("connect",[$0])}
                try reserve(requests.count)
                var results:[JSONValue]=[]
                for request in requests{results.append(try responseValue(send(request,control:control,timeoutMilliseconds:min(10_000,timeout))))}
                return ScriptEnvelope.ok(.array(results))
            }
            if name=="ajaxAll" {
                guard (1...2).contains(args.count),case .array(let urls)=args[0],urls.count<=6,
                      args.count==1 || args[1] == .bool(false) else { throw ScriptNetworkError.invalid }
                // Validate every destination before performing any request.
                let requests=try urls.map{try makeRequest("connect",[$0])}
                try reserve(requests.count)
                var results:[JSONValue]=[]
                for request in requests { results.append(try responseValue(send(request,control:control))) }
                return ScriptEnvelope.ok(.array(results))
            }
            var normalized=args
            var timeout=10_000
            // Android ajax(url, callTimeout), connect(url, headers, callTimeout),
            // get(url, headers, timeout). Never extend the host's existing cap.
            let timeoutIndex:Int?=name=="ajax" ? 1:((name=="connect" || name=="get" || name=="head") ? 2:(name=="post" ? 3:nil))
            if let index=timeoutIndex,normalized.count==index+1{
                let raw=normalized.removeLast()
                if raw != .null{
                    guard let value=raw.int,value>0 else{throw ScriptNetworkError.invalid}
                    timeout=min(10_000,value)
                }
            }
            let input=try makeRequest(name,normalized)
            try reserve(1)
            let response=try send(input,control:control,timeoutMilliseconds:timeout)
            if name=="ajax" {
                guard (200..<300).contains(response.status) else { throw ScriptNetworkError.httpStatus }
                return ScriptEnvelope.ok(.string(try response.text()))
            }
            return ScriptEnvelope.ok(try responseValue(response))
        } catch {
            // Stable, redacted categories; never interpolate underlying error text,
            // request URL, response body, or credential values.
            let code:String
            switch error {
            case ScriptNetworkError.denied:code="NETWORK_DENIED"
            case ScriptNetworkError.quota:code="NETWORK_QUOTA"
            case ScriptNetworkError.invalid:code="NETWORK_INVALID"
            case ScriptNetworkError.timeout:code="NETWORK_TIMEOUT"
            case ScriptNetworkError.httpStatus:code="NETWORK_HTTP_STATUS"
            case is RuleError:code="NETWORK_INVALID"
            case is DecodingError:code="NETWORK_INVALID"
            case is CancellationError:code="NETWORK_CANCELLED"
            case let failure as URLError:
                switch failure.code {
                case .timedOut:code="NETWORK_TIMEOUT"
                case .cancelled:code="NETWORK_CANCELLED"
                case .cannotFindHost,.dnsLookupFailed:code="NETWORK_DNS"
                default:code="NETWORK_TRANSPORT"
                }
            case NetworkError.bodyTooLarge:code="NETWORK_BODY_LIMIT"
            case NetworkError.authorizationDenied:code="NETWORK_DENIED"
            case NetworkError.authorizationQuota:code="NETWORK_QUOTA"
            case NetworkError.httpStatus:code="NETWORK_HTTP_STATUS"
            default:code="NETWORK_FAILED"
            }
            return ScriptEnvelope.fail(code)
        }
    }
    private func reserve(_ count:Int)throws {
        lock.lock();defer{lock.unlock()}
        guard !revoked else{throw ScriptNetworkError.denied}
        guard count<=remaining else { throw ScriptNetworkError.quota }
        remaining-=count
    }
    private func makeRequest(_ name:String,_ args:[JSONValue])throws -> SourceRequest {
        guard additionalMethods.contains(name),let url=args.first?.string,url.utf8.count<=8192 else { throw ScriptNetworkError.invalid }
        var request:SourceRequest
        switch name {
        case "ajax","connect":
            guard (1...2).contains(args.count) else { throw ScriptNetworkError.invalid }
            request=try StaticRequestRule.compile(url,key:"",page:1,baseURL:baseURL)
            if args.count==2 {
                guard name=="connect" else { throw ScriptNetworkError.invalid }
                let overrides=try headers(args[1])
                // A request-level override must replace a default regardless of case.
                var names=Set<String>()
                for (name,value) in overrides{
                    guard names.insert(name.lowercased()).inserted else{throw ScriptNetworkError.invalid}
                    request.headers=request.headers.filter{$0.key.caseInsensitiveCompare(name) != .orderedSame}
                    request.headers[name]=value
                }
            }
        case "get","head","post":
            guard let resolved=URL(string:url,relativeTo:baseURL)?.absoluteURL else { throw ScriptNetworkError.invalid }
            let method:RequestMethod=name=="post" ? .post : name=="head" ? .head : .get
            if method == .post {
                guard (2...3).contains(args.count),let body=args[1].string,body.utf8.count<=64*1024 else { throw ScriptNetworkError.invalid }
                request=SourceRequest(url:resolved,method:method,headers:args.count==3 ? try headers(args[2]):[:],body:Data(body.utf8))
            } else {
                guard (1...2).contains(args.count),name != "get" || args.count==2 else { throw ScriptNetworkError.invalid }
                request=SourceRequest(url:resolved,method:method,headers:args.count==2 ? try headers(args[1]):[:])
            }
        default:throw ScriptNetworkError.invalid
        }
        guard policy.allows(request),(request.body?.count ?? 0) <= 64*1024,request.headers.count<=16 else { throw ScriptNetworkError.denied }
        let safe:Set<String>=["accept","accept-language","content-type","user-agent","referer"]
        var seen=Set<String>()
        for (name,value) in request.headers {
            let lower=name.lowercased()
            guard safe.contains(lower),seen.insert(lower).inserted,value.utf8.count<=2048,!value.contains("\r"),!value.contains("\n"),!value.contains("\0") else { throw ScriptNetworkError.denied }
            if lower=="referer" {
                guard let target=URL(string:value),policy.allows(SourceRequest(url:target)) else { throw ScriptNetworkError.denied }
            }
        }
        return request
    }
    private func headers(_ value:JSONValue)throws->[String:String] {
        if value == .null { return [:] }
        let decoded:JSONValue
        if let text=value.string { decoded=try JSONDecoder().decode(JSONValue.self,from:Data(text.utf8)) }
        else { decoded=value }
        guard case .object(let fields)=decoded,fields.count<=16 else { throw ScriptNetworkError.invalid }
        return try fields.mapValues{guard let text=$0.string else { throw ScriptNetworkError.invalid };return text}
    }
    private func send(_ request:SourceRequest,control:ScriptCallControl,timeoutMilliseconds:Int=10_000)throws->SourceResponse {
        guard !control.isCancelled else { throw ScriptNetworkError.timeout }
        try checkGrant()
        let box=ResponseBox(),signal=DispatchSemaphore(value:0),transport=self.transport
        let task=Task.detached {
            do { try self.checkGrant();box.set(.success(try await transport.send(request))) }
            catch { box.set(.failure(error)) }
            signal.signal()
        }
        let deadline=DispatchTime.now() + .milliseconds(timeoutMilliseconds)
        while signal.wait(timeout:.now() + .milliseconds(15)) == .timedOut {
            do{try checkGrant()}catch{task.cancel();throw error}
            if control.isCancelled || DispatchTime.now()>=deadline { task.cancel();throw ScriptNetworkError.timeout }
        }
        guard !control.isCancelled,let value=box.get() else { task.cancel();throw ScriptNetworkError.timeout }
        try checkGrant()
        let result=try value.get()
        guard result.data.count<=256*1024 else{throw NetworkError.bodyTooLarge}
        guard policy.allows(SourceRequest(url:result.url)) else { throw ScriptNetworkError.denied }
        return result
    }
    private func responseValue(_ result:SourceResponse)throws->JSONValue {
        let safe:Set<String>=["content-type","content-length","last-modified","etag","cache-control"]
        let headers=result.headers.filter{safe.contains($0.key.lowercased())}
        return .object(["body":.string(try result.text()),"code":.integer(Int64(result.status)),"url":.string(result.url.absoluteString),
                        "message":.string(HTTPURLResponse.localizedString(forStatusCode:result.status)),
                        "headers":.object(headers.mapValues{.string($0)})])
    }
}
