// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore

/// Manually supplied credential, never populated by imported source scripts.
/// Stored under a separate origin-bound Keychain account when opted in.
public enum LoginCredentialKind:String,CaseIterable,Sendable,Codable{
    case bearer,apiKey
    public var header:String{self == .bearer ? "Authorization":"X-API-Key"}
}
struct LoginCredential:Codable,Equatable,Sendable{
    let kind:LoginCredentialKind
    let value:String
    init(kind:LoginCredentialKind,value:String)throws{
        guard !value.isEmpty,value.utf8.count<=4096,
              value.utf8.allSatisfy({(33...126).contains($0)}) else{throw WebLoginError.denied}
        self.kind=kind;self.value=value
    }
    func apply(to request:SourceRequest,policy:LoginPolicy)throws->SourceRequest{
        guard policy.origin.allows(request.url),
              !request.headers.keys.contains(where:{["authorization","x-api-key","cookie","proxy-authorization"].contains($0.lowercased())})
        else{throw WebLoginError.denied}
        var copy=request
        copy.headers[kind.header]=kind == .bearer ? "Bearer "+value:value
        return copy
    }
    static func decode(_ data:Data)throws->Self{
        guard data.count<=8192 else{throw WebLoginError.limit}
        let decoded=try JSONDecoder().decode(Self.self,from:data)
        return try Self(kind:decoded.kind,value:decoded.value)
    }
}
