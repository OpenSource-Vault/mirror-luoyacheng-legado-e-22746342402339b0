// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Interoperable with Legado's SourceSharePassphrase at upstream baseline
/// 330e606c4d57e08adc056ff8ab7a4132c784da9a. Obfuscation, not encryption.
public enum SourceSharePassphrase {
    public enum Kind:String,CaseIterable,Sendable {
        case book="sy",rss="dy",dictionary="zd",replacement="jh",toc="ml",tts="ld",task="rw"
        public var sourceKind:SourceKind? {
            switch self{case .book:return .book;case .rss:return .rss;default:return nil}
        }
        public var title:String {
            switch self{case .book:return "书源";case .rss:return "订阅源";case .dictionary:return "词典规则";case .replacement:return "替换规则";case .toc:return "目录规则";case .tts:return "朗读规则";case .task:return "自动任务"}
        }
    }
    public struct Value:Equatable,Sendable {
        public let url:String
        public let kind:Kind
        public let expiresAt:Int64
        public let customWord:String
        public func isExpired(at time:Int64=SourceSharePassphrase.now)->Bool{expiresAt>0 && expiresAt<time}
    }
    public enum Failure:Error,Equatable {case notFound,invalid,expired,limit}
    public static var now:Int64{Int64(Date().timeIntervalSince1970*1000)}
    public static let prefix="复制口令到阅读导入"
    private static let mapping:[(String,[String])]=[
        ("https://",["#L:"]),("http://",["#L0:"]),
        (".",["电","店","垫","殿","。"]),("%",["白","百","拜","摆","💯"]),("/",["杠","刚","钢","岗","🎹"]),
        ("zip",["压","亚","呀","牙","🦆"]),("json",["串","穿","船","传","🚢"]),
        ("4",["四","是","时","丝","🕓"]),("5",["五","武","误","勿","🕔"]),("6",["六","刘","留","陆","🕕"]),("0",["零","另","玲","灵","⏰"]),
        ("com",["🛜1","🌐1","🌏1"]),("cn",["🛜2","🌐2","🌏2"]),("net",["🛜3","🌐3","🌏3"]),("org",["🛜7","🌐7","🌏7"]),("xyz",["🛜8","🌐8","🌏8"]),("me",["🛜9","🌐9","🌏9"])
    ]
    private static let forward=mapping.sorted{$0.0.count>$1.0.count}
    private static let reverse=mapping.flatMap{original,values in values.map{($0,original)}}.sorted{$0.0.count>$1.0.count}
    private static func validURL(_ raw:String)->Bool{
        guard raw.utf8.count<=8192,raw.hasPrefix("https://") || raw.hasPrefix("http://"),
              !raw.unicodeScalars.contains(where:{CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)}),
              let components=URLComponents(string:raw),let host=components.host,!host.isEmpty,components.url != nil else{return false}
        return true
    }
    public static func encode(url:String,kind:Kind,expiryDays:Int=0,time:Int64=now)throws->String{
        guard validURL(url),!reverse.contains(where:{url.contains($0.0)}),!["！","©","¥","^"].contains(where:{url.contains($0)}),
              (0...36500).contains(expiryDays),time>=0,time<=9_999_999_999_999-36500*86_400_000 else{throw Failure.invalid}
        var rest=url[...],encoded=""
        while !rest.isEmpty{
            if let match=forward.first(where:{rest.hasPrefix($0.0)}){
                encoded+=match.1[0];rest=rest.dropFirst(match.0.count)
            }else{encoded.append(rest.removeFirst())}
        }
        let expiry=expiryDays==0 ? "0":String(String(time+Int64(expiryDays)*86_400_000).prefix(7))
        return prefix+encoded+"！"+kind.rawValue+"©"+expiry+"¥Legado^"
    }
    public static func decode(_ text:String,time:Int64=now)throws->Value{
        guard text.utf8.count<=64*1024 else{throw Failure.limit}
        guard let prefixRange=text.range(of:prefix) else{throw Failure.notFound}
        let tail=text[prefixRange.upperBound...]
        let markers=["#L:","#L0:"].compactMap{tail.range(of:$0)}.sorted{$0.lowerBound<$1.lowerBound}
        guard let marker=markers.first else{throw Failure.invalid}
        let raw=tail[marker.lowerBound...]
        guard let typeSeparator=raw.firstIndex(of:"！"),
              let metadataSeparator=raw[raw.index(after:typeSeparator)...].firstIndex(of:"©"),
              let expirySeparator=raw[raw.index(after:metadataSeparator)...].firstIndex(of:"¥"),
              let end=raw[raw.index(after:expirySeparator)...].firstIndex(of:"^"),
              let kind=Kind(rawValue:String(raw[raw.index(after:typeSeparator)..<metadataSeparator])) else{throw Failure.invalid}
        let token=String(raw[raw.index(after:metadataSeparator)..<expirySeparator])
        let custom=String(raw[raw.index(after:expirySeparator)..<end])
        guard !custom.isEmpty,!token.isEmpty,token.utf8.allSatisfy({(48...57).contains($0)}),let number=Int64(token) else{throw Failure.invalid}
        let expiry:Int64
        switch token.count{
        case 1 where number==0:expiry=0
        case 7:expiry=number*1_000_000
        case 10:expiry=number*1_000
        case 13:expiry=number
        default:throw Failure.invalid
        }
        if expiry>0 && expiry<time{throw Failure.expired}
        var rest=raw[..<typeSeparator].trimmingCharacters(in:.whitespacesAndNewlines)[...],url=""
        while !rest.isEmpty{
            if let match=reverse.first(where:{rest.hasPrefix($0.0)}){
                url+=match.1;rest=rest.dropFirst(match.0.count)
            }else{url.append(rest.removeFirst())}
        }
        guard validURL(url) else{throw Failure.invalid}
        return Value(url:url,kind:kind,expiresAt:expiry,customWord:custom)
    }
}
