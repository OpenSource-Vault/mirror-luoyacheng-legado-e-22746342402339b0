// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum SourceAuthorizationCapability:Sendable{case page,script,login}
public enum SourceOperationPurpose:String,Sendable{case search,detail,login,check,script,other}
public enum SourceAuthorizationError:Error{case invalid,denied}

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
    let generation:UInt64
    let expiresAt:Date
    let purpose:SourceOperationPurpose
    let allowPOST:Bool
    let allowScriptNetwork:Bool
    let allowLogin:Bool
}
public final class SourceAuthorizationStore:@unchecked Sendable{
    private let lock=NSLock()
    private let vault:(any CookieVault)?
    private let now:@Sendable ()->Date
    private var records:[String:SourceAuthorization]=[:]
    private var latest:[String:OperationScope]=[:]
    public init(persistence:(any CookieVault)?=nil,now:@escaping @Sendable ()->Date={Date()}){
        self.vault=persistence;self.now=now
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
    private func next(_ value:UInt64)throws->UInt64{
        guard value<UInt64.max else{throw SourceAuthorizationError.invalid}
        return value+1
    }
    public func grant(sourceKey:String,origin:HTTPSOrigin,expiresAt:Date,allowPOST:Bool=false,allowScriptNetwork:Bool=false,allowLogin:Bool=false,purpose:SourceOperationPurpose = .other)throws->SourceAuthorizationLease{
        lock.lock();defer{lock.unlock()}
        let current=now()
        guard valid(sourceKey),expiresAt>current,expiresAt.timeIntervalSince(current)<=365*24*3600 else{throw SourceAuthorizationError.invalid}
        let old=try read(sourceKey)
        // The host change is a source-level policy change; rotate the epoch.
        // Reauthorization after revoke uses the already advanced epoch.
        let generation:UInt64
        if let old,old.originHost != origin.host,!old.revoked{generation=try next(old.generation)}
        else{generation=old?.generation ?? 0}
        let value=SourceAuthorization(sourceKey:sourceKey,originHost:origin.host,generation:generation,revoked:false)
        try vault?.save(JSONEncoder().encode(value),sourceID:sourceKey)
        records[sourceKey]=value
        let scope=OperationScope(id:UUID(),generation:generation,expiresAt:expiresAt,purpose:purpose,allowPOST:allowPOST,allowScriptNetwork:allowScriptNetwork,allowLogin:allowLogin)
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
        lock.lock();defer{lock.unlock()}
        guard valid(sourceKey) else{throw SourceAuthorizationError.invalid}
        let old=try read(sourceKey)
        let value=SourceAuthorization(sourceKey:sourceKey,originHost:old?.originHost ?? "",generation:try next(old?.generation ?? 0),revoked:true)
        records[sourceKey]=value;latest.removeValue(forKey:sourceKey)
        try vault?.save(JSONEncoder().encode(value),sourceID:sourceKey)
    }
    fileprivate func check(key:String,scope:OperationScope,capability:SourceAuthorizationCapability,request:SourceRequest?)->Bool{
        lock.lock();defer{lock.unlock()}
        guard let value=try? read(key),!value.revoked,value.generation==scope.generation,scope.expiresAt>now() else{return false}
        switch capability{
        case .page:break
        case .script:guard scope.allowScriptNetwork else{return false}
        case .login:guard scope.allowLogin else{return false}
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
    public var purpose:SourceOperationPurpose{scope.purpose}
    fileprivate init(store:SourceAuthorizationStore,sourceKey:String,scope:OperationScope){
        self.store=store;self.sourceKey=sourceKey;self.scope=scope
    }
    public func isIssued(by store:SourceAuthorizationStore)->Bool{self.store === store}
    public func isActive(capability:SourceAuthorizationCapability)->Bool{
        store.check(key:sourceKey,scope:scope,capability:capability,request:nil)
    }
    public func allows(_ request:SourceRequest,capability:SourceAuthorizationCapability)->Bool{
        store.check(key:sourceKey,scope:scope,capability:capability,request:request)
    }
}
public typealias OperationLease=SourceAuthorizationLease
