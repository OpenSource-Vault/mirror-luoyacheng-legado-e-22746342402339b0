// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import RuleEngine
import BookSearchCore

/// Read-only opt-in subset. Explicit URL placeholders are an iOS extension;
/// arbitrary Android JavaScript review URLs are not supported.
public struct ChapterReviewPlan:Sendable {
    public let request:SourceRequest
    private let source:SourceDocument
    private let permission:SearchPermission
    private let contentRule:String
    public init(source:SourceDocument,chapter:ChapterRecord,permission:SearchPermission,paragraphIndex:Int?=nil)throws{
        guard source.kind == .book,source.enabled,source.bookType == .text,
              chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),chapter.fields["isVolume"] != .bool(true),
              let chapterURL=URL(string:chapter.requestURL),permission.origin.allows(chapterURL),
              case .object(let fields)=source.fields["ruleReview"],fields["enabled"] != .bool(false),let template=fields["reviewUrl"]?.string,
              let content=fields["contentRule"]?.string,
              template.utf8.count<=8192,template.contains("{{chapterUrl}}"),
              !template.contains(","),!template.contains("<"),!template.lowercased().contains("@js:") else{throw SearchFailure.unsupported}
        try OnlineSelector.validate(content,list:false)
        let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let encoded=chapter.requestURL.addingPercentEncoding(withAllowedCharacters:allowed) else{throw SearchFailure.unsupported}
        var raw=template.replacingOccurrences(of:"{{chapterUrl}}",with:encoded)
        if raw.contains("{{paragraphIndex}}"){
            guard let paragraphIndex,(0..<10000).contains(paragraphIndex) else{throw SearchFailure.unsupported}
            raw=raw.replacingOccurrences(of:"{{paragraphIndex}}",with:String(paragraphIndex))
        }else if paragraphIndex != nil{throw SearchFailure.unsupported}
        guard !raw.contains("{{"),!raw.contains("}}"),let base=URL(string:source.url),
              let url=URL(string:raw,relativeTo:base)?.absoluteURL else{throw SearchFailure.unsupported}
        request=try StaticPageRequest.validate(SourceRequest(url:url),source:source,permission:permission)
        self.source=source;self.permission=permission;contentRule=content
    }
    public func parse(_ response:SourceResponse)throws->[String]{
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let text=try response.text()
        guard text.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let items=try RuleEngine().strings(contentRule,in:text)
        guard items.count<=200 else{throw SearchFailure.limit}
        return items.map{String($0.trimmingCharacters(in:.whitespacesAndNewlines).prefix(4096))}.filter{!$0.isEmpty}
    }
    public func load(using transport:any BookPageTransport)async throws->[String]{
        let response=try await transport.fetchPage(request,source:source,permission:permission)
        try Task.checkCancellation()
        return try parse(response)
    }
}

public struct ReviewParagraphSummary:Equatable,Sendable{
    public let index:Int
    public let count:Int
}
/// Static read-only summary subset. The source must declare all three rules.
public struct ChapterReviewSummaryPlan:Sendable{
    public let request:SourceRequest
    private let source:SourceDocument
    private let permission:SearchPermission
    private let list:String
    private let indexRule:String
    private let countRule:String
    public init(source:SourceDocument,chapter:ChapterRecord,permission:SearchPermission)throws{
        guard source.kind == .book,source.enabled,source.bookType == .text,
              chapter.fields["isVolume"] != .bool(true),chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),
              let chapterURL=URL(string:chapter.requestURL),permission.origin.allows(chapterURL),
              case .object(let fields)=source.fields["ruleReview"],fields["enabled"] != .bool(false),
              let template=fields["reviewSummaryUrl"]?.string,template.contains("{{chapterUrl}}"),
              template.utf8.count<=8192,!template.contains(","),!template.contains("<"),!template.lowercased().contains("@js:"),
              let list=fields["summaryListRule"]?.string,let index=fields["summaryParagraphIndexRule"]?.string,
              let count=fields["summaryCountRule"]?.string else{throw SearchFailure.unsupported}
        try OnlineSelector.validate(list,list:true)
        try OnlineSelector.validate(index,list:false)
        try OnlineSelector.validate(count,list:false)
        let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let encoded=chapter.requestURL.addingPercentEncoding(withAllowedCharacters:allowed) else{throw SearchFailure.unsupported}
        let raw=template.replacingOccurrences(of:"{{chapterUrl}}",with:encoded)
        guard !raw.contains("{{"),!raw.contains("}}"),let base=URL(string:source.url),
              let url=URL(string:raw,relativeTo:base)?.absoluteURL else{throw SearchFailure.unsupported}
        request=try StaticPageRequest.validate(SourceRequest(url:url),source:source,permission:permission)
        self.source=source;self.permission=permission;self.list=list;indexRule=index;countRule=count
    }
    public func parse(_ response:SourceResponse)throws->[ReviewParagraphSummary]{
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let text=try response.text()
        guard text.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let engine=ScriptDOMArena(),nodes=try engine.values(list,in:.string(text),baseURL:response.url)
        guard nodes.count<=10000 else{throw SearchFailure.limit}
        var seen=Set<Int>(),result:[ReviewParagraphSummary]=[]
        for node in nodes{
            try Task.checkCancellation()
            let indices=try engine.readStrings(indexRule,in:node,baseURL:response.url),counts=try engine.readStrings(countRule,in:node,baseURL:response.url)
            guard indices.count==1,counts.count==1,let index=Int(indices[0].trimmingCharacters(in:.whitespacesAndNewlines)),
                  let count=Int(counts[0].trimmingCharacters(in:.whitespacesAndNewlines)),(0..<10000).contains(index),
                  (0...1000000).contains(count),seen.insert(index).inserted else{throw SearchFailure.invalidResponse}
            result.append(ReviewParagraphSummary(index:index,count:count))
        }
        return result.sorted{$0.index<$1.index}
    }
    public func load(using transport:any BookPageTransport)async throws->[ReviewParagraphSummary]{
        let response=try await transport.fetchPage(request,source:source,permission:permission)
        try Task.checkCancellation()
        return try parse(response)
    }
}
