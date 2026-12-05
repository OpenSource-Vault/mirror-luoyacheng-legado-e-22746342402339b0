// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import RuleEngine
import BookSearchCore

public struct ReviewDetail:Equatable,Sendable,Identifiable{
    public let id:String
    public let name:String
    public let badge:String
    public let content:String
    public let replies:[ReviewReply]
}
public struct ReviewReply:Equatable,Sendable,Identifiable{
    public let id:String
    public let name:String
    public let badge:String
    public let content:String
}
/// Static, read-only detail rules. No guessed write protocol or credentials.
public struct ReviewDetailPlan:Sendable{
    public let request:SourceRequest
    private let source:SourceDocument
    private let permission:SearchPermission
    private let rules:[String:String]
    public init(source:SourceDocument,chapter:ChapterRecord,permission:SearchPermission,paragraphIndex:Int)throws{
        guard source.kind == .book,source.enabled,source.bookType == .text,
              chapter.fields["isVolume"] != .bool(true),chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),
              let chapterURL=URL(string:chapter.requestURL),permission.origin.allows(chapterURL),
              (0..<10000).contains(paragraphIndex),case .object(let fields)=source.fields["ruleReview"],fields["enabled"] != .bool(false),
              let template=fields["reviewDetailUrl"]?.string,template.contains("{{chapterUrl}}"),template.contains("{{paragraphIndex}}"),
              template.utf8.count<=8192,!template.contains(","),!template.contains("<"),!template.lowercased().contains("@js:") else{throw SearchFailure.unsupported}
        var rules:[String:String]=[:]
        for key in ["detailListRule","detailIdRule","detailNameRule","detailBadgeRule","detailContentRule","replyListRule","replyIdRule","replyNameRule","replyBadgeRule","replyContentRule"]{
            if let rule=fields[key]?.string,!rule.isEmpty{
                try OnlineSelector.validate(rule,list:key.hasSuffix("ListRule"));rules[key]=rule
            }
        }
        guard rules["detailListRule"] != nil,rules["detailIdRule"] != nil,rules["detailContentRule"] != nil,
              rules["replyListRule"]==nil || (rules["replyIdRule"] != nil && rules["replyContentRule"] != nil) else{throw SearchFailure.unsupported}
        let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let encoded=chapter.requestURL.addingPercentEncoding(withAllowedCharacters:allowed) else{throw SearchFailure.unsupported}
        let raw=template.replacingOccurrences(of:"{{chapterUrl}}",with:encoded).replacingOccurrences(of:"{{paragraphIndex}}",with:String(paragraphIndex))
        guard !raw.contains("{{"),!raw.contains("}}"),let base=URL(string:source.url),let url=URL(string:raw,relativeTo:base)?.absoluteURL else{throw SearchFailure.unsupported}
        request=try StaticPageRequest.validate(SourceRequest(url:url),source:source,permission:permission)
        self.source=source;self.permission=permission;self.rules=rules
    }
    public func parse(_ response:SourceResponse)throws->[ReviewDetail]{
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let text=try response.text(),engine=RuleEngine()
        guard text.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let nodes=try engine.elements(rules["detailListRule"]!,in:text)
        guard nodes.count<=200 else{throw SearchFailure.limit}
        func value(_ key:String,_ node:String,limit:Int)throws->String{
            guard let rule=rules[key] else{return ""}
            let raw=try engine.strings(rule,in:node).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
            guard raw.utf8.count<=limit else{throw SearchFailure.limit}
            return raw
        }
        var seen=Set<String>(),result:[ReviewDetail]=[],replyTotal=0
        for node in nodes{
            try Task.checkCancellation()
            let id=try value("detailIdRule",node,limit:512),content=try value("detailContentRule",node,limit:8192)
            guard !id.isEmpty,!content.isEmpty,seen.insert(id).inserted else{throw SearchFailure.invalidResponse}
            var replies:[ReviewReply]=[],replyIDs=Set<String>()
            if let rule=rules["replyListRule"]{
                let rows=try engine.elements(rule,in:node)
                replyTotal+=rows.count;guard replyTotal<=500 else{throw SearchFailure.limit}
                for row in rows{
                    let rid=try value("replyIdRule",row,limit:512),body=try value("replyContentRule",row,limit:8192)
                    guard !rid.isEmpty,!body.isEmpty,replyIDs.insert(rid).inserted else{throw SearchFailure.invalidResponse}
                    replies.append(ReviewReply(id:rid,name:try value("replyNameRule",row,limit:512),badge:try value("replyBadgeRule",row,limit:512),content:body))
                }
            }
            result.append(ReviewDetail(id:id,name:try value("detailNameRule",node,limit:512),badge:try value("detailBadgeRule",node,limit:512),content:content,replies:replies))
        }
        return result
    }
    public func load(using transport:any BookPageTransport)async throws->[ReviewDetail]{
        let response=try await transport.fetchPage(request,source:source,permission:permission)
        try Task.checkCancellation()
        return try parse(response)
    }
}
