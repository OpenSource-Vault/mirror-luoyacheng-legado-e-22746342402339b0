// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import SourceCore
import BookSearchCore

struct SourceCheckHistory:Codable,Equatable{
    struct Entry:Codable,Equatable{
        let stage:String
        let date:Date
        let detailRequested:Bool
    }
    static let key="reader.source-check-history.v1"
    var entries:[String:Entry]=[:]
    init(){}
    init(data:Data){
        guard data.count<=512*1024,let value=try? JSONDecoder().decode(Self.self,from:data) else{return}
        entries=value.entries
    }
    static func fingerprint(_ source:SourceDocument)->String?{
        guard let data=try? SourceCodec.encode([source]) else{return nil}
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    func result(_ source:SourceDocument)->Entry?{
        guard let key=Self.fingerprint(source) else{return nil}
        return entries[key]
    }
    mutating func record(_ source:SourceDocument,stage:SourceCheckStage,detail:Bool){
        guard let key=Self.fingerprint(source) else{return}
        entries[key]=Entry(stage:stage.rawValue,date:Date(),detailRequested:detail)
        if entries.count>500{
            let sorted=entries.sorted{$0.value.date>$1.value.date}
            entries=Dictionary(uniqueKeysWithValues:sorted.prefix(500).map{($0.key,$0.value)})
        }
    }
    func encoded()->Data{(try? JSONEncoder().encode(self)) ?? Data()}
    static func label(_ entry:Entry)->String{
        switch entry.stage{
        case "searchFailed":return "抓取异常"
        case "searchOnly":return entry.detailRequested ? "详情/目录异常":"搜索通过"
        case "empty":return "搜索为空"
        case "detailAndTOC":return "目录通过"
        case "contentPassed":return "正文通过"
        case "contentFailed":return "正文异常"
        case "contentUnavailable":return "无可读章节"
        default:return "未知"
        }
    }
}
