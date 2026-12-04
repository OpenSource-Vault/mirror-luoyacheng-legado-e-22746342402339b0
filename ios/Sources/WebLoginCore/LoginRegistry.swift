// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore

/// Retain a single origin-bound HTTP client per source login session.
/// Persistent storage is opt-in. Session cookies remain in memory.
public actor LoginRegistry {
    private let vault:any CookieVault
    private var clients:[String:SourceHTTPClient]=[:]
    private var busy:Set<String>=[]
    public init(vault:any CookieVault) { self.vault=vault }
    public func client(for policy:LoginPolicy) async throws->SourceHTTPClient {
        let id=policy.vaultID
        guard !busy.contains(id) else { throw WebLoginError.notReady }
        if let client=clients[id] { return client }
        busy.insert(id);defer{busy.remove(id)}
        let client=SourceHTTPClient(rate:policy.rate,cookiesEnabled:true,maxConcurrent:2,maxBytes:256*1024,loginOrigin:policy.origin)
        if let data=try vault.load(sourceID:id) {
            guard data.count<=256*1024 else { throw WebLoginError.cookieQuota }
            try await client.replaceLoginCookies(policy.validatedCookies(CookieSnapshot.decode(data)))
        }
        clients[id]=client
        return client
    }
    /// Serialize explicitly authorized page requests against logout and cookie replacement.
    /// Require a nonempty existing session; do not send an anonymous fallback.
    public func performAuthenticated(_ request:SourceRequest,for policy:LoginPolicy,responseLimit:Int=256*1024)async throws->SourceResponse{
        guard policy.origin.allows(request.url) else{throw WebLoginError.denied}
        let client=try await client(for:policy),id=policy.vaultID
        guard !busy.contains(id) else{throw WebLoginError.notReady}
        busy.insert(id);defer{busy.remove(id)}
        guard !(try await client.loginCookies()).isEmpty else{throw WebLoginError.notReady}
        try Task.checkCancellation()
        return try await client.perform(request,responseLimit:responseLimit)
    }
    public func cookies(for policy:LoginPolicy) async throws->[HTTPCookie] {
        let client=try await client(for:policy)
        return try await client.loginCookies()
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
            if persist { try vault.save(data,sourceID:id) }
            else { try vault.remove(sourceID:id) }
        } catch {
            try? await client.replaceLoginCookies(old)
            throw error
        }
    }
    /// Local logout only, does not revoke the server-side session.
    public func clear(_ policy:LoginPolicy) async throws {
        let id=policy.vaultID
        guard !busy.contains(id) else { throw WebLoginError.notReady }
        busy.insert(id);defer{busy.remove(id)}
        if let client=clients[id] { try await client.clearCookies() }
        try vault.remove(sourceID:id)
        clients.removeValue(forKey:id)
    }
}
