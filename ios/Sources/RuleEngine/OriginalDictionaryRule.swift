// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE/legado aa8819f: DictRule.kt, defaultData/dictRules.json.
import Foundation
import NetworkCore
import Kanna

public struct OriginalDictionaryRule:Codable,Identifiable,Equatable,Sendable{
    public var name:String
    public var urlRule:String
    public var showRule:String
    public var enabled:Bool
    public var sortNumber:Int
    public var id:String{name}
    public init(name:String="",urlRule:String="",showRule:String="",enabled:Bool=true,sortNumber:Int=0){
        self.name=name;self.urlRule=urlRule;self.showRule=showRule;self.enabled=enabled;self.sortNumber=sortNumber
    }
    private enum CodingKeys:String,CodingKey{case name,urlRule,showRule,enabled,sortNumber}
    public init(from decoder:Decoder)throws{
        let c=try decoder.container(keyedBy:CodingKeys.self)
        name=try c.decodeIfPresent(String.self,forKey:.name) ?? ""
        urlRule=try c.decodeIfPresent(String.self,forKey:.urlRule) ?? ""
        showRule=try c.decodeIfPresent(String.self,forKey:.showRule) ?? ""
        enabled=try c.decodeIfPresent(Bool.self,forKey:.enabled) ?? true
        sortNumber=try c.decodeIfPresent(Int.self,forKey:.sortNumber) ?? 0
    }
    public static let storageKey="reader.ccssne.dictRules.v1"
    private static let defaultJSON=#"""
[
  {
    "name": "百度汉语",
    "urlRule": "https://dict.baidu.com/s?wd={{key}}",
    "showRule": "@js:var jsoup = org.jsoup.Jsoup.parse(result)\njsoup.select(\"script,#search-bar,#right-panel,#copyright\").remove()\njsoup.select(\"#poem-list-items\").html()",
    "enabled": true,
    "sortNumber": 2
  },
  {
    "name": "海词英文",
    "urlRule": "https://apii.dict.cn/mini.php?q={{key}}",
    "showRule": "tag.body@all",
    "enabled": true,
    "sortNumber": 1
  },
  {
  "name": "海词中文",
  "urlRule": "https://hanyu.dict.cn/{{key}}",
  "showRule": "@js:var jsoup = org.jsoup.Jsoup.parse(result)\njsoup.select(\"script,#header,#footer,#page-share,.mslide,.title,#dictHcBtn,#dictHcBtnTop,#dictHc,#dictHc,#dictHcSettingArea,#dictHcClosetip\").remove()\njsoup.select(\"#cy\").html()",
  "enabled": true,
  "sortNumber": 0
  }
]
"""#
    public static let defaults:[Self]=(try? JSONDecoder().decode([Self].self,from:Data(defaultJSON.utf8))) ?? []
    public static func ordered(_ values:[Self])->[Self]{values.sorted{$0.sortNumber == $1.sortNumber ? $0.name<$1.name:$0.sortNumber<$1.sortNumber}}
    public static func load(_ data:Data)->[Self]{ordered(data.isEmpty ? defaults:((try? JSONDecoder().decode([Self].self,from:data)) ?? defaults))}
    public static func decode(_ data:Data)throws->[Self]{
        guard data.count<=1024*1024 else{throw RuleError.limitExceeded}
        let decoder=JSONDecoder()
        let values:[Self]
        if let array=try? decoder.decode([Self].self,from:data){values=array}
        else{values=[try decoder.decode(Self.self,from:data)]}
        guard !values.isEmpty,values.count<=256,values.allSatisfy({!$0.name.isEmpty && $0.name.utf8.count<=1024 && !$0.urlRule.isEmpty && $0.urlRule.utf8.count<=8192 && $0.showRule.utf8.count<=8192}) else{throw RuleError.malformed("字典规则")}
        return values
    }
    public static func merged(_ old:[Self],_ new:[Self])->[Self]{
        var values:[String:Self]=[:]
        for rule in old+new{values[rule.name]=rule}
        return ordered(Array(values.values))
    }
    public func request(word:String)throws->SourceRequest{
        guard !word.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,word.utf8.count<=1024 else{throw RuleError.malformed("查询词")}
        let request=try StaticRequestRule.compile(urlRule,key:word,page:1)
        guard HTTPSOrigin(request.url) != nil else{throw NetworkError.invalidURL}
        guard !request.headers.keys.contains(where:{["cookie","authorization","proxy-authorization"].contains($0.lowercased())}) else{throw RuleError.unsupported("字典登录凭证")}
        return request
    }
    public func extract(_ body:String)throws->String{
        guard body.utf8.count<=2*1024*1024 else{throw RuleError.limitExceeded}
        let raw=showRule.trimmingCharacters(in:.whitespacesAndNewlines)
        let original=Self.defaults.first{$0.showRule==showRule}
        let selector:String?
        if original?.name=="百度汉语"{selector="#poem-list-items"}
        else if original?.name=="海词中文"{selector="#cy"}
        else if raw.isEmpty || raw=="tag.body@all"{selector="body"}
        else{selector=nil}
        if let selector{
            let doc=try Kanna.HTML(html:body,encoding:.utf8,option:.htmlParseUseLibxml([.RECOVER,.NONET,.NOERROR,.NOWARNING]))
            return doc.css(selector).compactMap{$0.text}.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
        }
        try BoundedOnlineSelector.validate(raw,list:false)
        return try RuleEngine().strings(raw,in:body).joined(separator:"\n")
    }
    public func lookup(word:String)async throws->String{
        let request=try request(word:word)
        guard let origin=HTTPSOrigin(request.url) else{throw NetworkError.invalidURL}
        let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:2*1024*1024,loginOrigin:origin)
        let response=try await client.perform(request)
        try Task.checkCancellation()
        return try extract(response.text())
    }
}
