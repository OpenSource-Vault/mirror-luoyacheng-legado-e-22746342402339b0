// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import ImageIO
import CoreGraphics
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import RuleEngine

public struct ComicPlan:Sendable{
    public let source:SourceDocument
    public let permission:SearchPermission
    public let request:SourceRequest
    private let rule:String
    private let identity:Data
    private let cdnOrigin:HTTPSOrigin?
    public init(source:SourceDocument,book:LibraryRecord,chapter:ChapterRecord,permission:SearchPermission,approvedCDN:URL?=nil)throws{
        guard source.kind == .book,source.enabled,source.bookType == .image,book.isComic,
              book.origin==source.url,chapter.bookURL==book.id,
              chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),chapter.fields["isVolume"] != .bool(true),
              let url=URL(string:chapter.requestURL),case .object(let rules)=source.fields["ruleContent"],
              let rule=rules["content"]?.string else{throw SearchFailure.unsupported}
        for key in ["nextContentUrl","webJs","sourceRegex","replaceRegex","imageDecode","payAction","callBackJs","subContent"]{
            if let value=rules[key],value != .null,value != .string(""){throw SearchFailure.unsupported}
        }
        try OnlineSelector.validate(rule,list:false)
        if let approvedCDN{guard let origin=HTTPSOrigin(approvedCDN) else{throw SearchFailure.permission};cdnOrigin=origin}else{cdnOrigin=nil}
        self.source=source;self.permission=permission;self.rule=rule
        request=try RuleRequestAddress.request(url:url,rule:chapter.fields["readerChapterRequestRule"]?.string,source:source,permission:permission)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        identity=try encoder.encode([JSONValue.string("comic-v2"),.object(source.fields),.string(book.id),.object(chapter.fields)])
    }
    public func pages(_ response:SourceResponse)throws->[URL]{
        guard permission.allows(request),permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let raw=try response.text()
        guard raw.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let values=try RuleEngine().strings(rule,in:raw).flatMap{$0.components(separatedBy:.newlines)}.map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        guard !values.isEmpty,values.count<=40 else{throw SearchFailure.limit}
        var urls:[URL]=[]
        for value in values{
            guard value.utf8.count<=8192,let url=URL(string:value,relativeTo:response.url)?.absoluteURL,
                  allowsImage(url),var parts=URLComponents(url:url,resolvingAgainstBaseURL:false) else{throw SearchFailure.permission}
            parts.fragment=nil
            guard let canonical=parts.url,allowsImage(canonical) else{throw SearchFailure.permission}
            urls.append(canonical)
        }
        return urls
    }
    private func allowsImage(_ url:URL)->Bool{
        let request=SourceRequest(url:url)
        if permission.origin.allows(url){return permission.allows(request)}
        guard cdnOrigin?.allows(url)==true else{return false}
        return permission.authorization.map{$0.sourceKey==source.id && $0.allows(request,capability:.anonymousImage)} ?? true
    }
    public func allowsImageRequest(_ request:SourceRequest)->Bool{
        guard allowsImage(request.url) else{return false}
        if permission.origin.allows(request.url){return permission.allows(request)}
        return request.method == .get && request.headers.isEmpty && request.body==nil &&
            (permission.authorization?.allows(request,capability:.anonymousImage) ?? true)
    }
    public func imageRequest(_ url:URL)throws->SourceRequest{
        guard allowsImage(url) else{throw SearchFailure.permission}
        if permission.origin.allows(url){return try StaticPageRequest.validate(SourceRequest(url:url),source:source,permission:permission)}
        return SourceRequest(url:url)
    }
    public func anonymousCDN(_ url:URL)->HTTPSOrigin?{permission.origin.allows(url) ? nil:cdnOrigin.flatMap{$0.allows(url) ? $0:nil}}
    public func manifestDigest(_ urls:[URL])throws->String{
        guard !urls.isEmpty,urls.count<=40,urls.allSatisfy({allowsImage($0)}) else{throw SearchFailure.permission}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        var data=identity;data.append(0);data.append(try encoder.encode(urls.map(\.absoluteString)))
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    public static func restoredPage(_ saved:ReadingPosition?,chapter:ChapterRecord,digest:String,count:Int)->Int{
        guard count>0,let saved,saved.valid,saved.chapterURL==chapter.url,saved.contentDigest==digest else{return 0}
        return min(saved.offset,count-1)
    }
    public func cacheKey(_ url:URL)->String{
        var data=identity;data.append(0);data.append(contentsOf:url.absoluteString.utf8)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    public func image(_ response:SourceResponse)throws->Data{
        guard allowsImage(response.url),(200..<300).contains(response.status),
              response.data.count<=512*1024,response.contentType?.lowercased().hasPrefix("image/")==true else{throw SearchFailure.invalidResponse}
        return try ComicImage.thumbnail(response.data)
    }
}
public enum ComicImage{
    public static func thumbnail(_ data:Data)throws->Data{
        guard data.count<=512*1024,let src=CGImageSourceCreateWithData(data as CFData,nil),
              let kind=CGImageSourceGetType(src),
              ["public.jpeg","public.png","com.compuserve.gif","org.webmproject.webp"].contains(kind as String),
              let props=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=8192,h<=8192,w*h<=24_000_000,
              let image=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:3072] as CFDictionary)
        else{throw SearchFailure.invalidResponse}
        let output=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(output as CFMutableData,"public.jpeg" as CFString,1,nil) else{throw SearchFailure.invalidResponse}
        CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest),output.length<=1024*1024 else{throw SearchFailure.limit}
        return output as Data
    }
}
