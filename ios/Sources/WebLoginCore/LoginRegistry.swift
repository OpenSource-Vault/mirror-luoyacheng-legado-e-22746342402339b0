// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore

/// Retain a single origin-bound HTTP client per source login session.
/// Persistent storage is opt-in. Session cookies remain in memory.
public actor LoginRegistry {
    private let vault:any CookieVault
    private var clients:[String:SourceHTTPClient]=[:]
    private var busy:Set<String>=[]
    private var manual:[String:LoginCredential]=[:]
    private var loadedCredentials=Set<String>()
    private var cookieGeneration:[String:UInt64]=[:]
    private var invalidationTasks:[String:Task<Void,Never>]=[:]
    private var cleanupFailed=Set<String>()
    private let protocolClasses:[AnyClass]?
    public nonisolated let authorizationStore:SourceAuthorizationStore
    public init(vault:any CookieVault,protocolClasses:[AnyClass]?=nil,authorizationStore:SourceAuthorizationStore=SourceAuthorizationStore()) { self.vault=vault;self.protocolClasses=protocolClasses;self.authorizationStore=authorizationStore }
    /// Call only at an explicit user confirmation boundary.
    public nonisolated func authorize(_ policy:LoginPolicy,allowPOST:Bool=false)throws->LoginPolicy{
        let lease=try authorizationStore.grant(sourceKey:policy.sourceID,origin:policy.origin,expiresAt:Date().addingTimeInterval(1800),allowPOST:allowPOST,allowLogin:true,purpose:.login)
        return try policy.withAuthorization(lease)
    }
    private func credentialID(_ policy:LoginPolicy)->String{"manual-credential:"+policy.vaultID}
    private func observeInvalidation(_ policy:LoginPolicy,lease:SourceAuthorizationLease){
        let id=policy.vaultID,generation=lease.generationAtIssue
        invalidationTasks[id]?.cancel()
        let events=lease.generationInvalidations()
        invalidationTasks[id]=Task{[weak self] in
            for await _ in events{
                guard !Task.isCancelled else{return}
                await self?.invalidate(policy,generation:generation)
                return
            }
        }
    }
    private func invalidate(_ policy:LoginPolicy,generation:UInt64)async{
        let id=policy.vaultID
        // A delayed notification may never erase a newer generation.
        guard cookieGeneration[id]==generation else{return}
        let old=clients.removeValue(forKey:id)
        cookieGeneration.removeValue(forKey:id)
        manual.removeValue(forKey:id);loadedCredentials.insert(id)
        invalidationTasks.removeValue(forKey:id)
        do{
            try vault.remove(sourceID:id)
            try vault.remove(sourceID:credentialID(policy))
            cleanupFailed.remove(id)
        }catch{cleanupFailed.insert(id)}
        try? await old?.invalidateAndClearCookies()
    }
    private func credential(_ policy:LoginPolicy)throws->LoginCredential?{
        let id=policy.vaultID
        if !loadedCredentials.contains(id){
            if let data=try vault.load(sourceID:credentialID(policy)){manual[id]=try LoginCredential.decode(data)}
            loadedCredentials.insert(id)
        }
        return manual[id]
    }
    /// Only indicates configuration; never returns the secret to UI or scripts.
    public func hasManualCredential(for policy:LoginPolicy)throws->Bool{
        guard !busy.contains(policy.vaultID) else{throw WebLoginError.notReady}
        return try credential(policy) != nil
    }
    public func saveManualCredential(kind:LoginCredentialKind,value:String,for policy:LoginPolicy,persist:Bool)throws{
        let id=policy.vaultID
        guard !busy.contains(id) else{throw WebLoginError.notReady}
        let item=try LoginCredential(kind:kind,value:value)
        if persist{try vault.save(JSONEncoder().encode(item),sourceID:credentialID(policy))}
        else{try vault.remove(sourceID:credentialID(policy))}
        manual[id]=item;loadedCredentials.insert(id)
    }
    public func clearManualCredential(for policy:LoginPolicy)throws{
        let id=policy.vaultID
        guard !busy.contains(id) else{throw WebLoginError.notReady}
        try vault.remove(sourceID:credentialID(policy))
        manual.removeValue(forKey:id);loadedCredentials.insert(id)
    }
    public func client(for policy:LoginPolicy) async throws->SourceHTTPClient {
        guard policy.isAuthorized,policy.authorization.map({$0.isIssued(by:authorizationStore)}) ?? true else{throw WebLoginError.denied}
        let id=policy.vaultID
        guard !busy.contains(id) else { throw WebLoginError.notReady }
        busy.insert(id);defer{busy.remove(id)}
        if cleanupFailed.contains(id){
            try vault.remove(sourceID:id)
            try vault.remove(sourceID:credentialID(policy))
            cleanupFailed.remove(id)
        }
        if let lease=policy.authorization{
            let generation=lease.generationAtIssue
            // No previous-generation cookie or credential may be injected into
            // a new epoch. Clear lazily before first use, including after a
            // direct source-wide revoke without a registry.clear call.
            if cookieGeneration[id] != generation && (cookieGeneration[id] != nil || generation>0){
                if let old=clients[id]{try await old.invalidateAndClearCookies()}
                try vault.remove(sourceID:id)
                try vault.remove(sourceID:credentialID(policy))
                manual.removeValue(forKey:id);loadedCredentials.insert(id)
                clients.removeValue(forKey:id)
            }
            guard policy.isAuthorized else{throw WebLoginError.denied}
            if cookieGeneration[id] != generation || invalidationTasks[id]==nil{
                cookieGeneration[id]=generation
                observeInvalidation(policy,lease:lease)
            }
        }
        if let client=clients[id] { return client }
        let client=SourceHTTPClient(rate:policy.rate,cookiesEnabled:true,maxConcurrent:2,maxBytes:512*1024,protocolClasses:protocolClasses,loginOrigin:policy.origin)
        if let data=try vault.load(sourceID:id) {
            guard data.count<=256*1024 else { throw WebLoginError.cookieQuota }
            try await client.replaceLoginCookies(policy.validatedCookies(CookieSnapshot.decode(data)))
        }
        guard policy.isAuthorized else{try? await client.invalidateAndClearCookies();throw WebLoginError.denied}
        clients[id]=client
        return client
    }
    /// Serialize explicitly authorized page requests against logout and cookie replacement.
    /// Require a nonempty existing session; do not send an anonymous fallback.
    public func performAuthenticated(_ request:SourceRequest,for policy:LoginPolicy,responseLimit:Int=256*1024)async throws->SourceResponse{
        guard let lease=policy.authorization,lease.isIssued(by:authorizationStore),policy.allows(request) else{throw WebLoginError.denied}
        let client=try await client(for:policy),id=policy.vaultID
        guard !busy.contains(id) else{throw WebLoginError.notReady}
        busy.insert(id);defer{busy.remove(id)}
        let item=try credential(policy)
        let cookies=try await client.loginCookies()
        guard item != nil || !cookies.isEmpty else{throw WebLoginError.notReady}
        guard !request.headers.keys.contains(where:{["authorization","x-api-key","cookie","proxy-authorization"].contains($0.lowercased())}) else{throw WebLoginError.denied}
        guard policy.allows(request) else{throw WebLoginError.denied}
        let prepared=try item?.apply(to:request,policy:policy) ?? request
        try Task.checkCancellation()
        let response=try await client.performAuthorized(prepared,authorization:lease,capability:.login,responseLimit:responseLimit,additionalCheck:{policy.allows(request)})
        guard policy.allows(request) else{throw WebLoginError.denied}
        return response
    }
    public func cookies(for policy:LoginPolicy) async throws->[HTTPCookie] {
        let client=try await client(for:policy)
        let values=try await client.loginCookies()
        guard policy.isAuthorized else{throw WebLoginError.denied}
        return values
    }
    /// No automatic verification of login success: the user confirms the website state.
    public func save(_ cookies:[HTTPCookie],for policy:LoginPolicy,persist:Bool) async throws {
        let client=try await client(for:policy)
        let id=policy.vaultID
        guard !busy.contains(id) else { throw WebLoginError.notReady }
        busy.insert(id);defer{busy.remove(id)}
        let filtered=try policy.validatedCookies(cookies)
        let old=try await client.loginCookies()
        let data=try CookieSnapshot.encode(filtered)
        guard data.count<=256*1024 else { throw WebLoginError.cookieQuota }
        try await client.replaceLoginCookies(filtered)
        do {
            guard policy.isAuthorized else{throw WebLoginError.denied}
            if persist { try vault.save(data,sourceID:id) }
            else { try vault.remove(sourceID:id) }
        } catch {
            try? await client.replaceLoginCookies(old)
            throw error
        }
    }
    /// Local logout only, does not revoke the server-side session.
    public func clear(_ policy:LoginPolicy) async throws {
        // Revoke before any potentially busy cookie cleanup.
        try authorizationStore.revoke(sourceKey:policy.sourceID)
        let id=policy.vaultID
        guard !busy.contains(id) else { throw WebLoginError.notReady }
        busy.insert(id);defer{busy.remove(id)}
        if let client=clients[id] { try await client.clearCookies() }
        try vault.remove(sourceID:id)
        try vault.remove(sourceID:credentialID(policy))
        manual.removeValue(forKey:id);loadedCredentials.insert(id)
        clients.removeValue(forKey:id);cookieGeneration.removeValue(forKey:id)
        invalidationTasks.removeValue(forKey:id)?.cancel()
        cleanupFailed.remove(id)
    }
}
