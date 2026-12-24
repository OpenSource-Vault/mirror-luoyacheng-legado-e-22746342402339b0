// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum SourceAuthorizationCapability:Sendable{case page,script,login,anonymousImage}
public enum SourceOperationPurpose:String,Sendable{case search,detail,login,check,script,other}
public enum SourceAuthorizationError:Error{case invalid,denied,quota}

public enum SourceQuotaState: Equatable, Sendable {
    case available, busy
    case requests(until: Date), bytes(until: Date)
    public var exhausted: Bool {
        switch self {
        case .requests, .bytes: return true
        default: return false
        }
    }
}

/// One shared budget per source. Ordinary grants, retries and redirects never
/// replenish it. A user can start another window on explicit download resume
/// only once the previous scopes expire and no reservations are in flight.
/// Requests are counted once immediately before starting a transport attempt.
/// Cancellation after reservation does not refund an attempted request.
public final class SourceQuotaLedger:@unchecked Sendable{
    private let lock=NSLock()
    public let maxRequests:Int
    public let maxConcurrent:Int
    public let maxReceivedBytes:Int
    fileprivate let id = UUID()
    private var attempts=0
    private var active=0
    private var receivedBytes=0
    public init(maxRequests:Int,maxConcurrent:Int,maxReceivedBytes:Int=1024*1024*1024){
        self.maxRequests=max(1,maxRequests);self.maxConcurrent=max(1,maxConcurrent)
        self.maxReceivedBytes=max(1,maxReceivedBytes)
    }
    fileprivate func state(until end:Date) -> SourceQuotaState {
        lock.lock(); defer { lock.unlock() }
        if receivedBytes >= maxReceivedBytes { return .bytes(until:end) }
        if attempts >= maxRequests { return .requests(until:end) }
        if active >= maxConcurrent { return .busy }
        return .available
    }
    fileprivate func reserve()throws->SourceRequestReservation{
        lock.lock();defer{lock.unlock()}
        guard attempts<maxRequests,active<maxConcurrent,receivedBytes<maxReceivedBytes else{throw SourceAuthorizationError.quota}
        attempts+=1;active+=1
        return SourceRequestReservation(ledger:self)
    }
    // A redirect is another network attempt in the same active operation.
    // Do not acquire another concurrent slot or refund an attempted hop.
    fileprivate func chargeRedirect()throws{
        lock.lock();defer{lock.unlock()}
        guard attempts<maxRequests else{throw SourceAuthorizationError.quota}
        attempts+=1
    }
    // Account for bytes observed by the application, including rejected bodies.
    // No refunds. System-buffered and redirect bodies are not observable here.
    fileprivate func consumeBytes(_ count:Int)throws{
        lock.lock();defer{lock.unlock()}
        guard count>=0 else{throw SourceAuthorizationError.invalid}
        guard count<=maxReceivedBytes-receivedBytes else{
            receivedBytes=maxReceivedBytes
            throw SourceAuthorizationError.quota
        }
        receivedBytes+=count
    }
    public func byteUsage()->Int{lock.lock();defer{lock.unlock()};return receivedBytes}
    fileprivate func release(){lock.lock();defer{lock.unlock()};active-=1}
    public func usage()->(attempts:Int,active:Int){
        lock.lock();defer{lock.unlock()};return (attempts,active)
    }
}
public final class SourceRequestReservation:@unchecked Sendable{
    private let lock=NSLock()
    private var ledger:SourceQuotaLedger?
    fileprivate init(ledger:SourceQuotaLedger){self.ledger=ledger}
    public func release(){
        lock.lock();let value=ledger;ledger=nil;lock.unlock()
        value?.release()
    }
    func chargeRedirect()throws{
        lock.lock();defer{lock.unlock()}
        guard let ledger else{throw SourceAuthorizationError.invalid}
        try ledger.chargeRedirect()
    }
    func consumeBytes(_ count:Int)throws{
        lock.lock();defer{lock.unlock()}
        guard let ledger else{throw SourceAuthorizationError.invalid}
        try ledger.consumeBytes(count)
    }
    deinit{release()}
}

/// Source-wide revocation epoch. Operation permissions and expiration are
/// intentionally NOT shared mutable fields on this record.
public struct SourceAuthorization:Codable,Sendable{
    public let sourceKey:String
    public let originHost:String
    public let generation:UInt64
    public let revoked:Bool
}
public typealias SourceAuthorizationRecord=SourceAuthorization

