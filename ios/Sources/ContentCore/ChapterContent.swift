// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import Kanna
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import RuleEngine

public struct ChapterContent:Codable,Equatable,Sendable {
    public let title:String
    public let text:String
    public init(title:String,text:String){self.title=title;self.text=text}
}
public struct ChapterContentPlan:Sendable {
    public let source:SourceDocument
    public let permission:SearchPermission
    public let request:SourceRequest
    public let chapter:ChapterRecord
    public let cacheKey:String
    private let content:String
    private let title:String?
    private let subContent:String?
    public init(source:SourceDocument,book:LibraryRecord,chapter:ChapterRecord,permission:SearchPermission)throws {
        guard source.kind == .book,source.enabled,source.bookType == .text,
              book.origin==source.url,chapter.bookURL==book.id,chapter.index>=0,
              chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),
              let url=URL(string:chapter.url),case .object(let rules)=source.fields["ruleContent"],
              let content=rules["content"]?.string,!content.isEmpty else{throw SearchFailure.unsupported}
        for field in ["nextContentUrl","webJs","sourceRegex","replaceRegex","imageDecode","payAction","callBackJs"] {
            if let value=rules[field],value != .null,value != .string("") {throw SearchFailure.unsupported}
        }
        try OnlineSelector.validate(content,list:false)
        func optional(_ key:String)throws->String?{
            guard let raw=rules[key]?.string,!raw.isEmpty else{return nil}
            try OnlineSelector.validate(raw,list:false);return raw
        }
        self.source=source;self.chapter=chapter;self.permission=permission;self.content=content
        title=try optional("title");subContent=try optional("subContent")
        request=try StaticPageRequest.validate(SourceRequest(url:url),source:source,permission:permission)
        // Include the complete definition and book/chapter identity to avoid stale
        // reuse after source edits or switches. No raw credentials in filenames.
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let data=try encoder.encode([JSONValue.string("content-v1"),.object(source.fields),.string(book.id),.object(chapter.fields)])
        cacheKey=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    public func parse(_ response:SourceResponse)throws->ChapterContent {
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let input=try response.text()
        guard input.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let engine=RuleEngine()
        func extract(_ rule:String)throws->String {
            try Task.checkCancellation()
            let result=try engine.strings(rule,in:input).joined(separator:"\n\n")
            guard result.utf8.count<=512*1024 else{throw SearchFailure.limit}
            // Only explicit HTML field output is treated as markup. Plain JSON
            // and text field results remain literal text.
            if rule.lowercased().hasSuffix("@html") || rule.lowercased().hasSuffix("@outerhtml") {
                return try PlainChapterText.fromHTML(result)
            }
            return PlainChapterText.normalize(result)
        }
        var text=try extract(content)
        if let subContent{
            let extra=try extract(subContent)
            if !extra.isEmpty{text += "\n\n"+extra}
        }
        guard !text.isEmpty,text.utf8.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let resolvedTitle=try title.map{try extract($0)} ?? chapter.title
        return ChapterContent(title:String((resolvedTitle.isEmpty ? chapter.title:resolvedTitle).prefix(1024)),text:text)
    }
}
public enum PlainChapterText {
    public static func normalize(_ raw:String)->String{
        raw.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            .replacingOccurrences(of:"\u{00a0}",with:" ")
            .components(separatedBy:"\n").map{$0.trimmingCharacters(in:.whitespaces)}
            .filter{!$0.isEmpty}.joined(separator:"\n\n")
    }
    public static func fromHTML(_ input:String)throws->String{
        guard input.utf8.count<=512*1024 else{throw SearchFailure.limit}
        // Parse inert HTML with libxml NONET; no external resources or scripts.
        let doc=try Kanna.HTML(html:input,encoding:.utf8,option:.htmlParseUseLibxml([.RECOVER,.NONET,.NOERROR,.NOWARNING]))
        // XPath selects text and structural boundaries in document order, excluding
        // script/style/noscript/template and their descendants.
        let excluded="not(ancestor::script or ancestor::style or ancestor::noscript or ancestor::template or ancestor::head)"
        let nodes=doc.xpath("//body//text()[\(excluded)] | //body//*[self::p or self::div or self::br or self::section or self::li or self::h1 or self::h2 or self::h3][\(excluded)]")
        var out=""
        for node in nodes {
            if let markup=node.toHTML,markup.hasPrefix("<"){out+="\n"}
            else if let text=node.text{out+=text}
            guard out.utf8.count<=512*1024 else{throw SearchFailure.limit}
        }
        return normalize(out)
    }
}
public struct ChapterLoader:Sendable {
    private let transport:any BookPageTransport
    private let cache:ChapterCache
    public init(transport:any BookPageTransport,cache:ChapterCache){self.transport=transport;self.cache=cache}
    public func cached(_ plan:ChapterContentPlan)async throws->ChapterContent?{
        try await cache.read(plan.cacheKey)
    }
    public func load(_ plan:ChapterContentPlan,refresh:Bool=false)async throws->ChapterContent {
        try Task.checkCancellation()
        if !refresh,let value=try await cache.read(plan.cacheKey){return value}
        let response=try await transport.fetchPage(plan.request,source:plan.source,permission:plan.permission)
        try Task.checkCancellation()
        let value=try plan.parse(response)
        try Task.checkCancellation()
        try await cache.write(value,key:plan.cacheKey)
        return value
    }
}
