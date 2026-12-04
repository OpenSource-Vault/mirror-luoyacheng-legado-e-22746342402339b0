// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import RuleEngine
import ScriptContextCore
import StorageCore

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
    public let allowScript:Bool
    public let allowLogin:Bool
    public let allowScriptNetwork:Bool
    public let scriptStorage:SQLiteSourceStore?
    public init(sourceID:String,origin:HTTPSOrigin,allowPOST:Bool=false,allowScript:Bool=false,allowLogin:Bool=false,allowScriptNetwork:Bool=false,scriptStorage:SQLiteSourceStore?=nil) {
        self.sourceID=sourceID;self.origin=origin;self.allowPOST=allowPOST;self.allowScript=allowScript;self.allowLogin=allowLogin;self.allowScriptNetwork=allowScriptNetwork;self.scriptStorage=scriptStorage
    }
    public func grantingScript(_ enabled:Bool)->SearchPermission {
        SearchPermission(sourceID:sourceID,origin:origin,allowPOST:allowPOST,allowScript:enabled || allowScript,allowLogin:allowLogin,allowScriptNetwork:allowScriptNetwork,scriptStorage:scriptStorage)
    }
    func scriptSession(source:SourceDocument)->SourceScriptSession{
        SourceScriptSession(sourceID:source.id,storage:allowScript ? scriptStorage:nil,expectedSource:source)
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
/// Online rule grammar: bounded selectors and literal regex/replacement only.
/// General imported regex, arbitrary XPath functions and dynamic templates remain denied.
public enum OnlineSelector {
    public static func validate(_ raw:String,list:Bool)throws {
        let rule=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !rule.isEmpty,rule.utf8.count<=512 else { throw SearchFailure.unsupported }
        if rule.contains("##"){
            guard !list else{throw SearchFailure.unsupported}
            let pieces=rule.components(separatedBy:"##")
            guard (2...3).contains(pieces.count),!pieces[0].isEmpty,
                  literalPattern(pieces[1]),pieces.count==2 || (!pieces[2].contains("$") && !pieces[2].contains("\\") && !pieces[2].contains("#")) else{throw SearchFailure.unsupported}
            try validate(pieces[0],list:false)
            return
        }
        var value=rule
        if list, value.first=="-" || value.first=="+" { value.removeFirst() }
        let mode=value.lowercased()
        if mode.hasPrefix("@regex:") || value.hasPrefix(":"){
            let pattern=String(value.dropFirst(mode.hasPrefix("@regex:") ? 7:1))
            guard !list,literalPattern(pattern) else{throw SearchFailure.unsupported}
            return
        }
        if mode.hasPrefix("@xpath:") || value.hasPrefix("//") || value.hasPrefix("./"){
            let xpath=mode.hasPrefix("@xpath:") ? String(value.dropFirst(7)):value
            try validateXPath(xpath,list:list)
            return
        }
        // Bounded same-mode compositions only; all branches must pass the
        // existing allowlist before any network request or rule execution.
        let operators=["&&","||","%%"].filter{value.contains($0)}
        if !operators.isEmpty {
            guard operators.count==1 else{throw SearchFailure.unsupported}
            let branches=value.components(separatedBy:operators[0]).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
            guard (2...8).contains(branches.count),branches.allSatisfy({!$0.isEmpty}) else{throw SearchFailure.unsupported}
            let json=branches[0].hasPrefix("$") || branches[0].lowercased().hasPrefix("@json:")
            for branch in branches {
                let isJSON=branch.hasPrefix("$") || branch.lowercased().hasPrefix("@json:")
                guard json==isJSON,!branch.hasPrefix("-"),!branch.hasPrefix("+") else{throw SearchFailure.unsupported}
                try validate(branch,list:list)
            }
            return
        }
        let lower=value.lowercased()
        if lower.hasPrefix("@json:"){value=String(value.dropFirst(6))}
        if value.hasPrefix("$") {
            // Simple field / array index / wildcard only. No filter, recursion or union.
            let pattern = #"^\$(?:\.[A-Za-z_][A-Za-z0-9_-]*|\[\*\]|\[-?[0-9]{1,5}\]|\['[A-Za-z0-9_ .-]{1,64}'\]|\["[A-Za-z0-9_ .-]{1,64}"\]|\[-?[0-9]{1,5}(?:,-?[0-9]{1,5}){1,7}\]|\[-?[0-9]{0,5}:-?[0-9]{0,5}(?::-?[0-9]{1,5})?\]){1,12}$"#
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
    private static func literalPattern(_ value:String)->Bool{
        !value.isEmpty && value.utf8.count<=128 && !value.contains(where:{"\\.^$*+?()[]{}|#".contains($0) || $0.isNewline || $0=="\0"})
    }
    private static func validateXPath(_ value:String,list:Bool)throws{
        // No axes, unions, arbitrary functions, wildcards, nested predicates,
        // or repeated descendant traversal. One leading //, then child steps.
        var raw=value
        if raw.hasPrefix("//"){raw=String(raw.dropFirst(2))}
        else if raw.hasPrefix("./"){raw=String(raw.dropFirst(2))}
        else if raw.hasPrefix("/"){raw=String(raw.dropFirst())}
        else{throw SearchFailure.unsupported}
        let steps=raw.split(separator:"/",omittingEmptySubsequences:false)
        guard !steps.isEmpty,steps.count<=8 else{throw SearchFailure.unsupported}
        let node = #"^[A-Za-z_][A-Za-z0-9_-]*(?:\[[1-9][0-9]{0,3}\]|\[@[A-Za-z_][A-Za-z0-9_-]*=(?:'[A-Za-z0-9_ .-]{1,64}'|"[A-Za-z0-9_ .-]{1,64}")\])?$"#
        for (index,step) in steps.enumerated(){
            if !list,index==steps.count-1,(step=="text()" || step.range(of:#"^@[A-Za-z_][A-Za-z0-9_-]{0,63}$"#,options:.regularExpression) != nil){continue}
            guard step.range(of:node,options:.regularExpression) != nil else{throw SearchFailure.unsupported}
        }
    }
}
public struct SearchPlan:Sendable {
    public let source:SourceDocument
    public let request:SourceRequest
    public let permission:SearchPermission
    private let rules:[String:String]
    private let reverse:Bool
    private let keyword:String
    private let page:Int
    public init(source:SourceDocument,keyword:String,page:Int=1,permission:SearchPermission,category:ExploreCategory?=nil)throws {
        try self.init(source:source,keyword:keyword,page:page,permission:permission,category:category,resolvedSearch:nil,approvedCategories:nil)
    }
    /// Explicit opt-in for whole-script search URL rules. Network and variable
    /// persistence have separate grants; result passes existing request checks.
    public static func prepare(source:SourceDocument,keyword:String,page:Int=1,permission:SearchPermission,allowScript:Bool=false,transport:(any BookPageTransport)?=nil)async throws->SearchPlan {
        guard !MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        let permission=permission.grantingScript(allowScript)
        guard let raw=source.fields["searchUrl"]?.string else {throw SearchFailure.unsupported}
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines),lower=trimmed.lowercased()
        guard lower.hasPrefix("@js:") || (lower.hasPrefix("<js>") && lower.hasSuffix("</js>")) else {
            return try SearchPlan(source:source,keyword:keyword,page:page,permission:permission)
        }
        guard permission.allowScript,source.kind == .book,source.enabled,source.id==permission.sourceID,
              let base=URL(string:source.url),HTTPSOrigin(base)==permission.origin,
              !keyword.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,keyword.utf8.count<=512,(1...100).contains(page)
        else{throw SearchFailure.permission}
        let values=try await OnlineRuleSession(source:source,permission:permission,transport:transport).strings(trimmed,in:"",baseURL:base,key:keyword,page:page)
        guard values.count==1,let resolved=values.first,!resolved.isEmpty,resolved.utf8.count<=8192 else{throw SearchFailure.invalidResponse}
        try Task.checkCancellation()
        return try SearchPlan(source:source,keyword:keyword,page:page,permission:permission,category:nil,resolvedSearch:resolved,approvedCategories:nil)
    }
    public static func prepareDiscovery(source:SourceDocument,category:ExploreCategory,page:Int=1,permission:SearchPermission,allowScript:Bool=false,transport:(any BookPageTransport)?=nil)async throws->SearchPlan {
        let permission=permission.grantingScript(allowScript)
        let categories=try await ExploreCategory.prepare(source,permission:permission,allowScript:permission.allowScript,transport:transport)
        return try SearchPlan(source:source,keyword:"",page:page,permission:permission,category:category,resolvedSearch:nil,approvedCategories:categories)
    }
    private init(source:SourceDocument,keyword:String,page:Int,permission:SearchPermission,category:ExploreCategory?,resolvedSearch:String?,approvedCategories:[ExploreCategory]?)throws {
        guard !MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        guard source.kind == .book,source.enabled,(source.bookType == .text || source.bookType == .image || source.bookType == .audio || source.bookType == .video) else { throw SearchFailure.disabled }
        guard (category != nil || !keyword.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty),keyword.utf8.count<=512,(1...100).contains(page),
              let base=URL(string:source.url),let origin=HTTPSOrigin(base),
              permission.sourceID==source.id,permission.origin==origin else { throw SearchFailure.permission }
        let search:String
        let fields:[String:JSONValue]
        if let category {
            let available=try approvedCategories ?? ExploreCategory.categories(source)
            guard source.discoveryEnabled,available.contains(category) else { throw SearchFailure.permission }
            search=category.rule
            if case .object(let explore)=source.fields["ruleExplore"],let list=explore["bookList"]?.string,!list.isEmpty { fields=explore }
            else if case .object(let fallback)=source.fields["ruleSearch"] { fields=fallback }
            else { throw SearchFailure.unsupported }
        } else {
            guard let raw=source.fields["searchUrl"]?.string,!raw.isEmpty,case .object(let searchFields)=source.fields["ruleSearch"] else { throw SearchFailure.unsupported }
            search=resolvedSearch ?? raw;fields=searchFields
        }
        var rules:[String:String]=[:]
        for key in ["bookList","name","bookUrl","author","coverUrl","intro","kind","lastChapter","wordCount"] {
            if let raw=fields[key]?.string?.trimmingCharacters(in:.whitespacesAndNewlines),!raw.isEmpty {
                try OnlineRuleSession.validate(raw,list:key=="bookList",permission:permission)
                rules[key]=raw
            }
        }
        guard var list=rules["bookList"],rules["name"] != nil,rules["bookUrl"] != nil else { throw SearchFailure.unsupported }
        reverse=list.hasPrefix("-")
        if list.hasPrefix("-") || list.hasPrefix("+"){list.removeFirst()}
        rules["bookList"]=list
        var request=try StaticRequestRule.compile(search,key:keyword,page:page,baseURL:base)
        request=try StaticPageRequest.validate(request,source:source,permission:permission)
        self.source=source;self.request=request;self.permission=permission;self.rules=rules;self.keyword=keyword;self.page=page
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
    public func parseOnline(_ response:SourceResponse,transport:(any BookPageTransport)?=nil)async throws->[SearchHit] {
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else { throw SearchFailure.invalidResponse }
        let html=try response.text()
        guard html.utf8.count<=512*1024 else { throw SearchFailure.limit }
        let engine=OnlineRuleSession(source:source,permission:permission,transport:transport)
        let nodes=try await engine.elements(rules["bookList"]!,in:html,baseURL:response.url,key:keyword,page:page)
        guard nodes.count<=200 else { throw SearchFailure.limit }
        var results:[SearchHit]=[],seen=Set<String>()
        for item in nodes {
            try Task.checkCancellation()
            guard item.utf8.count<=64*1024 else { throw SearchFailure.limit }
            func field(_ name:String,limit:Int=2048)async throws->String {
                guard let rule=rules[name] else{return ""}
                let value=try await engine.strings(rule,in:item,baseURL:response.url,key:keyword,page:page).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
                return String(value.prefix(limit))
            }
            func address(_ name:String)async throws->URL? {
                guard let rule=rules[name],
                      let value=try await engine.strings(rule,in:item,baseURL:response.url,resolveURLs:true,key:keyword,page:page).first,
                      value.utf8.count<=8192,let url=URL(string:value),permission.origin.allows(url) else { return nil }
                return url
            }
            let name=try await field("name",limit:512)
            guard !name.isEmpty,let book=try await address("bookUrl") else{continue}
            let hit=SearchHit(sourceID:source.id,sourceName:source.name,name:name,author:try await field("author",limit:512),
                              bookURL:book,coverURL:try await address("coverUrl"),intro:try await field("intro",limit:4096),
                              kind:try await field("kind"),lastChapter:try await field("lastChapter"),wordCount:try await field("wordCount"))
            if seen.insert(hit.id).inserted { results.append(hit) }
        }
        if reverse{results.reverse()}
        return results
    }
}