/// An explicit confirmation issues one independent scope. No operation can
/// add capabilities to another operation, even for the same source.
private struct OperationScope:Sendable{
    let id:UUID
    let ledgerID:UUID
    let generation:UInt64
    let expiresAt:Date
    let purpose:SourceOperationPurpose
    let allowPOST:Bool
    let allowScriptNetwork:Bool
    let allowLogin:Bool
    let approvedImageCDN:HTTPSOrigin?
    let imageOriginReferer:Bool
}
public final class SourceAuthorizationStore:@unchecked Sendable{
    private let lock=NSLock()
    private let vault:(any CookieVault)?
    private let now:@Sendable ()->Date
    private var records:[String:SourceAuthorization]=[:]
    private var latest:[String:OperationScope]=[:]
    private struct Window {
        let generation: UInt64
        let ledger: SourceQuotaLedger
        var end: Date
    }
    private var ledgers: [String:Window] = [:]
    private var observers:[String:[UUID:AsyncStream<UInt64>.Continuation]]=[:]
    private let maxRequests:Int
    private let maxConcurrent:Int
    private let maxReceivedBytes:Int
    public init(persistence:(any CookieVault)?=nil,now:@escaping @Sendable ()->Date={Date()},maxRequests:Int=5000,maxConcurrent:Int=4,maxReceivedBytes:Int=1024*1024*1024){
        self.vault=persistence;self.now=now;self.maxRequests=max(1,maxRequests);self.maxConcurrent=max(1,maxConcurrent)
        self.maxReceivedBytes=max(1,maxReceivedBytes)
    }
    #if canImport(Security)
    public static func keychain()->SourceAuthorizationStore{
        SourceAuthorizationStore(persistence:KeychainCookieVault(service:"org.opensourcevault.legado.reader.authorization.v2"))
    }
    #endif
    private func valid(_ key:String)->Bool{!key.isEmpty && key.utf8.count<=8192 && !key.contains("\0")}
    private func read(_ key:String)throws->SourceAuthorization?{
        if let value=records[key]{return value}
        guard let data=try vault?.load(sourceID:key) else{return nil}
        guard data.count<=16*1024 else{throw SourceAuthorizationError.invalid}
        let value=try JSONDecoder().decode(SourceAuthorization.self,from:data)
        guard value.sourceKey==key else{throw SourceAuthorizationError.invalid}
        records[key]=value
        return value
    }
    /// Local credential storage needs the epoch even before a network grant.
    /// This method does not grant any network capability.
    public func credentialGeneration(sourceKey:String)throws->UInt64{
        lock.lock();defer{lock.unlock()}
        guard valid(sourceKey) else{throw SourceAuthorizationError.invalid}
        return try read(sourceKey)?.generation ?? 0
    }
    private func next(_ value:UInt64)throws->UInt64{
        guard value<UInt64.max else{throw SourceAuthorizationError.invalid}
        return value+1
    }
    /// Read-only UI projection for an explicit download resume. An expired
    /// window still waits for live requests. Only grant() can renew a budget.
    public func downloadResumeState(sourceKey:String) -> SourceQuotaState {
        lock.lock(); defer { lock.unlock() }
        guard let window=ledgers[sourceKey] else { return .available }
        let state=window.ledger.state(until:window.end)
        if state.exhausted, now() >= window.end {
            return window.ledger.usage().active == 0 ? .available : .busy
        }
        return state
    }

    public func quotaState(sourceKey:String) -> SourceQuotaState {
        lock.lock(); defer { lock.unlock() }
        guard let entry = ledgers[sourceKey] else { return .available }
        return entry.ledger.state(until:entry.end)
    }

