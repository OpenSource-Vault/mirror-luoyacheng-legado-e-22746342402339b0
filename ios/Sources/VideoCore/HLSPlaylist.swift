// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore
import BookSearchCore

/// Clear, on-demand MPEG-TS HLS. All remote URLs are resolved and checked
/// before use; only reconstructed playlists containing local paths reach AVPlayer.
public enum HLSPlaylist:Sendable{
    case master([URL])
    case media(HLSMediaPlaylist)
    public static func variant(_ urls:[URL],choice:Int)throws->URL{
        guard (0...15).contains(choice),!urls.isEmpty else{throw SearchFailure.invalidResponse}
        return urls[min(choice,urls.count-1)]
    }
    public static func parse(_ bytes:Data,base:URL,origin:HTTPSOrigin)throws->Self{
        guard origin.allows(base),bytes.count<=512*1024,
              let text=String(data:bytes,encoding:.utf8),!text.contains("\0") else{throw SearchFailure.invalidResponse}
        let lines=text.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n").map{$0.trimmingCharacters(in:.whitespaces)}
        guard lines.first=="#EXTM3U",lines.count<=16000,
              lines.allSatisfy({$0.utf8.count<=8192 && !$0.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)})}) else{throw SearchFailure.unsupported}
        func remote(_ raw:String)throws->URL{
            guard !raw.contains("#"),!raw.contains("\\"),let url=URL(string:raw,relativeTo:base)?.absoluteURL,
                  origin.allows(url),url.fragment==nil,url.absoluteString.utf8.count<=8192 else{throw SearchFailure.permission}
            return url
        }
        if lines.contains(where:{$0.hasPrefix("#EXT-X-STREAM-INF:")}){
            var variants:[URL]=[],waiting=false
            for line in lines.dropFirst() where !line.isEmpty{
                if line.hasPrefix("#EXT-X-STREAM-INF:"){
                    guard !waiting,!line.contains("AUDIO="),!line.contains("SUBTITLES="),!line.contains("VIDEO="),(!line.contains("CLOSED-CAPTIONS=") || line.contains("CLOSED-CAPTIONS=NONE")) else{throw SearchFailure.unsupported}
                    waiting=true
                }else if line.hasPrefix("#"){
                    guard !waiting,line.hasPrefix("#EXT-X-VERSION:") || line=="#EXT-X-INDEPENDENT-SEGMENTS" || !line.hasPrefix("#EXT") else{throw SearchFailure.unsupported}
                }else{
                    guard waiting,variants.count<16 else{throw SearchFailure.unsupported}
                    variants.append(try remote(line));waiting=false
                }
            }
            guard !waiting,!variants.isEmpty else{throw SearchFailure.invalidResponse}
            return .master(variants)
        }
        var segments:[HLSSegment]=[],target:Int?,sequence=0,ended=false,discontinuity=false
        var pending:Double?,total=0.0
        for line in lines.dropFirst() where !line.isEmpty{
            guard !ended else{throw SearchFailure.unsupported}
            if line.hasPrefix("#EXTINF:"){
                let value=line.dropFirst("#EXTINF:".count).split(separator:",",maxSplits:1,omittingEmptySubsequences:false)
                guard pending==nil,value.count==2,let duration=Double(value[0]),duration.isFinite,duration>0,duration<=120 else{throw SearchFailure.invalidResponse}
                pending=duration
            }else if line.hasPrefix("#EXT-X-TARGETDURATION:"){
                guard target==nil,let value=Int(line.dropFirst("#EXT-X-TARGETDURATION:".count)),(1...120).contains(value) else{throw SearchFailure.invalidResponse}
                target=value
            }else if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:"){
                guard segments.isEmpty,let value=Int(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)),(0...Int32.max).contains(Int32(exactly:value) ?? -1) else{throw SearchFailure.invalidResponse}
                sequence=value
            }else if line=="#EXT-X-ENDLIST"{guard pending==nil else{throw SearchFailure.invalidResponse};ended=true}
            else if line=="#EXT-X-DISCONTINUITY"{guard pending==nil else{throw SearchFailure.invalidResponse};discontinuity=true}
            else if line=="#EXT-X-KEY:METHOD=NONE" || line=="#EXT-X-PLAYLIST-TYPE:VOD" || line=="#EXT-X-INDEPENDENT-SEGMENTS" || line.hasPrefix("#EXT-X-VERSION:") || line.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:"){}
            else if line.hasPrefix("#"){guard !line.hasPrefix("#EXT") else{throw SearchFailure.unsupported}}
            else{
                guard let duration=pending,segments.count<4000 else{throw SearchFailure.limit}
                let url=try remote(line)
                // Do not hand arbitrary MP4/reference media to a system player.
                guard url.pathExtension.lowercased()=="ts" else{throw SearchFailure.unsupported}
                total+=duration;guard total<=86400 else{throw SearchFailure.limit}
                segments.append(HLSSegment(url:url,duration:duration,discontinuity:discontinuity))
                pending=nil;discontinuity=false
            }
        }
        guard ended,let target,!segments.isEmpty,segments.allSatisfy({Int($0.duration.rounded())<=target}) else{throw SearchFailure.unsupported}
        return .media(HLSMediaPlaylist(segments:segments,targetDuration:target,mediaSequence:sequence,duration:total))
    }
}
public struct HLSSegment:Sendable{
    public let url:URL
    public let duration:Double
    public let discontinuity:Bool
}
public struct HLSMediaPlaylist:Sendable{
    public let segments:[HLSSegment]
    public let targetDuration:Int
    public let mediaSequence:Int
    public let duration:Double
    public func localManifest()->Data{
        var rows=["#EXTM3U","#EXT-X-VERSION:3","#EXT-X-TARGETDURATION:\(targetDuration)","#EXT-X-MEDIA-SEQUENCE:\(mediaSequence)","#EXT-X-PLAYLIST-TYPE:VOD"]
        for (index,item) in segments.enumerated(){
            if item.discontinuity{rows.append("#EXT-X-DISCONTINUITY")}
            rows.append("#EXTINF:"+String(format:"%.6f",locale:Locale(identifier:"en_US_POSIX"),item.duration)+",")
            rows.append("s\(index).ts")
        }
        rows.append("#EXT-X-ENDLIST")
        return Data((rows.joined(separator:"\n")+"\n").utf8)
    }
    public static func validateSegment(_ data:Data)throws{
        guard data.count>=188*3,data.count<=12*1024*1024,data.count%188==0 else{throw SearchFailure.invalidResponse}
        for i in stride(from:0,to:data.count,by:188){guard data[i]==0x47 else{throw SearchFailure.invalidResponse}}
    }
}
