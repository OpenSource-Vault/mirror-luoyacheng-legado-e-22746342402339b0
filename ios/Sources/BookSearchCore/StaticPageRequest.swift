import Foundation
import NetworkCore
import SourceCore
import SigmaCore
public enum StaticPageRequest {
    public static func validate(_ input:SourceRequest,source:SourceDocument,permission:SearchPermission)throws->SourceRequest {
        guard source.enabled,source.id==permission.sourceID,let base=URL(string:source.url),let origin=HTTPSOrigin(base),origin==permission.origin else { throw SearchFailure.permission }
        var request=input
        // Request-level options override source defaults only when names are identical
        // case-insensitively. Sensitive headers are denied, never silently removed.
        if let raw=source.fields["header"],raw != .null,raw != .string("") {
            let decoded:JSONValue
            if let text=raw.string { decoded=try JSONDecoder().decode(JSONValue.self,from:Data(text.utf8)) }
            else { decoded=raw }
            guard case .object(let headers)=decoded else { throw SearchFailure.unsupported }
            for (name,value) in headers {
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
