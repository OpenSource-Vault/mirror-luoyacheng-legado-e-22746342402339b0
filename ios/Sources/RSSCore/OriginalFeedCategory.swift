// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE RssSourceExtensions.sortUrls: name::url separated by && or newline.
import Foundation
import CryptoKit
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import RuleEngine

public struct OriginalFeedCategory:Identifiable,Equatable,Sendable{
    public let title:String
    public let rule:String
    public var id:String{
        if title.isEmpty{return ""}
        return SHA256.hash(data:Data((title+"\n"+rule).utf8)).map{String(format:"%02x",$0)}.joined()
    }
    public static func usesScript(_ source:SourceDocument)->Bool{
        OnlineRuleSession.isScript(source.fields["sortUrl"]?.string ?? "")
    }
    public static func categories(_ source:SourceDocument)throws->[Self]{
        guard !usesScript(source) else{throw SearchFailure.permission}
        return try parse(source.fields["sortUrl"]?.string ?? "",source:source)
    }
    public static func prepare(_ source:SourceDocument)async throws->[Self]{
        guard usesScript(source) else{return try categories(source)}
        guard let url=URL(string:source.url),let origin=HTTPSOrigin(url),let rule=source.fields["sortUrl"]?.string else{throw SearchFailure.permission}
        let permission=SearchPermission(sourceID:source.id,origin:origin).grantingScript(true)
        let values=try await OnlineRuleSession(source:source,permission:permission).strings(rule,in:"",baseURL:url)
        return try parse(values.joined(separator:"\n"),source:source)
    }
    private static func parse(_ raw:String,source:SourceDocument)throws->[Self]{
        guard source.kind == .rss,source.enabled,let base=URL(string:source.url),let origin=HTTPSOrigin(base),raw.utf8.count<=64*1024 else{throw SearchFailure.permission}
        var result:[Self]=[],seen=Set<String>()
        for line in raw.replacingOccurrences(of:"&&",with:"\n").split(whereSeparator:\.isNewline){
            guard let marker=line.range(of:"::") else{continue}
            let title=String(line[..<marker.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)
            let rule=String(line[marker.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines)
            guard !title.isEmpty,title.utf8.count<=256,!rule.isEmpty,let request=try? StaticRequestRule.compile(rule,key:"",page:1,baseURL:base),origin.allows(request.url) else{continue}
            let item=Self(title:title,rule:rule)
            if seen.insert(item.id).inserted{result.append(item)}
            guard result.count<=32 else{throw SearchFailure.limit}
        }
        if result.isEmpty{
            let raw=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            if source.fields["singleUrl"] == .bool(true),!raw.isEmpty,!raw.contains("::"),let request=try? StaticRequestRule.compile(raw,key:"",page:1,baseURL:base),origin.allows(request.url){
                return [Self(title:"",rule:raw)]
            }
            return [Self(title:"",rule:source.url)]
        }
        return result
    }
}
