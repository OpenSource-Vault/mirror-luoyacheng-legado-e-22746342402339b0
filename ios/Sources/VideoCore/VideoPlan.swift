// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import RuleEngine

public struct VideoPlan:Sendable{
    public let source:SourceDocument
    public let permission:SearchPermission
    public let request:SourceRequest
    private let rule:String?
    private let subRule:String?
    public init(source:SourceDocument,book:LibraryRecord,chapter:ChapterRecord,permission:SearchPermission)throws{
        guard source.kind == .book,source.enabled,source.bookType == .video,book.isVideo,
              source.url==book.origin,chapter.bookURL==book.id,
              chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),chapter.fields["isVolume"] != .bool(true),
              let url=URL(string:chapter.requestURL) else{throw SearchFailure.unsupported}
        let rules:[String:JSONValue]
        if case .object(let fields)=source.fields["ruleContent"]{rules=fields}else{rules=[:]}
        for key in ["nextContentUrl","webJs","sourceRegex","replaceRegex","imageDecode","payAction","callBackJs"]{
            if let value=rules[key],value != .null,value != .string(""){throw SearchFailure.unsupported}
        }
        let content=rules["content"]?.string ?? ""
        if content.isEmpty{rule=nil}else{try OnlineSelector.validate(content,list:false);rule=content}
        if let raw=rules["subContent"]?.string,!raw.isEmpty{try OnlineSelector.validate(raw,list:false);subRule=raw}else{subRule=nil}
        self.source=source;self.permission=permission
        request=try RuleRequestAddress.request(url:url,rule:chapter.fields["readerChapterRequestRule"]?.string,source:source,permission:permission)
    }
    public var needsManifest:Bool{rule != nil || subRule != nil}
    public func videoRequest(_ response:SourceResponse?=nil)throws->SourceRequest{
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
    public func videoData(_ response:SourceResponse)throws->Data{
        let mime=response.contentType?.split(separator:";").first?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() ?? ""
        guard permission.origin.allows(response.url),response.status==200,["video/mp4","video/quicktime"].contains(mime),
              response.data.count<=24*1024*1024 else{throw SearchFailure.invalidResponse}
        try LocalMovie.validate(response.data)
        return response.data
    }
    public static func digest(_ data:Data)->String{SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
}
public struct VideoLoader:Sendable{
    let transport:any BookPageTransport & VideoFileTransport
    public init(transport:any BookPageTransport & VideoFileTransport){self.transport=transport}
    public func load(_ plan:VideoPlan)async throws->Data{try await loadWithTrack(plan).data}
    public func loadWithTrack(_ plan:VideoPlan)async throws->(data:Data,track:String?){
        let response=plan.needsManifest ? try await transport.fetchPage(plan.request,source:plan.source,permission:plan.permission):nil
        try Task.checkCancellation()
        let data=try await transport.fetchVideo(plan.videoRequest(response),source:plan.source,permission:plan.permission)
        try Task.checkCancellation()
        let bytes=try plan.videoData(data)
        let track:String?
        do{track=try await plan.subContent(response,using:transport)}catch is CancellationError{throw CancellationError()}catch{track=nil}
        try Task.checkCancellation()
        guard plan.permission.allows(plan.request) else{throw SearchFailure.permission}
        return (bytes,track)
    }
}
/// Conservative ISO BMFF subset: require embedded media, reject reference movies,
/// fragmented/redirecting containers and external data references.
public enum LocalMovie{
    public static func validate(_ data:Data)throws{
        guard data.count>=24,data.count<=24*1024*1024 else{throw SearchFailure.invalidResponse}
        let bytes=[UInt8](data)
        func word(_ p:Int)->UInt32{UInt32(bytes[p])<<24 | UInt32(bytes[p+1])<<16 | UInt32(bytes[p+2])<<8 | UInt32(bytes[p+3])}
        func tag(_ p:Int)->String{String(decoding:bytes[p..<p+4],as:UTF8.self)}
        var count=0,top=Set<String>(),references=0
        func boxes(_ start:Int,_ end:Int,_ depth:Int,_ dref:Bool=false)throws{
            guard depth<=10 else{throw SearchFailure.limit}
            var p=start
            while p<end{
                try Task.checkCancellation()
                count+=1
                guard count<=10000,end-p>=8 else{throw SearchFailure.invalidResponse}
                let size=Int(word(p)),kind=tag(p+4)
                guard size>=8,size<=end-p else{throw SearchFailure.unsupported}
                let body=p+8,finish=p+size
                if depth==0{top.insert(kind)}
                if dref{
                    // Only the self-contained URL reference (flag bit 1) is accepted.
                    guard kind=="url ",size==12,word(body)==1 else{throw SearchFailure.unsupported}
                    references+=1
                }else if ["rmra","rmda","cmov","moof","mvex","sidx","mfra","uuid","iloc","ipro","sinf"].contains(kind){
                    throw SearchFailure.unsupported
                }else if ["moov","trak","mdia","minf","dinf","stbl"].contains(kind){
                    try boxes(body,finish,depth+1)
                }else if kind=="dref"{
                    guard finish-body>=8,word(body)==0,word(body+4)==1 else{throw SearchFailure.unsupported}
                    let prior=references
                    try boxes(body+8,finish,depth+1,true)
                    guard references==prior+1 else{throw SearchFailure.invalidResponse}
                }
                p=finish
            }
        }
        try boxes(0,bytes.count,0)
        guard top.isSuperset(of:["ftyp","moov","mdat"]),references>0 else{throw SearchFailure.unsupported}
    }
}
