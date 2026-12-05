// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum SourceAuthorizationCapability:Sendable{
    case page,script,login
}
public enum SourceAuthorizationError:Error{case invalid,denied}
public struct SourceAuthorization:Codable,Sendable{
    public let sourceKey:String
    public let originHost:String
    public let generation:UUID
    public let expiresAt:Date
    public let allowPOST:Bool
    public let allowScriptNetwork:Bool
    public let allowLogin:Bool
}
/// Host-owned store. Only explicit grants create leases; never import grants
/// from book-source JSON. This version supports exact HTTPS origins only.
public final class SourceAuthorizationStore:@unchecked Sendable{
    private let lock=NSLock()
    private let vault:(any CookieVault)?
    private let now:@Sendable ()->Date
    private var records:[String:SourceAuthorization]=[:]
    private var blocked=Set<String>()
    public init(persistence:(any CookieVault)?=nil,now:@escaping @Sendable ()->Date={Date()}){
        self.vault=persistence;self.now=now
    }
    #if canImport(Security)
    public static func keychain()->SourceAuthorizationStore{
        SourceAuthorizationStore(persistence:KeychainCookieVault(service:"org.opensourcevault.legado.reader.authorization"))
    }
    #endif
    private func valid(_ key:String)->Bool{!key.isEmpty && key.utf8.count<=8192 && !key.contains("\0")}
    private func read(_ key:String)throws->SourceAuthorization?{
        guard valid(key),!blocked.contains(key) else{return nil}
        if let value=records[key]{return value}
        guard let data=try vault?.load(sourceID:key) else{return nil}
        guard data.count<=16*1024 else{throw SourceAuthorizationError.invalid}
        let value=try JSONDecoder().decode(SourceAuthorization.self,from:data)
        guard value.sourceKey==key else{throw SourceAuthorizationError.invalid}
        records[key]=value
        return value
    }
    public func grant(sourceKey:String,origin:HTTPSOrigin,expiresAt:Date,allowPOST:Bool=false,allowScriptNetwork:Bool=false,allowLogin:Bool=false)throws->SourceAuthorizationLease{
        lock.lock();defer{lock.unlock()}
        guard valid(sourceKey),expiresAt>now(),expiresAt.timeIntervalSince(now())<=365*24*3600 else{throw SourceAuthorizationError.invalid}
        let value=SourceAuthorization(sourceKey:sourceKey,originHost:origin.host,generation:UUID(),expiresAt:expiresAt,allowPOST:allowPOST,allowScriptNetwork:allowScriptNetwork,allowLogin:allowLogin)
        try vault?.save(JSONEncoder().encode(value),sourceID:sourceKey)
        records[sourceKey]=value;blocked.remove(sourceKey)
        return SourceAuthorizationLease(store:self,sourceKey:sourceKey,generation:value.generation)
    }
    public func lease(sourceKey:String)throws->SourceAuthorizationLease{
        lock.lock();defer{lock.unlock()}
        guard let value=try read(sourceKey),value.expiresAt>now() else{throw SourceAuthorizationError.denied}
        return SourceAuthorizationLease(store:self,sourceKey:sourceKey,generation:value.generation)
    }
    /// In-memory revocation takes effect even if removal fails; callers must
    /// surface persistence failures before treating logout as durable.
    public func revoke(sourceKey:String)throws{
        lock.lock();defer{lock.unlock()}
        guard valid(sourceKey) else{throw SourceAuthorizationError.invalid}
        blocked.insert(sourceKey);records.removeValue(forKey:sourceKey)
        try vault?.remove(sourceID:sourceKey)
    }
    fileprivate func check(key:String,generation:UUID,capability:SourceAuthorizationCapability,request:SourceRequest?)->Bool{
        lock.lock();defer{lock.unlock()}
        guard let value=try? read(key),value.generation==generation,value.expiresAt>now() else{return false}
        switch capability{
        case .page:break
        case .script:guard value.allowScriptNetwork else{return false}
        case .login:guard value.allowLogin else{return false}
        }
        guard let request else{return true}
        guard HTTPSOrigin(request.url)?.host==value.originHost else{return false}
        return request.method != .post || value.allowPOST
    }
}
public struct SourceAuthorizationLease:Sendable{
    private let store:SourceAuthorizationStore
    public let sourceKey:String
    private let generation:UUID
    fileprivate init(store:SourceAuthorizationStore,sourceKey:String,generation:UUID){
        self.store=store;self.sourceKey=sourceKey;self.generation=generation
    }
    public func isActive(capability:SourceAuthorizationCapability)->Bool{
        store.check(key:sourceKey,generation:generation,capability:capability,request:nil)
    }
    public func allows(_ request:SourceRequest,capability:SourceAuthorizationCapability)->Bool{
        store.check(key:sourceKey,generation:generation,capability:capability,request:request)
    }
}
