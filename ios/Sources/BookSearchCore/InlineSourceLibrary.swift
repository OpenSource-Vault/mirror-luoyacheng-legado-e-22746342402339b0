// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore

/// Inline library resolution plus explicitly authorized ordered remote libraries.
/// No persistent shared mutable global scope or execution during import.
public enum InlineSourceLibrary {
    private static let maxBytes=128*1024
    private static let maxInlineBytes=256*1024
    private static let maxLibraries=6
    /// Decode a flat JSON string map without losing its declared dependency order.
    /// JSONDecoder validates each string (including escapes and Unicode); reject
    /// duplicate keys and nested/non-string values rather than silently reordering.
    private static func orderedURLs(_ text:String)throws->[String]{
        let bytes=Array(text.utf8)
        guard bytes.count<=maxBytes else{throw SearchFailure.limit}
        var i=0
        func whitespace(){while i<bytes.count,[9,10,13,32].contains(bytes[i]){i+=1}}
        func consume(_ byte:UInt8)->Bool{
            whitespace()
            guard i<bytes.count,bytes[i]==byte else{return false}
            i+=1;return true
        }
        func string()throws->String{
            whitespace()
            let start=i
            guard consume(34) else{throw SearchFailure.unsupported}
            var escaped=false
            while i<bytes.count{
                let byte=bytes[i];i+=1
                if escaped{escaped=false}
                else if byte==92{escaped=true}
                else if byte==34{
                    return try JSONDecoder().decode(String.self,from:Data(bytes[start..<i]))
                }
            }
            throw SearchFailure.unsupported
        }
        guard consume(123) else{throw SearchFailure.unsupported}
        var keys=Set<String>(),urls:[String]=[]
        if consume(125){whitespace();guard i==bytes.count else{throw SearchFailure.unsupported};return []}
        while true{
            let key=try string()
            guard !key.isEmpty,key.utf8.count<=256,keys.insert(key).inserted,consume(58) else{throw SearchFailure.unsupported}
            let value=try string()
            guard !value.isEmpty,value.utf8.count<=8192,urls.count<maxLibraries else{throw SearchFailure.limit}
            urls.append(value)
            if consume(125){break}
            guard consume(44) else{throw SearchFailure.unsupported}
        }
        whitespace()
        guard i==bytes.count else{throw SearchFailure.unsupported}
        return urls
    }
    public static func resolveAuthorized(_ source:SourceDocument,permission:SearchPermission,transport:(any BookPageTransport)?)async throws->String{
        guard let raw=source.fields["jsLib"]?.string else{return try resolve(source,allowMain:true)}
        guard raw.utf8.count<=maxInlineBytes,!raw.contains("\0") else{throw SearchFailure.limit}
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let urlTexts:[String]
        if trimmed.hasPrefix("{"),let value=try? JSONDecoder().decode(JSONValue.self,from:Data(trimmed.utf8)),case .object=value{
            urlTexts=try orderedURLs(trimmed)
        }else if let url=URL(string:trimmed),url.scheme != nil,url.host != nil{urlTexts=[trimmed]}
        else{return try resolve(source,allowMain:true)}
        if urlTexts.isEmpty{return ""}
        guard permission.allowScript,permission.allowScriptNetwork,!permission.allowLogin,
              source.enabled,source.id==permission.sourceID,
              let base=URL(string:source.url),HTTPSOrigin(base)==permission.origin,
              let transport else{throw SearchFailure.permission}
        // Preflight all dependencies before the first request. No credentials,
        // cross-origin redirects or POST. Preserve the declaration order.
        let urls=try urlTexts.map{raw -> URL in
            guard raw.utf8.count<=8192,let url=URL(string:raw),permission.origin.allows(url) else{throw SearchFailure.permission}
            return url
        }
        let grant=try permission.anonymousScriptGrant()
        var combined="",fetched:[URL:String]=[:]
        for url in urls{
            try Task.checkCancellation()
            let script:String
            if let existing=fetched[url]{script=existing}
            else{
                let request=SourceRequest(url:url)
                guard grant.allows(request) else{throw SearchFailure.permission}
                let response=try await transport.fetchPage(request,source:source,permission:grant)
                guard grant.allows(request) else{throw SearchFailure.permission}
                guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=maxBytes else{throw SearchFailure.invalidResponse}
                script=try response.text()
                guard !script.isEmpty,script.utf8.count<=maxBytes,!script.contains("\0") else{throw SearchFailure.limit}
                fetched[url]=script
            }
            let separator=combined.isEmpty ? "":"\n;\n"
            guard combined.utf8.count+separator.utf8.count+script.utf8.count<=maxBytes else{throw SearchFailure.limit}
            combined+=separator+script
        }
        try Task.checkCancellation()
        guard urls.allSatisfy({grant.allows(SourceRequest(url:$0))}) else{throw SearchFailure.permission}
        return combined
    }
    public static func resolve(_ source:SourceDocument,allowMain:Bool=false)throws->String{
        if !allowMain,let main=source.fields["mainJs"],main != .null,main != .string(""){
            guard let text=main.string,text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw SearchFailure.unsupported}
        }
        guard let raw=source.fields["jsLib"],raw != .null else{return ""}
        guard let library=raw.string else{throw SearchFailure.unsupported}
        let trimmed=library.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty else{return ""}
        guard library.utf8.count<=maxInlineBytes,!library.contains("\0") else{throw SearchFailure.limit}
        // Upstream interprets JSON maps as remote library references. Do not
        // silently evaluate them as code or fetch an unapproved dependency.
        if trimmed.hasPrefix("{"),let value=try? JSONDecoder().decode(JSONValue.self,from:Data(trimmed.utf8)),case .object=value{throw SearchFailure.unsupported}
        if let url=URL(string:trimmed),url.scheme != nil, url.host != nil{throw SearchFailure.unsupported}
        return library
    }
}
