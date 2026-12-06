// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import RuleEngine

public struct AudioPlan:Sendable{
    public let source:SourceDocument
    public let permission:SearchPermission
    public let request:SourceRequest
    private let rule:String?
    private let subRule:String?
    public init(source:SourceDocument,book:LibraryRecord,chapter:ChapterRecord,permission:SearchPermission)throws{
        guard source.kind == .book,source.enabled,source.bookType == .audio,book.isAudio,
              book.origin==source.url,chapter.bookURL==book.id,
              chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),chapter.fields["isVolume"] != .bool(true),
              let url=URL(string:chapter.requestURL) else{throw SearchFailure.unsupported}
        let rules:[String:JSONValue]
        if case .object(let fields)=source.fields["ruleContent"]{rules=fields}else{rules=[:]}
        for key in ["nextContentUrl","webJs","sourceRegex","replaceRegex","imageDecode","payAction","callBackJs"]{
            if let value=rules[key],value != .null,value != .string(""){throw SearchFailure.unsupported}
        }
        let content=rules["content"]?.string ?? ""
        if !content.isEmpty{try OnlineSelector.validate(content,list:false);rule=content}else{rule=nil}
        if let raw=rules["subContent"]?.string,!raw.isEmpty{try OnlineSelector.validate(raw,list:false);subRule=raw}else{subRule=nil}
        self.source=source;self.permission=permission
        request=try RuleRequestAddress.request(url:url,rule:chapter.fields["readerChapterRequestRule"]?.string,source:source,permission:permission)
    }
    public var needsManifest:Bool{rule != nil || subRule != nil}
    public func audioRequest(_ response:SourceResponse?=nil)throws->SourceRequest{
        guard let rule else{
            guard request.method == .get else{throw SearchFailure.unsupported}
            return request
        }
        guard let response,permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let raw=try response.text()
        guard raw.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let values=try RuleEngine().strings(rule,in:raw).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        guard values.count==1,let value=values.first,value.utf8.count<=8192,!value.contains("\n"),
              let url=URL(string:value,relativeTo:response.url)?.absoluteURL,permission.origin.allows(url) else{throw SearchFailure.permission}
        return try StaticPageRequest.validate(SourceRequest(url:url),source:source,permission:permission)
    }
    public func subContent(_ response:SourceResponse?,using transport:any BookPageTransport)async throws->String?{
        guard let subRule else{return nil}
        guard let response,permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let raw=try response.text()
        guard raw.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let result=try RuleEngine().strings(subRule,in:raw).joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
        guard !result.isEmpty else{return nil}
        if result.lowercased().hasPrefix("http://") || result.lowercased().hasPrefix("https://"){
            guard result.utf8.count<=8192,!result.contains("\n"),let url=URL(string:result),permission.origin.allows(url) else{throw SearchFailure.permission}
            let request=try StaticPageRequest.validate(SourceRequest(url:url),source:source,permission:permission)
            let side=try await transport.fetchPage(request,source:source,permission:permission)
            guard permission.origin.allows(side.url),(200..<300).contains(side.status),side.data.count<=256*1024 else{throw SearchFailure.invalidResponse}
            let text=try side.text();guard text.utf8.count<=256*1024 else{throw SearchFailure.limit}
            return text
        }
        guard result.utf8.count<=256*1024 else{throw SearchFailure.limit}
        return result
    }
    public func audioData(_ response:SourceResponse)throws->Data{
        let mime=response.contentType?.split(separator:";").first?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() ?? ""
        let allowed:Set<String>=["audio/mpeg","audio/mp3","audio/mp4","audio/x-m4a","audio/aac","audio/wav","audio/x-wav","audio/wave","audio/aiff","audio/x-aiff","audio/flac","audio/x-flac"]
        guard permission.origin.allows(response.url),response.status==200,
              !response.data.isEmpty,response.data.count<=8*1024*1024,allowed.contains(mime) else{throw SearchFailure.invalidResponse}
        return response.data
    }
    public static func digest(_ data:Data)->String{SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
}
public struct AudioLoader:Sendable{
    let transport:any BookPageTransport & AudioFileTransport
    public init(transport:any BookPageTransport & AudioFileTransport){self.transport=transport}
    public func load(_ plan:AudioPlan)async throws->Data{try await loadWithTrack(plan).data}
    public func loadWithTrack(_ plan:AudioPlan)async throws->(data:Data,track:String?){
        try Task.checkCancellation()
        let response=plan.needsManifest ? try await transport.fetchPage(plan.request,source:plan.source,permission:plan.permission):nil
        let request=try plan.audioRequest(response)
        try Task.checkCancellation()
        let audio=try await transport.fetchAudio(request,source:plan.source,permission:plan.permission)
        try Task.checkCancellation()
        let bytes=try plan.audioData(audio)
        let track:String?
        do{track=try await plan.subContent(response,using:transport)}catch is CancellationError{throw CancellationError()}catch{track=nil}
        try Task.checkCancellation()
        guard plan.permission.allows(plan.request) else{throw SearchFailure.permission}
        return (bytes,track)
    }
}
