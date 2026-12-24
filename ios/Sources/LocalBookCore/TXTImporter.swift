// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreFoundation
import CryptoKit
import SigmaCore
import StorageCore
import RuleEngine

public enum TXTEncoding:String,CaseIterable,Sendable {
    case automatic,utf8,utf16LE,utf16BE,gb18030,big5,utf32LE,utf32BE
    private var foundation:String.Encoding? {
        switch self {
        case .automatic:return nil
        case .utf8:return .utf8
        case .utf16LE:return .utf16LittleEndian
        case .utf16BE:return .utf16BigEndian
        case .utf32LE:return .utf32LittleEndian
        case .utf32BE:return .utf32BigEndian
        case .gb18030,.big5:
            let name=self == .gb18030 ? "GB18030":"Big5"
            let cf=CFStringConvertIANACharSetNameToEncoding(name as CFString)
            guard cf != kCFStringEncodingInvalidId else{return nil}
            return String.Encoding(rawValue:CFStringConvertEncodingToNSStringEncoding(cf))
        }
    }
    public static func decode(_ data:Data,as requested:TXTEncoding)throws->(String,TXTEncoding) {
        guard !data.isEmpty,data.count<=TXTImporter.maxFileBytes else{throw TXTError.limit}
        var bytes=data
        let bom:TXTEncoding?
        if data.starts(with:[0xEF,0xBB,0xBF]){bom = .utf8;bytes=Data(data.dropFirst(3))}
        else if data.starts(with:[0xFF,0xFE,0,0]){bom = .utf32LE;bytes=Data(data.dropFirst(4))}
        else if data.starts(with:[0,0,0xFE,0xFF]){bom = .utf32BE;bytes=Data(data.dropFirst(4))}
        else if data.starts(with:[0xFF,0xFE]){bom = .utf16LE;bytes=Data(data.dropFirst(2))}
        else if data.starts(with:[0xFE,0xFF]){bom = .utf16BE;bytes=Data(data.dropFirst(2))}
        else{bom=nil}
        if let bom,requested != .automatic,requested != bom{throw TXTError.encoding}
        var choices:[TXTEncoding]=bom.map{[$0]} ?? (requested == .automatic ? [.utf8,.gb18030,.big5]:[requested])
        // BOM-less UTF-16 often has a clear byte order in ASCII and newlines.
        // Avoid guessing for short or ambiguous binary input.
        if requested == .automatic, bom == nil, data.count >= 16, data.count.isMultiple(of: 2) {
            let sample = Array(data.prefix(8192))
            var little = 0, big = 0
            func ascii(_ byte: UInt8) -> Bool { (32...126).contains(byte) || [9,10,13].contains(byte) }
            for i in stride(from: 0, to: sample.count, by: 2) {
                if sample[i+1] == 0 && ascii(sample[i]) { little += 1 }
                if sample[i] == 0 && ascii(sample[i+1]) { big += 1 }
            }
            if little >= 4 && little > big * 4 { choices.insert(.utf16LE, at: 0) }
            if big >= 4 && big > little * 4 { choices.insert(.utf16BE, at: 0) }
        }
        for candidate in choices {
            if [.utf32LE,.utf32BE].contains(candidate),!bytes.count.isMultiple(of:4){continue}
            if [.utf16LE,.utf16BE].contains(candidate),!bytes.count.isMultiple(of:2){continue}
            guard let encoding=candidate.foundation,let value=String(data:bytes,encoding:encoding),
                  !value.contains("\0"),!value.contains("\u{FFFD}"),value.utf8.count<=TXTImporter.maxDecodedBytes else{continue}
            // Reject binary/control-heavy data rather than guessing a readable encoding.
            if value.unicodeScalars.contains(where:{$0.value<32 && ![9,10,13].contains($0.value)}){continue}
            guard !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw TXTError.empty}
            return (value,candidate)
        }
        throw TXTError.encoding
    }
}
public enum TXTSplitMode:String,CaseIterable,Sendable {case automatic,fixed,custom}
public enum TXTError:Error,LocalizedError{
    case encoding,empty,limit
    public var errorDescription:String?{
        switch self{case .encoding:return "无法可靠解码，请手动选择编码";case .empty:return "文件没有可阅读文字";case .limit:return "文件、章节或解码内容超出限制"}
    }
}
public struct TXTSection:Equatable,Sendable{
    public let title:String
    public let text:String
}
public struct TXTImport:Sendable {
    public let book:LibraryRecord
    public let chapters:[ChapterRecord]
    public let bodies:[String:String]
    public let encoding:TXTEncoding
    public let original:Data
}
public enum TXTImporter{
    public static let maxFileBytes=16*1024*1024
    public static let maxDecodedBytes=32*1024*1024
    public static let maxChapterBytes=128*1024
    public static func read(_ url:URL)throws->Data{
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        let handle=try FileHandle(forReadingFrom:url)
        defer{try? handle.close()}
        var data=Data()
        while let part=try handle.read(upToCount:65536),!part.isEmpty{
            try Task.checkCancellation()
            guard part.count<=maxFileBytes-data.count else{throw TXTError.limit}
            data.append(part)
        }
        return data
    }
    /// Built-in heading grammar or explicitly configured bounded regex.
    /// Preserve all normalized text, including prefaces, headings and blank lines.
    public static func sections(_ input:String,mode:TXTSplitMode = .automatic,chunkBytes:Int=24*1024,customHeading:String="")throws->[TXTSection]{
        guard input.utf8.count<=maxDecodedBytes,(1024...maxChapterBytes).contains(chunkBytes) else{throw TXTError.limit}
        let text=input.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw TXTError.empty}
        let pattern = #"^(?:第[ \t]*[0-9０-９一二三四五六七八九十百千万零〇两兩壹贰貳叁參肆伍陆陸柒捌玖拾佰仟]+[ \t]*[章节節卷回部集篇](?:.{0,90})|(?:序章|序言|楔子|前言|尾声|尾聲|后记|後記|番外)(?:[ \t：:].{0,80})?|(?:chapter|part)[ \t]+[0-9]+(?:.{0,80}))$"#
        if mode == .custom{_ = try BoundedRegex.validate(customHeading)}
        let regex=try NSRegularExpression(pattern:mode == .custom ? customHeading:pattern,options:.caseInsensitive)
        var result:[TXTSection]=[],pending="",bytes=0,title:String?,continuation=0
        func flush()throws{
            guard !pending.isEmpty else{return}
            let name=title.map{continuation==0 ? $0:"\($0)（续 \(continuation)）"} ?? "第 \(result.count+1) 节"
            result.append(TXTSection(title:name,text:pending))
            guard result.count<=4096 else{throw TXTError.limit}
            pending="";bytes=0;continuation+=1
        }
        var start=text.startIndex
        while start<text.endIndex{
            try Task.checkCancellation()
            let newline=text[start...].firstIndex(of:"\n")
            let end=newline.map{text.index(after:$0)} ?? text.endIndex
            let line=text[start..<end]
            if mode != .fixed,line.utf8.count<=512{
                let trimmed=line.trimmingCharacters(in:.whitespacesAndNewlines)
                if !trimmed.isEmpty,regex.firstMatch(in:trimmed,range:NSRange(trimmed.startIndex...,in:trimmed)) != nil{
                    if !pending.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {try flush()}
                    title=String(trimmed.prefix(200));continuation=0
                }
            }
            // Prefer chapter/line boundaries; split long lines without bisecting
            // grapheme clusters. Use a larger cap when headings are recognized.
            let cap=title==nil ? chunkBytes:maxChapterBytes
            if bytes>0,line.utf8.count<=cap,line.utf8.count>cap-bytes{try flush()}
            if line.utf8.count <= cap - bytes {
                pending.append(contentsOf: line)
                bytes += line.utf8.count
                start = end
                continue
            }
            for character in line{
                let part=String(character),length=part.utf8.count
                guard length<=cap else{throw TXTError.limit}
                if length>cap-bytes{try flush()}
                pending.append(character);bytes+=length
            }
            start=end
        }
        try flush()
        // Whitespace-only tails are preserved by joining a neighboring span.
        // Refuse pathological whitespace spans that cannot fit the hard limit.
        var merged:[TXTSection]=[]
        var prefix=""
        for item in result {
            if item.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                if prefix.isEmpty,let last=merged.last,last.text.utf8.count+item.text.utf8.count<=maxChapterBytes {
                    merged.removeLast();merged.append(TXTSection(title:last.title,text:last.text+item.text))
                }else{
                    guard prefix.utf8.count+item.text.utf8.count<=maxChapterBytes else{throw TXTError.limit}
                    prefix+=item.text
                }
            }else{
                guard prefix.utf8.count+item.text.utf8.count<=maxChapterBytes else{throw TXTError.limit}
                merged.append(TXTSection(title:item.title,text:prefix+item.text));prefix=""
            }
        }
        if !prefix.isEmpty {
            guard let last=merged.popLast(),last.text.utf8.count+prefix.utf8.count<=maxChapterBytes else{throw TXTError.limit}
            merged.append(TXTSection(title:last.title,text:last.text+prefix))
        }
        return merged
    }
    public static func prepare(data:Data,title:String,author:String="",encoding:TXTEncoding = .automatic,mode:TXTSplitMode = .automatic,chunkBytes:Int=24*1024,customHeading:String="",tocRules:[OriginalTXTTOCRule]?=nil)throws->TXTImport{
        let (text,detected)=try TXTEncoding.decode(data,as:encoding)
        let sections:[TXTSection]
        if mode == .automatic,let tocRules{
            if let rule=OriginalTXTTOCRule.best(in:text,rules:tocRules){sections=try originalSections(text,rule:rule)}
            else{sections=try Self.sections(text,mode:.fixed,chunkBytes:10*1024)}
        }else{sections=try Self.sections(text,mode:mode,chunkBytes:chunkBytes,customHeading:customHeading)}
        let hash=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        let id="reader-local://txt/"+hash
        let name=title.trimmingCharacters(in:.whitespacesAndNewlines)
        let book=LibraryRecord(fields:["bookUrl":.string(id),"origin":.string("reader-local-txt"),"originName":.string("本地 TXT"),"readerLocalFormat":.string("txt"),"name":.string(String((name.isEmpty ? "未命名":name).prefix(256))),"author":.string(String(author.prefix(256))),"readerTXTEncoding":.string(detected.rawValue),"totalChapterNum":.integer(Int64(sections.count))])
        var bodies:[String:String]=[:]
        let chapters=sections.enumerated().map{index,section -> ChapterRecord in
            let url=id+"/chapter/"+String(index)
            bodies[url]=section.text
            return ChapterRecord(fields:["bookUrl":.string(id),"url":.string(url),"title":.string(section.title),"index":.integer(Int64(index))])
        }
        return TXTImport(book:book,chapters:chapters,bodies:bodies,encoding:detected,original:data)
    }
    public static func originalSections(_ input:String,rule:OriginalTXTTOCRule)throws->[TXTSection]{
        guard input.utf8.count<=maxDecodedBytes else{throw TXTError.limit}
        let text=input.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        let regex=try rule.compiled(),ns=text as NSString
        var matches:[NSRange]=[]
        regex.enumerateMatches(in:text,range:NSRange(location:0,length:ns.length)){match,_,stop in
            if let match,match.range.length>0{matches.append(match.range)}
            if matches.count>4096 || Task.isCancelled{stop.pointee=true}
        }
        try Task.checkCancellation()
        guard matches.count<=4096 else{throw TXTError.limit}
        guard !matches.isEmpty else{return try sections(text,mode:.fixed,chunkBytes:10*1024)}
        var output:[TXTSection]=[]
        func append(_ name:String,_ body:String)throws{
            guard !body.isEmpty else{return}
            if body.utf8.count<=maxChapterBytes{output.append(TXTSection(title:name,text:body))}
            else{for (i,part) in try sections(body,mode:.fixed,chunkBytes:10*1024).enumerated(){output.append(TXTSection(title:name+"(\(i+1))",text:part.text))}}
            guard output.count<=4096 else{throw TXTError.limit}
        }
        if let first=matches.first,first.location>0{
            let prefix=ns.substring(to:first.location)
            try append("前言",prefix)
        }
        for i in matches.indices{
            try Task.checkCancellation()
            let range=matches[i],end=i+1<matches.count ? matches[i+1].location:ns.length
            try append(ns.substring(with:range).trimmingCharacters(in:.whitespacesAndNewlines),ns.substring(with:NSRange(location:range.location,length:end-range.location)))
        }
        return output
    }
    public static func save(_ value:TXTImport,repository:SourceRepository)async throws{
        try Task.checkCancellation()
        try await repository.addLocalBook(value.book,chapters:value.chapters,bodies:value.bodies,originalTXT:value.original)
    }
}
