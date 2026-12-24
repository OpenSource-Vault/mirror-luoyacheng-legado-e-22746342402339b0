// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import RuleEngine
import ScriptContextCore
import StorageCore
import CryptoKit

public enum SearchFailure:Error,LocalizedError {
    case disabled,unsupported,permission,invalidResponse,limit
    public var errorDescription:String? {
        switch self {
        case .disabled:return "书源已停用或类型不支持"
        case .unsupported:return "暂不支持此书源规则，请更新书源或换源"
        case .permission:return "未授权的请求来源或方法"
        case .invalidResponse:return "页面内容与规则不符，请检查站点或更新书源"
        case .limit:return "已达到处理上限，请尝试其他书源"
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
    public let authorization:SourceAuthorizationLease?
    public init(sourceID:String,origin:HTTPSOrigin,allowPOST:Bool=false,allowScript:Bool=false,allowLogin:Bool=false,allowScriptNetwork:Bool=false,scriptStorage:SQLiteSourceStore?=nil,authorization:SourceAuthorizationLease?=nil) {
        self.sourceID=sourceID;self.origin=origin;self.allowPOST=allowPOST;self.allowScript=allowScript;self.allowLogin=allowLogin;self.allowScriptNetwork=allowScriptNetwork;self.scriptStorage=scriptStorage;self.authorization=authorization
    }
    public func isReusable(for source:SourceDocument,issuer:SourceAuthorizationStore)->Bool{
        guard source.enabled,source.id==sourceID,
              let url=URL(string:source.url),HTTPSOrigin(url)==origin,
              let lease=authorization,lease.sourceKey==sourceID,lease.isIssued(by:issuer),
              lease.isActive(capability:allowLogin ? .login:.page),
              !allowScriptNetwork || lease.isActive(capability:.script) else{return false}
        return true
    }
    public func grantingScript(_ enabled:Bool)->SearchPermission {
        SearchPermission(sourceID:sourceID,origin:origin,allowPOST:allowPOST,allowScript:enabled || allowScript,allowLogin:allowLogin,allowScriptNetwork:allowScriptNetwork,scriptStorage:scriptStorage,authorization:authorization)
    }
    /// Narrow a grant without dropping its original revocable lease.
    public func anonymousScriptGrant(allowPOST post:Bool=false)throws->SearchPermission{
        guard allowScriptNetwork,!allowLogin,
              authorization.map({$0.sourceKey==sourceID && $0.isActive(capability:.script)}) ?? true else{throw SearchFailure.permission}
        return SearchPermission(sourceID:sourceID,origin:origin,allowPOST:post && allowPOST,allowScriptNetwork:true,authorization:authorization)
    }
    func scriptSession(source:SourceDocument,sharedScope:Bool=false)->SourceScriptSession{
        SourceScriptSession(sourceID:source.id,storage:allowScript ? scriptStorage:nil,expectedSource:source,sharedScope:sharedScope && allowScript && !allowLogin && !allowScriptNetwork,authorizationCheck:{
            guard let url=URL(string:source.url) else{return false}
            return self.allows(SourceRequest(url:url))
        },commitLease:authorization,commitCapability:allowLogin ? .login:.page)
    }
    public func allows(_ request:SourceRequest)->Bool {
        (authorization.map{$0.sourceKey==sourceID && $0.allows(request,capability:allowLogin ? .login:.page)} ?? true) &&
        origin.allows(request.url) && (request.method == .get || (allowScriptNetwork && request.method == .head) || (allowPOST && request.method == .post))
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
    public var requestRule:String?=nil
    public var id:String {
        let base="\(sourceID.utf8.count):\(sourceID)\(bookURL.absoluteString)"
        guard let requestRule else{return base}
        // Canonical extracted options are produced by RuleRequestAddress.
        // Keep existing plain URL IDs stable; do not expose options in UI IDs.
        let digest=SHA256.hash(data:Data(requestRule.utf8)).map{String(format:"%02x",$0)}.joined()
        return "\(base.utf8.count):\(base):request:\(digest)"
    }
}
/// Online rule grammar: bounded selectors, JSONPath predicates and restricted regex.
/// General imported regex, arbitrary XPath functions and dynamic templates remain denied.
public enum OnlineSelector {
    public static func validate(_ raw:String,list:Bool)throws {
        do{try BoundedOnlineSelector.validate(raw,list:list)}
        catch{throw SearchFailure.unsupported}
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
        try self.init(source:source,keyword:keyword,page:page,permission:permission,category:category,resolvedSearch:nil,approvedCategories:nil,resolvedRequest:nil)
    }
    /// Explicit opt-in for whole-script search URL rules. Network and variable
    /// persistence have separate grants; result passes existing request checks.
    public static func prepare(source:SourceDocument,keyword:String,page:Int=1,permission:SearchPermission,allowScript:Bool=false,transport:(any BookPageTransport)?=nil)async throws->SearchPlan {
        guard !MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        let permission=permission.grantingScript(allowScript)
        guard let raw=source.fields["searchUrl"]?.string else {throw SearchFailure.unsupported}
        guard source.kind == .book,source.enabled,source.id==permission.sourceID,
              let base=URL(string:source.url),HTTPSOrigin(base)==permission.origin,
              !keyword.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,keyword.utf8.count<=512,(1...100).contains(page)
        else{throw SearchFailure.permission}
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines),lower=trimmed.lowercased()
        let resolved:String
        if lower.hasPrefix("@js:") || (lower.hasPrefix("<js>") && lower.hasSuffix("</js>") && lower.components(separatedBy:"<js>").count==2){
            guard permission.allowScript else{throw SearchFailure.permission}
            let values=try await OnlineRuleSession(source:source,permission:permission,transport:transport).strings(trimmed,in:"",baseURL:base,key:keyword,page:page)
            guard values.count==1,let value=values.first,!value.isEmpty,value.utf8.count<=8192 else{throw SearchFailure.invalidResponse}
            resolved=value
        }else if lower.contains("<js>"){
            resolved=try await InlineRequestExpression.mixed(trimmed,source:source,permission:permission,key:keyword,page:page,base:base)
        }else{resolved=trimmed}
        let request=try await InlineRequestExpression.request(resolved,source:source,permission:permission,key:keyword,page:page,base:base)
        return try SearchPlan(source:source,keyword:keyword,page:page,permission:permission,category:nil,resolvedSearch:nil,approvedCategories:nil,resolvedRequest:request)
    }
    public static func prepareDiscovery(source:SourceDocument,category:ExploreCategory,page:Int=1,permission:SearchPermission,allowScript:Bool=false,transport:(any BookPageTransport)?=nil)async throws->SearchPlan {
        let permission=permission.grantingScript(allowScript)
        let categories=try await ExploreCategory.prepare(source,permission:permission,allowScript:permission.allowScript,transport:transport)
        guard categories.contains(category),let base=URL(string:source.url) else{throw SearchFailure.permission}
        let raw=category.rule
        let resolved=raw.lowercased().contains("<js>") ? try await InlineRequestExpression.mixed(raw,source:source,permission:permission,key:"",page:page,base:base):raw
        let request=try await InlineRequestExpression.request(resolved,source:source,permission:permission,key:"",page:page,base:base)
        return try SearchPlan(source:source,keyword:"",page:page,permission:permission,category:category,resolvedSearch:nil,approvedCategories:categories,resolvedRequest:request)
    }
    private init(source:SourceDocument,keyword:String,page:Int,permission:SearchPermission,category:ExploreCategory?,resolvedSearch:String?,approvedCategories:[ExploreCategory]?,resolvedRequest:SourceRequest?)throws {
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
                do{try OnlineRuleSession.validate(raw,list:key=="bookList",permission:permission);rules[key]=raw}
                catch{if key != "coverUrl"{throw error}}
            }
        }
        guard var list=rules["bookList"],rules["name"] != nil,rules["bookUrl"] != nil else { throw SearchFailure.unsupported }
        reverse=list.hasPrefix("-")
        if list.hasPrefix("-") || list.hasPrefix("+"){list.removeFirst()}
        rules["bookList"]=list
        var request=try resolvedRequest ?? StaticRequestRule.compile(search,key:keyword,page:page,baseURL:base)
        request=try StaticPageRequest.validate(request,source:source,permission:permission)
        self.source=source;self.request=request;self.permission=permission;self.rules=rules;self.keyword=keyword;self.page=page
    }
    public func parse(_ response:SourceResponse)throws->[SearchHit] {
        guard permission.allows(SourceRequest(url:response.url)),(200..<300).contains(response.status),response.data.count<=512*1024 else { throw SearchFailure.invalidResponse }
        let html=try response.text()
        guard html.utf8.count<=512*1024 else { throw SearchFailure.limit }
        let engine=ScriptDOMArena()
        let nodes=try engine.values(rules["bookList"]!,in:.string(html),baseURL:response.url)
        guard nodes.count<=200 else { throw SearchFailure.limit }
        var results:[SearchHit]=[],seen=Set<String>()
        for item in nodes {
            try Task.checkCancellation()
            try engine.validateValue(item,maxBytes:64*1024)
            func field(_ name:String,limit:Int=2048)throws->String {
                guard let rule=rules[name] else{return ""}
                let value=try engine.readStrings(rule,in:item,baseURL:response.url).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
                return String(value.prefix(limit))
            }
            func address(_ name:String)throws->URL? {
                do{
                    guard let rule=rules[name],let value=try engine.readStrings(rule,in:item,baseURL:response.url,resolveURLs:true).first,value.utf8.count<=8192,let url=URL(string:value),HTTPSOrigin(url) != nil else{return nil}
                    return url
                }catch is CancellationError{throw CancellationError()}catch{try Task.checkCancellation();return nil}
            }
            let name=try field("name",limit:512)
            guard !name.isEmpty,let rule=rules["bookUrl"],
                  let raw=try engine.readStrings(rule,in:item,baseURL:response.url).first(where:{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}),
                  let book=try? RuleRequestAddress.resolve(raw,base:response.url,source:source,permission:permission) else{continue}
            var hit=SearchHit(sourceID:source.id,sourceName:source.name,name:name,author:try field("author",limit:512),
                              bookURL:book.url,coverURL:try address("coverUrl"),intro:try field("intro",limit:4096),
                              kind:try field("kind"),lastChapter:try field("lastChapter"),wordCount:try field("wordCount"))
            hit.requestRule=book.rule
            if seen.insert(hit.id).inserted { results.append(hit) }
        }
        guard permission.allows(SourceRequest(url:response.url)) else{throw SearchFailure.permission}
        if reverse{results.reverse()}
        return results
    }
    public func parseOnline(_ response:SourceResponse,transport:(any BookPageTransport)?=nil)async throws->[SearchHit] {
        guard permission.allows(SourceRequest(url:response.url)),(200..<300).contains(response.status),response.data.count<=512*1024 else { throw SearchFailure.invalidResponse }
        let html=try response.text()
        guard html.utf8.count<=512*1024 else { throw SearchFailure.limit }
        let engine=OnlineRuleSession(source:source,permission:permission,transport:transport)
        let nodes=try await engine.values(rules["bookList"]!,in:.string(html),baseURL:response.url,key:keyword,page:page)
        guard nodes.count<=200 else { throw SearchFailure.limit }
        var results:[SearchHit]=[],seen=Set<String>()
        for item in nodes {
            try Task.checkCancellation()
            try await engine.validateValue(item,maxBytes:64*1024)
            func field(_ name:String,limit:Int=2048)async throws->String {
                guard let rule=rules[name] else{return ""}
                let value=try await engine.strings(rule,in:item,baseURL:response.url,key:keyword,page:page).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
                return String(value.prefix(limit))
            }
            func address(_ name:String)async throws->URL? {
                do{
                    guard let rule=rules[name],let value=try await engine.strings(rule,in:item,baseURL:response.url,resolveURLs:true,key:keyword,page:page).first,value.utf8.count<=8192,let url=URL(string:value),HTTPSOrigin(url) != nil else{return nil}
                    return url
                }catch is CancellationError{throw CancellationError()}catch{try Task.checkCancellation();guard permission.allows(SourceRequest(url:response.url)) else{throw SearchFailure.permission};return nil}
            }
            let name=try await field("name",limit:512)
            guard !name.isEmpty,let rule=rules["bookUrl"],
                  let raw=try await engine.strings(rule,in:item,baseURL:response.url,key:keyword,page:page).first(where:{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}),
                  let book=try? RuleRequestAddress.resolve(raw,base:response.url,source:source,permission:permission) else{continue}
            var hit=SearchHit(sourceID:source.id,sourceName:source.name,name:name,author:try await field("author",limit:512),
                              bookURL:book.url,coverURL:try await address("coverUrl"),intro:try await field("intro",limit:4096),
                              kind:try await field("kind"),lastChapter:try await field("lastChapter"),wordCount:try await field("wordCount"))
            hit.requestRule=book.rule
            if seen.insert(hit.id).inserted { results.append(hit) }
        }
        guard permission.allows(SourceRequest(url:response.url)) else{throw SearchFailure.permission}
        if reverse{results.reverse()}
        return results
    }
}
