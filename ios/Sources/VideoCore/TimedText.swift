// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
public enum TimedTextFormat:String,Sendable{case srt,vtt,lrc,json,xml}
public struct TimedCue:Codable,Equatable,Sendable{
    public let start:Double
    public let end:Double?
    public let text:String
    public init(start:Double,end:Double?=nil,text:String){self.start=start;self.end=end;self.text=text}
}
public enum TimedTextError:Error{case invalid,limit}
public struct TimedText:Sendable{
    public let cues:[TimedCue]
    public init(data:Data,format:TimedTextFormat)throws{
        guard data.count<=256*1024,let raw=String(data:data,encoding:.utf8),!raw.contains("\0") else{throw TimedTextError.limit}
        let text=raw.replacingOccurrences(of:"\u{FEFF}",with:"").replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        var items:[TimedCue]=[]
        func timestamp(_ value:String)->Double?{
            let parts=value.replacingOccurrences(of:",",with:".").split(separator:":",omittingEmptySubsequences:false)
            guard parts.count==2 || parts.count==3,let seconds=Double(parts.last!),seconds>=0,seconds<60,
                  let minutes=Double(parts[parts.count-2]),minutes>=0,minutes.rounded()==minutes else{return nil}
            let hours=parts.count==3 ? Double(parts[0]):0
            guard let hours,hours>=0,hours.rounded()==hours,parts.count==2 || minutes<60 else{return nil}
            let result=hours*3600+minutes*60+seconds
            return result.isFinite && result<=86400 ? result:nil
        }
        switch format{
        case .json:items=try JSONDecoder().decode([TimedCue].self,from:Data(text.utf8))
        case .xml:items=try XMLDanmaku.parse(text)
        case .lrc:
            for line in text.components(separatedBy:"\n"){
                var rest=line[...],times:[Double]=[]
                while rest.hasPrefix("["),let end=rest.firstIndex(of:"]"){
                    let key=String(rest[rest.index(after:rest.startIndex)..<end])
                    guard let time=timestamp(key) else{break}
                    times.append(time);rest=rest[rest.index(after:end)...]
                }
                let value=String(rest).trimmingCharacters(in:.whitespacesAndNewlines)
                if !value.isEmpty{for time in times{items.append(TimedCue(start:time,text:value))}}
                guard items.count<=2000 else{throw TimedTextError.limit}
            }
        case .srt,.vtt:
            if format == .vtt,!text.hasPrefix("WEBVTT"){throw TimedTextError.invalid}
            for block in text.components(separatedBy:"\n\n"){
                let lines=block.components(separatedBy:"\n")
                guard let i=lines.firstIndex(where:{$0.contains("-->")}) else{continue}
                let pair=lines[i].components(separatedBy:"-->")
                guard pair.count==2,let start=timestamp(pair[0].trimmingCharacters(in:.whitespaces)),
                      let endToken=pair[1].split(whereSeparator:\.isWhitespace).first,
                      let end=timestamp(String(endToken)),end>start else{throw TimedTextError.invalid}
                let body=lines.dropFirst(i+1).joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
                if !body.isEmpty{items.append(TimedCue(start:start,end:end,text:body))}
            }
        }
        guard !items.isEmpty,items.count<=2000,items.allSatisfy({cue in
            cue.start.isFinite && (0...86400).contains(cue.start) && (cue.end.map{$0.isFinite && $0>cue.start && $0<=86400} ?? true) && !cue.text.isEmpty && cue.text.utf8.count<=2048 && !cue.text.contains("\0")
        }) else{throw TimedTextError.invalid}
        let sorted=items.enumerated().sorted{$0.element.start==$1.element.start ? $0.offset<$1.offset:$0.element.start<$1.element.start}.map(\.element)
        // Untimed LRC lines end at the next different timestamp, JSON comments
        // default to four seconds. No HTML rendering.
        cues=sorted.enumerated().map{i,cue in
            guard cue.end==nil else{return cue}
            let next=sorted.dropFirst(i+1).first(where:{$0.start>cue.start})?.start
            let end=format == .lrc ? (next ?? min(86400,cue.start+8)):min(86400,cue.start+4)
            return TimedCue(start:cue.start,end:end,text:cue.text)
        }
    }
    public func active(at seconds:Double)->[String]{
        guard seconds.isFinite,seconds>=0 else{return []}
        return Array(cues.lazy.filter{$0.start<=seconds && seconds<($0.end ?? $0.start)}.prefix(6).map(\.text))
    }
}

private final class XMLDanmaku:NSObject,XMLParserDelegate{
    var cues:[TimedCue]=[]
    private var depth=0,nodes=0,valid=true
    private var time:Double?
    private var content=""
    static func parse(_ text:String)throws->[TimedCue]{
        guard !text.uppercased().contains("<!DOCTYPE"),!text.uppercased().contains("<!ENTITY") else{throw TimedTextError.invalid}
        let parser=XMLParser(data:Data(text.utf8)),delegate=XMLDanmaku()
        parser.shouldResolveExternalEntities=false;parser.delegate=delegate
        guard parser.parse(),delegate.valid else{throw TimedTextError.invalid}
        return delegate.cues
    }
    func parser(_ parser:XMLParser,didStartElement elementName:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]){
        depth+=1;nodes+=1
        guard depth<=8,nodes<=10000 else{valid=false;parser.abortParsing();return}
        if depth==1,elementName != "i"{valid=false;parser.abortParsing();return}
        if depth==2,elementName=="d"{
            guard let raw=attributes["p"]?.split(separator:",").first,let value=Double(raw),value.isFinite,(0..<86400).contains(value) else{valid=false;parser.abortParsing();return}
            time=value;content=""
        }else if time != nil{valid=false;parser.abortParsing()}
    }
    func parser(_ parser:XMLParser,foundCharacters string:String){
        guard time != nil else{return};content+=string
        if content.utf8.count>2048{valid=false;parser.abortParsing()}
    }
    func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?){
        if depth==2,elementName=="d",let time{
            let text=content.trimmingCharacters(in:.whitespacesAndNewlines)
            if !text.isEmpty{cues.append(TimedCue(start:time,text:text))}
            self.time=nil;content=""
            if cues.count>2000{valid=false;parser.abortParsing()}
        }
        depth-=1
    }
}
