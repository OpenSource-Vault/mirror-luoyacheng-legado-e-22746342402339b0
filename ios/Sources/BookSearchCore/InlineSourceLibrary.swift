// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore

/// Inline library resolution plus explicitly authorized single remote library.
/// No persistent shared mutable global scope or execution during import.
public enum InlineSourceLibrary {
    public static func resolveAuthorized(_ source:SourceDocument,permission:SearchPermission,transport:(any BookPageTransport)?)async throws->String{
        guard let raw=source.fields["jsLib"]?.string else{return try resolve(source,allowMain:true)}
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let urlText:String
        if trimmed.hasPrefix("{"),let value=try? JSONDecoder().decode(JSONValue.self,from:Data(trimmed.utf8)),case .object(let entries)=value{
            guard entries.count==1,let entry=entries.values.first?.string else{throw SearchFailure.unsupported}
            urlText=entry
        }else if let url=URL(string:trimmed),url.scheme != nil,url.host != nil{urlText=trimmed}
        else{return try resolve(source,allowMain:true)}
        guard permission.allowScript,permission.allowScriptNetwork,!permission.allowLogin,
              source.enabled,source.id==permission.sourceID,
              let base=URL(string:source.url),HTTPSOrigin(base)==permission.origin,
              let transport,urlText.utf8.count<=8192,let url=URL(string:urlText),permission.origin.allows(url) else{throw SearchFailure.permission}
        // No credentials or POST. Uses the same source-bound rate gate.
        let grant=SearchPermission(sourceID:source.id,origin:permission.origin)
        let response=try await transport.fetchPage(SourceRequest(url:url),source:source,permission:grant)
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=128*1024 else{throw SearchFailure.invalidResponse}
        let script=try response.text()
        guard !script.isEmpty,script.utf8.count<=128*1024,!script.contains("\0") else{throw SearchFailure.limit}
        try Task.checkCancellation()
        return script
    }
    public static func resolve(_ source:SourceDocument,allowMain:Bool=false)throws->String{
        if !allowMain,let main=source.fields["mainJs"],main != .null,main != .string(""){
            guard let text=main.string,text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw SearchFailure.unsupported}
        }
        guard let raw=source.fields["jsLib"],raw != .null else{return ""}
        guard let library=raw.string else{throw SearchFailure.unsupported}
        let trimmed=library.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty else{return ""}
        guard library.utf8.count<=128*1024,!library.contains("\0") else{throw SearchFailure.limit}
        // Upstream interprets JSON maps as remote library references. Do not
        // silently evaluate them as code or fetch an unapproved dependency.
        if trimmed.hasPrefix("{"),let value=try? JSONDecoder().decode(JSONValue.self,from:Data(trimmed.utf8)),case .object=value{throw SearchFailure.unsupported}
        if let url=URL(string:trimmed),url.scheme != nil, url.host != nil{throw SearchFailure.unsupported}
        return library
    }
}
