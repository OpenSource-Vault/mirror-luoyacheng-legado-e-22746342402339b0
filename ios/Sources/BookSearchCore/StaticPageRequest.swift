import Foundation
import NetworkCore
import SourceCore
import SigmaCore
import ScriptContextCore
import JavaScriptRuntime
public enum StaticPageRequest {
    private static func dynamic(_ source:SourceDocument)->String?{
        guard let raw=source.fields["header"]?.string else{return nil}
        let rule=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        return OnlineRuleSession.isScript(rule) ? rule:nil
    }
    /// Synchronous plan preflight does not execute scripts. The real transport
    /// must call prepare, which resolves the dynamic defaults before sending.
    public static func validate(_ input:SourceRequest,source:SourceDocument,permission:SearchPermission)throws->SourceRequest {
        try validate(input,source:source,permission:permission,resolved:nil)
    }
    public static func prepare(_ input:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceRequest{
        _=try validate(input,source:source,permission:permission)
        guard let rule=dynamic(source) else{return try validate(input,source:source,permission:permission)}
        guard permission.allowScript,let base=URL(string:source.url) else{throw SearchFailure.permission}
        // Header scripts run offline with sanitized metadata, no host bridge,
        // network, cache, cookie, or persisted state. Only inline libraries.
        let lib=try InlineSourceLibrary.resolve(source,allowMain:true)
        let body=rule.lowercased().hasPrefix("@js:") ? String(rule.dropFirst(4)):String(rule.dropFirst(4).dropLast(5))
        let context=SourceScriptContext(source:source.fields,baseURL:base,url:input.url.absoluteString)
        let value=try await ScriptRuntime().evaluate(body,bindings:context.bindings,library:lib)
        let decoded:JSONValue
        if let text=value.string{decoded=try JSONDecoder().decode(JSONValue.self,from:Data(text.utf8))}
        else{decoded=value}
        guard case .object=decoded else{throw SearchFailure.unsupported}
        try Task.checkCancellation()
        return try validate(input,source:source,permission:permission,resolved:decoded)
    }
    private static func validate(_ input:SourceRequest,source:SourceDocument,permission:SearchPermission,resolved:JSONValue?)throws->SourceRequest {
        guard source.enabled,source.id==permission.sourceID,let base=URL(string:source.url),let origin=HTTPSOrigin(base),origin==permission.origin else { throw SearchFailure.permission }
        var request=input
        // Request-level options override source defaults only when names are identical
        // case-insensitively. Sensitive headers are denied, never silently removed.
        if let raw=source.fields["header"],raw != .null,raw != .string("") {
            let decoded:JSONValue
            if dynamic(source) != nil{
                guard permission.allowScript else{throw SearchFailure.permission}
                decoded=resolved ?? .object([:])
            }else if let text=raw.string { decoded=try JSONDecoder().decode(JSONValue.self,from:Data(text.utf8)) }
            else { decoded=raw }
            guard case .object(let headers)=decoded else { throw SearchFailure.unsupported }
            var names=Set<String>()
            for (name,value) in headers {
                guard names.insert(name.lowercased()).inserted else{throw SearchFailure.permission}
                guard let text=value.string else { throw SearchFailure.unsupported }
                if !request.headers.keys.contains(where:{$0.caseInsensitiveCompare(name) == .orderedSame}) {
                    request.headers[name]=text
                }
            }
        }
        guard permission.allows(request),(request.body?.count ?? 0)<=64*1024,request.headers.count<=16 else { throw SearchFailure.permission }
        let safe:Set<String>=["accept","accept-language","content-type","user-agent","referer"]
        var names=Set<String>()
        for (name,value) in request.headers {
            let lower=name.lowercased()
            guard safe.contains(lower),names.insert(lower).inserted,value.utf8.count<=2048,
                  !value.contains("\r"),!value.contains("\n"),!value.contains("{{"),!value.lowercased().contains("@js:"),!value.lowercased().contains("<js>"),!value.contains("\0") else { throw SearchFailure.permission }
            if lower=="referer" {
                guard let url=URL(string:value),origin.allows(url) else { throw SearchFailure.permission }
            }
        }
        return request
    }
}
