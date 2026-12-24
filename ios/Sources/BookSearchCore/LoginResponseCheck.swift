// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import JavaScriptRuntime
import JavaScriptBridge

public enum LoginCheckFailure: Error { case rejected }

/// Conservative StrResponse compatibility. Only explicitly authorized login
/// checks see the response. No host networking, cookies, credentials, retries,
/// response fabrication, or persistent state. The original response is retained.
public enum LoginResponseCheck{
    public static func script(_ source:SourceDocument)->String?{
        guard let raw=source.fields["loginCheckJs"]?.string else{return nil}
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        return text.isEmpty ? nil:text
    }
    public static func verify(_ response:SourceResponse,source:SourceDocument,permission:SearchPermission)async throws{
        guard permission.allowLogin,let raw=script(source) else{return}
        guard permission.allowScript,source.enabled,source.id==permission.sourceID,
              let base=URL(string:source.url),HTTPSOrigin(base)==permission.origin,
              permission.origin.allows(response.url),(200..<300).contains(response.status),
              response.data.count<=512*1024,raw.utf8.count<=64*1024,!raw.contains("\0") else{throw SearchFailure.permission}
        let lower=raw.lowercased()
        let code=lower.hasPrefix("@js:") ? String(raw.dropFirst(4)):
            (lower.hasPrefix("<js>") && lower.hasSuffix("</js>") ? String(raw.dropFirst(4).dropLast(5)):raw)
        do{
            let body=try response.text()
            let safeHeaders:Set<String>=["content-type","content-length","last-modified","etag","cache-control"]
            let headers=response.headers.filter{safeHeaders.contains($0.key.lowercased())}
            let payload:JSONValue = .object(["body":.string(body),"code":.integer(Int64(response.status)),
                "url":.string(response.url.absoluteString),"headers":.object(headers.mapValues{.string($0)})])
            let library=try InlineSourceLibrary.resolve(source,allowMain:true)
            let checked=try await ScriptRuntime().evaluate("""
            (() => {
                const payload=globalThis.result, code=globalThis.src;
                const result=Object.freeze({
                    body:()=>payload.body,code:()=>payload.code,
                    url:()=>payload.url,statusCode:()=>payload.code,
                    header:key=>Object.entries(payload.headers).find(([name])=>name.toLowerCase()===String(key).toLowerCase())?.[1] ?? null,
                    headers:()=>Object.freeze(Object.assign(Object.create(null),payload.headers)),
                    isSuccessful:()=>payload.code>=200&&payload.code<300
                });
                const checked=eval(code);
                return checked===result || checked===true;
            })()
            """,utilities:JavaUtilityBridge(),bindings:["result":payload,"src":.string(code),"baseUrl":.string(response.url.absoluteString)],library:library)
            try Task.checkCancellation()
            guard checked == .bool(true),permission.allows(SourceRequest(url:response.url)) else{throw SearchFailure.permission}
        }catch is CancellationError{throw CancellationError()}
        catch{
            try Task.checkCancellation()
            // Never expose script-thrown errors that could contain response data.
            guard permission.allows(SourceRequest(url:response.url)) else { throw SearchFailure.permission }
            throw LoginCheckFailure.rejected
        }
    }
}