    public func grant(sourceKey:String,origin:HTTPSOrigin,expiresAt:Date,allowPOST:Bool=false,allowScriptNetwork:Bool=false,allowLogin:Bool=false,purpose:SourceOperationPurpose = .other,approvedImageCDN:HTTPSOrigin?=nil,imageOriginReferer:Bool=false,explicitDownloadResume:Bool=false)throws->SourceAuthorizationLease{
        var invalidations:[AsyncStream<UInt64>.Continuation]=[]
        var invalidatedGeneration:UInt64=0
        lock.lock()
        defer{
            lock.unlock()
            for observer in invalidations{observer.yield(invalidatedGeneration);observer.finish()}
        }
        let current=now()
        guard valid(sourceKey),expiresAt>current,expiresAt.timeIntervalSince(current)<=365*24*3600 else{throw SourceAuthorizationError.invalid}
        let old=try read(sourceKey)
        var renewed = false
        if explicitDownloadResume {
            guard purpose == .detail, !allowLogin, approvedImageCDN == nil,
                  old?.revoked != true, old == nil || old?.originHost == origin.host else {
                throw SourceAuthorizationError.denied
            }
            if let window = ledgers[sourceKey] {
                let state = window.ledger.state(until:window.end)
                if state.exhausted {
                    guard current >= window.end, window.ledger.usage().active == 0 else { throw SourceAuthorizationError.quota }
                    renewed = true
                } else if state == .busy { throw SourceAuthorizationError.quota }
            }
        }
        // The host change is a source-level policy change; rotate the epoch.
        // Reauthorization after revoke uses the already advanced epoch.
        let generation:UInt64
        if let old,old.originHost != origin.host,!old.revoked{generation=try next(old.generation)}
        else{generation=old?.generation ?? 0}
        let value=SourceAuthorization(sourceKey:sourceKey,originHost:origin.host,generation:generation,revoked:false)
        try vault?.save(JSONEncoder().encode(value),sourceID:sourceKey)
        records[sourceKey]=value
        if let old,old.generation != generation{
            invalidations=Array(observers.removeValue(forKey:sourceKey)?.values ?? Dictionary<UUID,AsyncStream<UInt64>.Continuation>().values)
            invalidatedGeneration=generation
        }
        if renewed || ledgers[sourceKey]?.generation != generation {
            let ledger = SourceQuotaLedger(maxRequests:maxRequests,maxConcurrent:maxConcurrent,maxReceivedBytes:maxReceivedBytes)
            ledgers[sourceKey] = Window(generation:generation, ledger:ledger, end:max(current.addingTimeInterval(1800),expiresAt))
        }
        guard var window = ledgers[sourceKey] else { throw SourceAuthorizationError.denied }
        // An ordinary grant made while exhausted still cannot spend quota or
        // postpone the next window forever. It remains bound to this ledger.
        if !window.ledger.state(until:window.end).exhausted && window.end < expiresAt {
            window.end = expiresAt
            ledgers[sourceKey] = window
        }
        let scope=OperationScope(id:UUID(),ledgerID:window.ledger.id,generation:generation,expiresAt:expiresAt,purpose:purpose,allowPOST:allowPOST,allowScriptNetwork:allowScriptNetwork,allowLogin:allowLogin,approvedImageCDN:approvedImageCDN,imageOriginReferer:imageOriginReferer && approvedImageCDN==origin)
        latest[sourceKey]=scope
        return SourceAuthorizationLease(store:self,sourceKey:sourceKey,scope:scope)
    }
    /// Reuse only a previously explicit, still-active in-process scope.
    /// Reading a persisted record does not silently mint a new operation.
    public func lease(sourceKey:String)throws->SourceAuthorizationLease{
        lock.lock();defer{lock.unlock()}
        guard valid(sourceKey),let value=try read(sourceKey),!value.revoked,let scope=latest[sourceKey],scope.generation==value.generation,scope.expiresAt>now() else{throw SourceAuthorizationError.denied}
        return SourceAuthorizationLease(store:self,sourceKey:sourceKey,scope:scope)
    }
    /// Revoke ALL existing operations for this source. Preserve the epoch
    /// tombstone even when no record exists yet; do not resurrect old scopes.
    public func revoke(sourceKey:String)throws{
        var invalidations:[AsyncStream<UInt64>.Continuation]=[]
        var invalidatedGeneration:UInt64=0
        lock.lock()
        defer{
            lock.unlock()
            // Publish after releasing the store lock, even if persistence fails.
            for observer in invalidations{observer.yield(invalidatedGeneration);observer.finish()}
        }
        guard valid(sourceKey) else{throw SourceAuthorizationError.invalid}
        let old=try read(sourceKey)
        let value=SourceAuthorization(sourceKey:sourceKey,originHost:old?.originHost ?? "",generation:try next(old?.generation ?? 0),revoked:true)
        records[sourceKey]=value;latest.removeValue(forKey:sourceKey);ledgers.removeValue(forKey:sourceKey)
        invalidations=Array(observers.removeValue(forKey:sourceKey)?.values ?? Dictionary<UUID,AsyncStream<UInt64>.Continuation>().values)
        invalidatedGeneration=value.generation
        try vault?.save(JSONEncoder().encode(value),sourceID:sourceKey)
    }
    /// Observe exactly one source epoch invalidation. Subscription and snapshot
    /// validation share the lock, so revoke-before-subscribe is not lost.
    fileprivate func invalidations(key:String,generation:UInt64)->AsyncStream<UInt64>{
        let id=UUID()
        return AsyncStream(bufferingPolicy:.bufferingNewest(1)){continuation in
            continuation.onTermination={ [weak self] _ in self?.removeObserver(key:key,id:id) }
            lock.lock()
            let current=try? read(key)
            if let current,!current.revoked,current.generation==generation{
                observers[key,default:[:]][id]=continuation
                lock.unlock()
            }else{
                let changed=current?.generation ?? generation
                lock.unlock()
                continuation.yield(changed);continuation.finish()
            }
        }
    }
    private func removeObserver(key:String,id:UUID){
        lock.lock();defer{lock.unlock()}
        observers[key]?.removeValue(forKey:id)
        if observers[key]?.isEmpty==true{observers.removeValue(forKey:key)}
    }
    fileprivate func check(key:String,scope:OperationScope,capability:SourceAuthorizationCapability,request:SourceRequest?)->Bool{
        lock.lock();defer{lock.unlock()}
        return checkLocked(key:key,scope:scope,capability:capability,request:request)
    }
    fileprivate func reserve(key:String,scope:OperationScope,capability:SourceAuthorizationCapability,request:SourceRequest)throws->SourceRequestReservation{
        lock.lock();defer{lock.unlock()}
        guard checkLocked(key:key,scope:scope,capability:capability,request:request),
              let entry=ledgers[key],entry.generation==scope.generation else{throw SourceAuthorizationError.denied}
        return try entry.ledger.reserve()
    }
    /// Linearize a short synchronous local state commit against revoke/grant.
    /// The body must not call back into this store, await, or do network I/O.
    /// Lock order: authorization store -> SQLite; no reverse acquisition.
    fileprivate func commit<T>(key:String,scope:OperationScope,capability:SourceAuthorizationCapability,_ body:()throws->T)throws->T{
        lock.lock();defer{lock.unlock()}
        guard checkLocked(key:key,scope:scope,capability:capability,request:nil) else{throw SourceAuthorizationError.denied}
        try Task.checkCancellation()
        return try body()
    }
    private func checkLocked(key:String,scope:OperationScope,capability:SourceAuthorizationCapability,request:SourceRequest?)->Bool{
        guard let value=try? read(key),!value.revoked,value.generation==scope.generation,scope.expiresAt>now(),
              ledgers[key]?.ledger.id == scope.ledgerID else{return false}
        switch capability{
        case .page:break
        case .script:guard scope.allowScriptNetwork else{return false}
        case .login:guard scope.allowLogin else{return false}
        case .anonymousImage:
            // A separate explicit grant, not a general cross-origin exception.
            guard let cdn=scope.approvedImageCDN else{return false}
            guard let request else{return true}
            guard cdn.allows(request.url),request.method == .get,request.body==nil else{return false}
            if request.headers.isEmpty{return true}
            // Explicit opt-in only, exact source host, fixed public origin,
            // never a path/query, custom header, cookie or cross-site referrer.
            return scope.imageOriginReferer && cdn.host==value.originHost &&
                request.headers.count==1 && request.headers["Referer"]==cdn.display+"/" &&
                {if case .reject=request.redirectPolicy{return true};return false}()
        }
        guard let request else{return true}
        guard HTTPSOrigin(request.url)?.host==value.originHost else{return false}
        return request.method != .post || scope.allowPOST
    }
}
public struct SourceAuthorizationLease:Sendable{
    private let store:SourceAuthorizationStore
    public let sourceKey:String
    private let scope:OperationScope
    public var operationID:UUID{scope.id}
    public var generationAtIssue:UInt64{scope.generation}
    public var expiresAt:Date{scope.expiresAt}
    public var quotaState:SourceQuotaState{store.quotaState(sourceKey:sourceKey)}
    public var purpose:SourceOperationPurpose{scope.purpose}
    fileprivate init(store:SourceAuthorizationStore,sourceKey:String,scope:OperationScope){
        self.store=store;self.sourceKey=sourceKey;self.scope=scope
    }
    public func isIssued(by store:SourceAuthorizationStore)->Bool{self.store === store}
    public func generationInvalidations()->AsyncStream<UInt64>{store.invalidations(key:sourceKey,generation:scope.generation)}
    public func reserveRequest(_ request:SourceRequest,capability:SourceAuthorizationCapability)throws->SourceRequestReservation{
        try store.reserve(key:sourceKey,scope:scope,capability:capability,request:request)
    }
    /// Only for bounded local persistence; never invoke lease/store APIs in body.
    public func withAuthorizedCommit<T>(capability:SourceAuthorizationCapability,_ body:()throws->T)throws->T{
        try store.commit(key:sourceKey,scope:scope,capability:capability,body)
    }
    public func isActive(capability:SourceAuthorizationCapability)->Bool{
        store.check(key:sourceKey,scope:scope,capability:capability,request:nil)
    }
    public func allows(_ request:SourceRequest,capability:SourceAuthorizationCapability)->Bool{
        store.check(key:sourceKey,scope:scope,capability:capability,request:request)
    }
}
public typealias OperationLease=SourceAuthorizationLease
