// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import NetworkCore
import WebLoginCore

public protocol BookSearchTransport:Sendable {
    func fetch(_ plan:SearchPlan) async throws->SourceResponse
}
/// Anonymous by default; explicit host grants may reuse the same source-bound manual login session.
public protocol BookPageTransport:Sendable {
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission) async throws->SourceResponse
}
public protocol AudioFileTransport:Sendable {
    func fetchAudio(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse
}
public protocol VideoFileTransport:Sendable {
    func fetchVideo(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse
}
public actor AnonymousSearchTransport:BookSearchTransport,BookPageTransport,AudioFileTransport,VideoFileTransport {
    private struct Entry {
        let origin:HTTPSOrigin
        let rate:RatePolicy?
        let client:SourceHTTPClient
        var active:Int
        var lastFinished:ContinuousClock.Instant
    }
    private let clientClock=ContinuousClock()
    private var entries:[String:Entry]=[:]
    // Keep all active sessions and any rate window that could still be live.
    // Only retired, anonymous, cookie-free sessions are eligible for eviction.
    static func mayRetireAnonymousClient(active:Int,elapsed:Duration,rate:RatePolicy?)->Bool{
        active==0 && elapsed >= .milliseconds(rate?.milliseconds ?? 0)
    }
    private func canRetire(_ entry:Entry,now:ContinuousClock.Instant)->Bool{
        Self.mayRetireAnonymousClient(active:entry.active,elapsed:entry.lastFinished.duration(to:now),rate:entry.rate)
    }
    private let loginRegistry:LoginRegistry?
    public nonisolated let authorizationStore:SourceAuthorizationStore
    public init(loginRegistry:LoginRegistry?=nil,authorizationStore:SourceAuthorizationStore?=nil){
        self.loginRegistry=loginRegistry;self.authorizationStore=authorizationStore ?? loginRegistry?.authorizationStore ?? SourceAuthorizationStore()
    }
    /// Only call at an explicit host/user confirmation boundary.
    public nonisolated func authorize(sourceID:String,origin:HTTPSOrigin,allowPOST:Bool=false,allowScriptNetwork:Bool=false,allowLogin:Bool=false,purpose:SourceOperationPurpose = .other,approvedImageCDN:HTTPSOrigin?=nil,imageOriginReferer:Bool=false,explicitDownloadResume:Bool=false)throws->SourceAuthorizationLease{
        try authorizationStore.grant(sourceKey:sourceID,origin:origin,expiresAt:Date().addingTimeInterval(1800),allowPOST:allowPOST,allowScriptNetwork:allowScriptNetwork,allowLogin:allowLogin,purpose:purpose,approvedImageCDN:approvedImageCDN,imageOriginReferer:imageOriginReferer,explicitDownloadResume:explicitDownloadResume)
    }
    public func fetch(_ plan:SearchPlan) async throws->SourceResponse {
        try await fetchPage(plan.request,source:plan.source,permission:plan.permission)
    }
    public func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission) async throws->SourceResponse {
        try await bounded(request,source:source,permission:permission,limit:512*1024)
    }
    public func fetchAudio(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse {
        guard source.bookType == .audio,request.method == .get else{throw SearchFailure.permission}
        return try await bounded(request,source:source,permission:permission,limit:8*1024*1024)
    }
    public func fetchVideo(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse {
        guard source.bookType == .video,request.method == .get else{throw SearchFailure.permission}
        return try await bounded(request,source:source,permission:permission,limit:24*1024*1024)
    }
    /// Image requests have their own explicitly approved origin and no source
    /// headers, scripts, cookies or cross-origin redirect permission.
    public func fetchAnonymousImage(_ url:URL,source:SourceDocument,authorization:SourceAuthorizationLease,originReferer:Bool=false)async throws->SourceResponse{
        guard let base=URL(string:source.url),let origin=HTTPSOrigin(base),let imageOrigin=HTTPSOrigin(url) else{throw SearchFailure.permission}
        let permission=SearchPermission(sourceID:source.id,origin:origin,authorization:authorization)
        guard !originReferer || imageOrigin==origin else{throw SearchFailure.permission}
        let headers=originReferer ? ["Referer":origin.display+"/"]:[:]
        return try await bounded(SourceRequest(url:url,headers:headers,redirectPolicy:.reject),source:source,permission:permission,limit:2*1024*1024,imageOrigin:imageOrigin)
    }
    private func bounded(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission,limit:Int,imageOrigin:HTTPSOrigin?=nil)async throws->SourceResponse {
        // Offline parse plans may carry no lease; actual transport cannot.
        guard source.enabled,source.id==permission.sourceID,let lease=permission.authorization,
              let base=URL(string:source.url),HTTPSOrigin(base)==permission.origin else{throw NetworkError.authorizationDenied}
        // The narrowed anonymousScriptGrant deliberately has no rule-script
        // permission, but retains the explicit script-network capability.
        let scriptOnly=permission.allowScriptNetwork && !permission.allowScript && !permission.allowLogin
        let capability:SourceAuthorizationCapability=imageOrigin != nil ? .anonymousImage:(permission.allowLogin ? .login:(scriptOnly ? .script:.page))
        let requestOrigin=imageOrigin ?? permission.origin
        let context=try AuthorizedRequestContext(sourceID:source.id,origin:requestOrigin,lease:lease,issuer:authorizationStore,capability:capability)
        try context.validate(request)
        let prepared:SourceRequest
        if imageOrigin != nil{prepared=request}
        else{prepared=try await StaticPageRequest.prepare(request,source:source,permission:permission)}
        let request=prepared
        try context.validate(request)
        if permission.allowLogin{
            guard limit==512*1024,let loginRegistry,let policy=try? LoginPolicy.session(for:source),
                  policy.sourceID==permission.sourceID,policy.origin==permission.origin else{throw SearchFailure.permission}
            if LoginResponseCheck.script(source) != nil,!permission.allowScript{throw SearchFailure.permission}
            let loginPolicy=try policy.withAuthorization(permission.authorization)
            let response=try await loginRegistry.performAuthenticated(request,for:loginPolicy,responseLimit:limit)
            guard permission.allows(request) else{throw SearchFailure.permission}
            try await LoginResponseCheck.verify(response,source:source,permission:permission)
            guard permission.allows(request) else{throw SearchFailure.permission}
            return response
        }
        let id=requestOrigin == permission.origin ? source.id:source.id+"\u{1f}image:"+requestOrigin.display
        let client:SourceHTTPClient
        let rate=RatePolicy(rule:source.fields["concurrentRate"]?.string) ?? RatePolicy(rule:"1/1000")
        if let entry=entries[id],entry.origin==requestOrigin,entry.rate==rate { client=entry.client }
        else {
            let now=clientClock.now
            if let old=entries[id]{
                guard canRetire(old,now:now) else{throw SearchFailure.permission}
                entries.removeValue(forKey:id)
            }
            if entries.count>=128,
               let retired=entries.filter({canRetire($0.value,now:now)}).min(by:{$0.value.lastFinished<$1.value.lastFinished})?.key{
                entries.removeValue(forKey:retired)
            }
            guard entries.count<128 else { throw SearchFailure.limit }
            client=SourceHTTPClient(rate:rate,cookiesEnabled:false,maxConcurrent:1,maxBytes:24*1024*1024,loginOrigin:requestOrigin)
            entries[id]=Entry(origin:requestOrigin,rate:rate,client:client,active:0,lastFinished:now)
        }
        entries[id]?.active += 1
        defer{
            entries[id]?.active -= 1
            entries[id]?.lastFinished=clientClock.now
        }
        let allowed:@Sendable ()->Bool={
            if imageOrigin != nil{return lease.allows(request,capability:.anonymousImage)}
            return permission.allows(request)
        }
        guard allowed() else{throw SearchFailure.permission}
        let response=try await SourceRequestExecutor.execute(request,context:context,client:client,acceptHTTPError:scriptOnly,responseLimit:limit,additionalCheck:allowed)
        guard allowed(),requestOrigin.allows(response.url) else{throw SearchFailure.permission}
        return response
    }
}
public struct SearchOutcome:Sendable {
    public let sourceID:String
    public let sourceName:String
    public let hits:[SearchHit]
    public let error:String?
}
public struct SearchCoordinator:Sendable {
    private let transport:any BookSearchTransport
    public init(transport:any BookSearchTransport){self.transport=transport}
    public func search(sources:[SourceDocument],keyword:String,page:Int=1,permissions:[String:SearchPermission],allowScript:Bool=false,
                       onOutcome:@escaping @Sendable (SearchOutcome) async->Void) async throws {
        guard !sources.isEmpty,sources.count<=12,Set(sources.map(\.id)).count==sources.count else { throw SearchFailure.limit }
        // Three workers at most. Child failures do not discard other source results.
        try await withThrowingTaskGroup(of:SearchOutcome.self){ group in
            var index=0
            func add(_ source:SourceDocument) {
                group.addTask {
                    try Task.checkCancellation()
                    do {
                        guard let permission=permissions[source.id] else {throw SearchFailure.permission}
                        let hits:[SearchHit]
                        if MainSourceEngine.isMain(source){
                            hits=try await MainSourceEngine.search(source:source,keyword:keyword,page:page,permission:permission.grantingScript(allowScript),transport:transport as? any BookPageTransport)
                        }else{
                            let plan=try await SearchPlan.prepare(source:source,keyword:keyword,page:page,permission:permission,allowScript:allowScript,transport:transport as? any BookPageTransport)
                            let response=try await transport.fetch(plan)
                            // A buffered response can arrive after Stop. Do not
                            // start parsing or executing its source rules again.
                            try Task.checkCancellation()
                            hits=try await plan.parseOnline(response,transport:transport as? any BookPageTransport)
                        }
                        try Task.checkCancellation()
                        return SearchOutcome(sourceID:source.id,sourceName:source.name,hits:hits,error:nil)
                    } catch is CancellationError {
                        // A revoked source session may cancel its own transport.
                        // Only a cancelled task should terminate sibling searches.
                        try Task.checkCancellation()
                        return SearchOutcome(sourceID:source.id,sourceName:source.name,hits:[],error:"该书源请求已中断，请重试")
                    } catch {
                        try Task.checkCancellation()
                        let message=SearchDiagnostic.message(error)
                        return SearchOutcome(sourceID:source.id,sourceName:source.name,hits:[],error:message)
                    }
                }
            }
            while index<min(3,sources.count){add(sources[index]);index+=1}
            while let outcome=try await group.next(){
                try Task.checkCancellation()
                await onOutcome(outcome)
                try Task.checkCancellation()
                if index<sources.count{add(sources[index]);index+=1}
            }
        }
    }
}

public enum SearchDiagnostic{
    public static func message(_ error:Error)->String{
        if error is LoginCheckFailure { return "登录状态校验失败，请重新登录或检查书源" }
        if let error=error as? SearchFailure{return error.errorDescription ?? "规则执行失败"}
        if let error=error as? NetworkError{
            switch error{
            case .httpStatus(let code):
                if code==401 || code==407{return "需要登录（HTTP \(code)）"}
                if code==403 || code==429{return "站点拒绝或限流（HTTP \(code)）"}
                return "服务器返回 HTTP \(code)"
            case .authorizationDenied:return "书源授权不足、失效或请求越界"
            case .authorizationQuota:return "书源请求额度已用完"
            case .bodyTooLarge:return "响应超过容量限制"
            case .invalidURL:return "请求地址无效"
            default:return "网络响应异常"
            }
        }
        if error is TextDecodingError{return "响应字符编码无法解码"}
        if let error=error as? URLError{
            switch error.code{
            case .timedOut:return "连接或请求超时"
            case .cannotFindHost,.dnsLookupFailed:return "域名解析失败"
            case .cannotConnectToHost:return "无法连接服务器"
            case .notConnectedToInternet,.networkConnectionLost:return "网络不可用或连接中断"
            case .secureConnectionFailed,.serverCertificateUntrusted,.serverCertificateHasBadDate,.serverCertificateHasUnknownRoot,.serverCertificateNotYetValid:return "TLS 或证书校验失败"
            case .cancelled:return "请求已取消"
            default:return "网络请求失败"
            }
        }
        return "请求或规则解析失败；请核对书源规则"
    }
}
