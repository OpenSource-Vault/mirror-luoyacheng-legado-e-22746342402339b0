// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore
import RuleEngine
import SourceCore
import CryptoKit
import SigmaCore

/// Preserve static request options separately from the local book/chapter
/// identity. Revalidate them on every replay; never persist a grant or Cookie.
/// Inspired by the separate resolvedRuleURL concept in Aminark/legado-ios,
/// implemented here against our existing CCSSNE request and authorization types.
public struct RuleRequestAddress:Sendable{
    public let url:URL
    public let rule:String?
    public static func resolve(_ raw:String,base:URL,source:SourceDocument,permission:SearchPermission)throws->RuleRequestAddress{
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty,value.utf8.count<=8192,!value.contains("\0") else{throw SearchFailure.invalidResponse}
        guard !value.contains("{{"),!value.lowercased().contains("<js>"),!value.lowercased().contains("@js:") else{throw SearchFailure.unsupported}
        if let marker=value.range(of:#",\s*\{"#,options:.regularExpression){
            // These are already extracted links, not search templates. Do not
            // replay unresolved expressions with a different key/page context.
            guard !value.contains("{{") else{throw SearchFailure.unsupported}
            let request=try StaticRequestRule.compile(value,key:"",page:1,baseURL:base)
            _=try StaticPageRequest.validate(request,source:source,permission:permission)
            let options=try RequestOptions.decode("{"+value[marker.upperBound...])
            let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
            let suffix=String(decoding:try encoder.encode(options),as:UTF8.self)
            return RuleRequestAddress(url:request.url,rule:request.url.absoluteString+","+suffix)
        }
        guard !value.contains("}}"),let url=URL(string:value,relativeTo:base)?.absoluteURL,permission.origin.allows(url) else{throw SearchFailure.permission}
        return RuleRequestAddress(url:url,rule:nil)
    }
    /// Extracted links are data even when a trusted source script produced
    /// them. A script may forward an untrusted server value. Only source
    /// definitions may enter the expression runtime; never evaluate output again.
    public static func preparePagination(_ raw:String,base:URL,source:SourceDocument,permission:SearchPermission,page:Int)async throws->SourceRequest{
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty,value.utf8.count<=8192,!value.contains("\0"),(1...100).contains(page),permission.allows(SourceRequest(url:base)) else{throw SearchFailure.permission}
        guard !InlineRequestExpression.requiresScript(value) else{throw SearchFailure.permission}
        let request=try StaticPageRequest.validate(StaticRequestRule.compile(value,key:"",page:page,baseURL:base),source:source,permission:permission)
        try Task.checkCancellation()
        guard permission.allows(request) else{throw SearchFailure.permission}
        return request
    }
    /// Prepare a bounded ordered list before any listed page is fetched.
    /// Output from a server or rule is data; never evaluate new JS here.
    public static func preparePaginationList(_ links:[String],base:URL,source:SourceDocument,permission:SearchPermission,firstPage:Int,maxCount:Int=7)async throws->[SourceRequest]{
        guard (0...31).contains(maxCount),links.count<=maxCount else{throw SearchFailure.limit}
        var requests:[SourceRequest]=[],seen=Set<String>()
        for (offset,link) in links.enumerated(){
            try Task.checkCancellation()
            let request=try await preparePagination(link,base:base,source:source,permission:permission,page:firstPage+offset)
            if seen.insert(fingerprint(request)).inserted{requests.append(request)}
        }
        return requests
    }
    /// A cycle key includes the full effective request. Distinct POST pages
    /// at the same URL must not collapse, while identical requests still do.
    public static func fingerprint(_ request:SourceRequest,canonicalURL:URL?=nil)->String{
        var parts=URLComponents(url:canonicalURL ?? request.url,resolvingAgainstBaseURL:false)
        parts?.fragment=nil
        if parts?.port==443{parts?.port=nil}
        var data=Data()
        func append(_ bytes:Data){
            data.append(contentsOf:withUnsafeBytes(of:UInt64(bytes.count).bigEndian){Array($0)})
            data.append(bytes)
        }
        append(Data((parts?.url ?? canonicalURL ?? request.url).absoluteString.utf8))
        append(Data(request.method.rawValue.utf8))
        for key in request.headers.keys.sorted(by:{$0.lowercased()<$1.lowercased()}){
            append(Data(key.lowercased().utf8));append(Data(request.headers[key]!.utf8))
        }
        append(request.body ?? Data())
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    public static func request(url:URL,rule:String?,source:SourceDocument,permission:SearchPermission)throws->SourceRequest{
        let input:SourceRequest
        if let rule{
            guard rule.utf8.count<=8192,!rule.contains("{{"),
                  rule.range(of:#",\s*\{"#,options:.regularExpression) != nil else{throw SearchFailure.unsupported}
            input=try StaticRequestRule.compile(rule,key:"",page:1,baseURL:url)
            guard input.url==url else{throw SearchFailure.permission}
        }else{input=SourceRequest(url:url)}
        return try StaticPageRequest.validate(input,source:source,permission:permission)
    }
}
