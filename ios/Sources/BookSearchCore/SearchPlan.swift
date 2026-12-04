// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import RuleEngine

public enum SearchFailure:Error,LocalizedError {
    case disabled,unsupported,permission,invalidResponse,limit
    public var errorDescription:String? {
        switch self {
        case .disabled:return "书源已停用或类型不支持"
        case .unsupported:return "搜索规则超出当前静态兼容范围"
        case .permission:return "未授权的请求来源或方法"
        case .invalidResponse:return "响应或解析结果不符合预期"
        case .limit:return "搜索超过资源限制"
        }
    }
}
public struct SearchPermission:Sendable {
    public let sourceID:String
    public let origin:HTTPSOrigin
    public let allowPOST:Bool
    public init(sourceID:String,origin:HTTPSOrigin,allowPOST:Bool=false) {
        self.sourceID=sourceID;self.origin=origin;self.allowPOST=allowPOST
    }
    public func allows(_ request:SourceRequest)->Bool {
        origin.allows(request.url) && (request.method == .get || (allowPOST && request.method == .post))
    }
}
public struct SearchHit:Identifiable,Equatable,Sendable {
    public let sourceID:String
    public let sourceName:String
    public let name:String
    public let author:String
    public let bookURL:URL
    public let coverURL:URL?
    public let intro:String
    public let kind:String
    public let lastChapter:String
    public let wordCount:String
    public var id:String { "\(sourceID.utf8.count):\(sourceID)\(bookURL.absoluteString)" }
}
/// The online path deliberately accepts a much narrower grammar than offline
/// RuleEngine: no imported regex, XPath functions, scripts or dynamic templates.
public enum OnlineSelector {
    public static func validate(_ raw:String,list:Bool)throws {
        let rule=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !rule.isEmpty,rule.utf8.count<=512,!rule.contains("##") else { throw SearchFailure.unsupported }
        var value=rule
        if list, value.first=="-" || value.first=="+" { value.removeFirst() }
        let lower=value.lowercased()
        if lower.hasPrefix("@json:"){value=String(value.dropFirst(6))}
        if value.hasPrefix("$") {
            // Simple field / array index / wildcard only. No filter, recursion or union.
            let pattern = #"^\$(?:\.[A-Za-z_][A-Za-z0-9_-]*|\[\*\]|\[[0-9]{1,5}\]){1,12}$"#
            guard value.range(of:pattern,options:.regularExpression) != nil else { throw SearchFailure.unsupported }
            return
        }
        if lower.hasPrefix("@css:"){value=String(value.dropFirst(5))}
        // Simple tag, class, id, descendant and child selectors, plus legacy @ chains.
        // No pseudo selectors, quoted selectors, XPath, replacement or mixed modes.
        let parts=value.split(separator:"@",omittingEmptySubsequences:false)
        guard !parts.isEmpty,parts.count<=8 else { throw SearchFailure.unsupported }
        let selectorParts=list ? parts : Array(parts.dropLast())
        if !list,parts.count==1 {
            guard ["text","html"].contains(value) else { throw SearchFailure.unsupported }
            return
        }
        let pattern = #"^[A-Za-z0-9_.#* >-]{1,256}$"#
        for part in selectorParts {
            guard part.range(of:pattern,options:.regularExpression) != nil,
                  !part.contains("  "),part.split(whereSeparator:{$0==" " || $0==">"}).count<=8 else { throw SearchFailure.unsupported }
        }
        if !list {
            guard let field=parts.last,
                  field.range(of:#"^[A-Za-z_][A-Za-z0-9_-]{0,63}$"#,options:.regularExpression) != nil,
                  !["ownText","all"].contains(field) else { throw SearchFailure.unsupported }
        }
    }
}
public struct SearchPlan:Sendable {
    public let source:SourceDocument
    public let request:SourceRequest
    public let permission:SearchPermission
    private let rules:[String:String]
    private let reverse:Bool
    public init(source:SourceDocument,keyword:String,page:Int=1,permission:SearchPermission,category:ExploreCategory?=nil)throws {
        guard source.kind == .book,source.enabled,(source.bookType == .text || source.bookType == .image || source.bookType == .audio || source.bookType == .video) else { throw SearchFailure.disabled }
        guard (category != nil || !keyword.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty),keyword.utf8.count<=512,(1...100).contains(page),
              let base=URL(string:source.url),let origin=HTTPSOrigin(base),
              permission.sourceID==source.id,permission.origin==origin else { throw SearchFailure.permission }
        let search:String
        let fields:[String:JSONValue]
        if let category {
            guard source.discoveryEnabled,try ExploreCategory.categories(source).contains(category) else { throw SearchFailure.permission }
            search=category.rule
            if case .object(let explore)=source.fields["ruleExplore"],let list=explore["bookList"]?.string,!list.isEmpty { fields=explore }
            else if case .object(let fallback)=source.fields["ruleSearch"] { fields=fallback }
            else { throw SearchFailure.unsupported }
        } else {
            guard let raw=source.fields["searchUrl"]?.string,!raw.isEmpty,case .object(let searchFields)=source.fields["ruleSearch"] else { throw SearchFailure.unsupported }
            search=raw;fields=searchFields
        }
        var rules:[String:String]=[:]
        for key in ["bookList","name","bookUrl","author","coverUrl","intro","kind","lastChapter","wordCount"] {
            if let raw=fields[key]?.string?.trimmingCharacters(in:.whitespacesAndNewlines),!raw.isEmpty {
                try OnlineSelector.validate(raw,list:key=="bookList")
                rules[key]=raw
            }
        }
        guard var list=rules["bookList"],rules["name"] != nil,rules["bookUrl"] != nil else { throw SearchFailure.unsupported }
        reverse=list.hasPrefix("-")
        if list.hasPrefix("-") || list.hasPrefix("+"){list.removeFirst()}
        rules["bookList"]=list
        var request=try StaticRequestRule.compile(search,key:keyword,page:page,baseURL:base)
        request=try StaticPageRequest.validate(request,source:source,permission:permission)
        self.source=source;self.request=request;self.permission=permission;self.rules=rules
    }
    public func parse(_ response:SourceResponse)throws->[SearchHit] {
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else { throw SearchFailure.invalidResponse }
        let html=try response.text()
        guard html.utf8.count<=512*1024 else { throw SearchFailure.limit }
        let engine=RuleEngine()
        let nodes=try engine.elements(rules["bookList"]!,in:html)
        guard nodes.count<=200 else { throw SearchFailure.limit }
        var results:[SearchHit]=[],seen=Set<String>()
        for item in nodes {
            try Task.checkCancellation()
            guard item.utf8.count<=64*1024 else { throw SearchFailure.limit }
            func field(_ name:String,limit:Int=2048)throws->String {
                guard let rule=rules[name] else{return ""}
                let value=try engine.strings(rule,in:item).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
                return String(value.prefix(limit))
            }
            func address(_ name:String)throws->URL? {
                guard let rule=rules[name],
                      let value=try engine.strings(rule,in:item,baseURL:response.url,resolveURLs:true).first,
                      value.utf8.count<=8192,let url=URL(string:value),permission.origin.allows(url) else { return nil }
                return url
            }
            let name=try field("name",limit:512)
            guard !name.isEmpty,let book=try address("bookUrl") else{continue}
            let hit=SearchHit(sourceID:source.id,sourceName:source.name,name:name,author:try field("author",limit:512),
                              bookURL:book,coverURL:try address("coverUrl"),intro:try field("intro",limit:4096),
                              kind:try field("kind"),lastChapter:try field("lastChapter"),wordCount:try field("wordCount"))
            if seen.insert(hit.id).inserted { results.append(hit) }
        }
        if reverse{results.reverse()}
        return results
    }
}
