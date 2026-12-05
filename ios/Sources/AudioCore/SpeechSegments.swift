// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct SpeechSegment:Equatable,Sendable{
    public let text:String
    public let offset:Int
    public var end:Int{offset+text.utf16.count}
    public func readingOffset(at location:Int)->Int?{
        let ns=text as NSString
        guard location>=0,location<ns.length else{return nil}
        return offset+ns.rangeOfComposedCharacterSequence(at:location).location
    }
}
public enum SpeechSegments{
    /// Partition visible text without losing any UTF-16 offsets or splitting a grapheme.
    public static func make(_ text:String,start:Int=0,maximum:Int=400)throws->[SpeechSegment]{
        guard text.utf8.count<=512*1024,(32...1000).contains(maximum) else{throw SpeechError.limit}
        let ns=text as NSString
        guard ns.length>0,start<ns.length else{return []}
        let safe=ns.rangeOfComposedCharacterSequence(at:max(0,start)).location
        let suffix=ns.substring(from:safe)
        var result:[SpeechSegment]=[],buffer="",length=0,offset=safe
        func flush(){
            guard !buffer.isEmpty else{return}
            result.append(SpeechSegment(text:buffer,offset:offset));offset+=length;buffer="";length=0
        }
        for character in suffix{
            let part=String(character),n=part.utf16.count
            guard n<=maximum else{throw SpeechError.limit}
            if length+n>maximum{flush()}
            buffer.append(character);length+=n
            if length>=maximum/2,["。","！","？","！","\n",".","!","?"].contains(part){flush()}
        }
        flush()
        guard result.count<=20000 else{throw SpeechError.limit}
        return result
    }
}
public enum SpeechError:Error{case limit}
