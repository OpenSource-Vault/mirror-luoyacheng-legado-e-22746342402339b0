// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import RuleEngine
import ScriptContextCore
import ScriptNetworkCore
import JavaScriptRuntime

public struct ExploreCategory:Identifiable,Equatable,Sendable {
    public let title:String
    public let rule:String
    public var id:String { "\(title.utf8.count):\(title)\(rule)" }
    public static func categories(_ source:SourceDocument)throws->[ExploreCategory] {
        guard source.kind == .book,source.enabled,source.discoveryEnabled else { return [] }
        guard let raw=source.fields["exploreUrl"]?.string?.trimmingCharacters(in:.whitespacesAndNewlines),!raw.isEmpty else { return [] }
        return try parse(raw,source:source)
    }
    public static func usesScript(_ source:SourceDocument)->Bool{
        let rule=(source.fields["exploreUrl"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return rule.hasPrefix("@js:") || (rule.hasPrefix("<js>") && rule.hasSuffix("</js>"))
    }
    /// User-approved category calculation; network requires a separate anonymous grant.
    /// Each returned URL must still
    /// pass the static request compiler and exact-origin authorization.
    public static func prepare(_ source:SourceDocument,permission:SearchPermission,allowScript:Bool=false,transport:(any BookPageTransport)?=nil)async throws->[ExploreCategory]{
        guard source.kind == .book,source.enabled,source.discoveryEnabled,source.id==permission.sourceID,
              let base=URL(string:source.url),HTTPSOrigin(base)==permission.origin else{throw SearchFailure.permission}
        guard usesScript(source) else{
            return try parse(source.fields["exploreUrl"]?.string ?? "",source:source,allowDynamic:allowScript || permission.allowScript)
        }
        let permission=permission.grantingScript(allowScript)
        guard permission.allowScript,let raw=source.fields["exploreUrl"]?.string else{throw SearchFailure.permission}
        let library=try await InlineSourceLibrary.resolveAuthorized(source,permission:permission,transport:transport)
        let network:SourceScriptNetwork?
        if permission.allowScriptNetwork {
            guard let transport,!permission.allowLogin else{throw SearchFailure.permission}
            network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base],allowPOST:false,maxRequests:6,authorization:permission.authorization),transport:AuthorizedScriptTransport(source:source,permission:permission,transport:transport),baseURL:base)
        }else{network=nil}
        let result=try await permission.scriptSession(source:source).evaluate(raw,context:SourceScriptContext(source:source.fields,baseURL:base),library:library,limits:ScriptLimits(milliseconds:network == nil ? 1000:15000),additional:network)
        try Task.checkCancellation()
        let output:String
        switch result{
        case .string(let value):output=value
        case .array:output=String(decoding:try JSONEncoder().encode(result),as:UTF8.self)
        default:throw SearchFailure.invalidResponse
        }
        return try parse(output,source:source,allowDynamic:true)
    }
    private static func parse(_ raw:String,source:SourceDocument,allowDynamic:Bool=false)throws->[ExploreCategory]{
        guard raw.utf8.count<=64*1024,!raw.lowercased().contains("@js:"),!raw.lowercased().contains("<js>") else { throw SearchFailure.unsupported }
        let raw=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        var pairs:[(String,String)]=[]
        if raw.hasPrefix("[") {
            guard case .array(let items)=try JSONDecoder().decode(JSONValue.self,from:Data(raw.utf8)),items.count<=100 else { throw SearchFailure.limit }
            for item in items {
                guard case .object(let fields)=item,let title=fields["title"]?.string,let url=fields["url"]?.string,
                      (fields["type"]?.string ?? "url")=="url" else { continue }
                pairs.append((title,url))
            }
        } else {
            for line in raw.replacingOccurrences(of:"&&",with:"\n").split(whereSeparator:\.isNewline) {
                guard let split=line.range(of:"::") else { continue }
                pairs.append((String(line[..<split.lowerBound]),String(line[split.upperBound...])))
            }
        }
        guard pairs.count<=100 else { throw SearchFailure.limit }
        var seen=Set<String>()
        return pairs.compactMap { title,rule in
            let title=title.trimmingCharacters(in:.whitespacesAndNewlines),rule=rule.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !title.isEmpty,title.utf8.count<=256,!rule.isEmpty,rule.utf8.count<=8192,
                  let base=URL(string:source.url),let origin=HTTPSOrigin(base) else { return nil }
            // Function-style JS discovery receives a category token as data;
            // only the separately authorized network bridge may make requests.
            if !MainSourceEngine.isMain(source){
                if InlineRequestExpression.requiresScript(rule){guard allowDynamic else{return nil}}
                else{guard let request=try? StaticRequestRule.compile(rule,key:"",page:1,baseURL:base),origin.allows(request.url) else{return nil}}
            }
            let category=ExploreCategory(title:title,rule:rule)
            return seen.insert(category.id).inserted ? category:nil
        }
    }
}
