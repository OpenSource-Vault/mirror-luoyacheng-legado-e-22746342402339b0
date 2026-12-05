// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE/legado aa8819f: TxtTocRule.kt, TextFile.getTocRule, defaultData/txtTocRule.json.
import Foundation
import RuleEngine

public struct OriginalTXTTOCRule:Codable,Identifiable,Equatable,Sendable{
    public var id:Int64
    public var name:String
    public var rule:String
    public var example:String?
    public var serialNumber:Int
    public var enable:Bool
    public init(id:Int64=Int64(Date().timeIntervalSince1970*1000),name:String="",rule:String="",example:String?=nil,serialNumber:Int = -1,enable:Bool=true){
        self.id=id;self.name=name;self.rule=rule;self.example=example;self.serialNumber=serialNumber;self.enable=enable
    }
    private enum CodingKeys:String,CodingKey{case id,name,rule,example,serialNumber,enable}
    public init(from decoder:Decoder)throws{
        let c=try decoder.container(keyedBy:CodingKeys.self)
        id=try c.decodeIfPresent(Int64.self,forKey:.id) ?? Int64(Date().timeIntervalSince1970*1000)
        name=try c.decodeIfPresent(String.self,forKey:.name) ?? ""
        rule=try c.decodeIfPresent(String.self,forKey:.rule) ?? ""
        example=try c.decodeIfPresent(String.self,forKey:.example)
        serialNumber=try c.decodeIfPresent(Int.self,forKey:.serialNumber) ?? -1
        enable=try c.decodeIfPresent(Bool.self,forKey:.enable) ?? true
    }
    public static let storageKey="reader.ccssne.txtTocRules.v1"
    public static let defaults:[Self]=(try? JSONDecoder().decode([Self].self,from:Data(defaultJSON.utf8))) ?? []
    private static let defaultJSON=#"""
[
  {
    "id": -1,
    "enable": true,
    "name": "目录(去空白)",
    "rule": "(?<=[　\\s])(?:序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|第\\s{0,4}[\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]+?\\s{0,4}(?:章|节(?!课)|卷|集(?![合和]))).{0,30}$",
    "example": "第一章 假装第一章前面有空白但我不要",
    "serialNumber": 0
  },
  {
    "id": -2,
    "enable": true,
    "name": "目录",
    "rule": "^[ 　\\t]{0,4}(?:序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|第\\s{0,4}[\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]+?\\s{0,4}(?:章|节(?!课)|卷|集(?![合和])|部(?![分赛游])|篇(?!张))).{0,30}$",
    "example": "第一章 标准的粤语就是这样",
    "serialNumber": 1
  },
  {
    "id": -3,
    "enable": false,
    "name": "目录(匹配简介)",
    "rule": "(?<=[　\\s])(?:(?:内容|文章)?简介|文案|前言|序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|第\\s{0,4}[\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]+?\\s{0,4}(?:章|节(?!课)|卷|集(?![合和])|部(?![分赛游])|回(?![合来事去])|场(?![和合比电是])|篇(?!张))).{0,30}$",
    "example": "简介 老夫诸葛村夫",
    "serialNumber": 2
  },
  {
    "id": -4,
    "enable": false,
    "name": "目录(古典、轻小说备用)",
    "rule": "^[ 　\\t]{0,4}(?:序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|第\\s{0,4}[\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]+?\\s{0,4}(?:章|节(?!课)|卷|集(?![合和])|部(?![分赛游])|回(?![合来事去])|场(?![和合比电是])|话|篇(?!张))).{0,30}$",
    "example": "第一章 比上面只多了回和话",
    "serialNumber": 3
  },
  {
    "id": -5,
    "enable": false,
    "name": "数字(纯数字标题)",
    "rule": "(?<=[　\\s])\\d+\\.?[ 　\\t]{0,4}$",
    "example": "12",
    "serialNumber": 4
  },
  {
    "id": -6,
    "enable": false,
    "name": "大写数字(纯数字标题)",
    "rule": "(?<=[　\\s])[零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,12}[ 　\\t]{0,4}$",
    "example": "一百七十",
    "serialNumber": 5
  },
  {
    "id": -7,
    "enable": false,
    "name": "数字混合(纯数字标题)",
    "rule": "(?<=[　\\s])[零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟\\d]{1,12}[ 　\\t]{0,4}$",
    "example": "12\n一百七十",
    "serialNumber": 6
  },
  {
    "id": -8,
    "enable": true,
    "name": "数字 分隔符 标题名称",
    "rule": "^[ 　\\t]{0,4}\\d{1,5}[:：,.， 、_—\\-].{1,30}$",
    "example": "1、这个就是标题",
    "serialNumber": 7
  },
  {
    "id": -9,
    "enable": true,
    "name": "大写数字 分隔符 标题名称",
    "rule": "^[ 　\\t]{0,4}(?:序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|[零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}章?)[ 、_—\\-].{1,30}$",
    "example": "一、只有前面的数字有差别\n二十四章 我瞎编的标题",
    "serialNumber": 8
  },
  {
    "id": -10,
    "enable": false,
    "name": "数字混合 分隔符 标题名称",
    "rule": "^[ 　\\t]{0,4}(?:序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|[零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}章?[ 、_—\\-]|\\d{1,5}章?[:：,.， 、_—\\-]).{0,30}$",
    "example": "1、人参公鸡\n二百二十章 boy next door",
    "serialNumber": 9
  },
  {
    "id": -11,
    "enable": true,
    "name": "正文 标题/序号",
    "rule": "^[ 　\\t]{0,4}正文[ 　]{1,4}.{0,20}$",
    "example": "正文 我奶常山赵子龙",
    "serialNumber": 10
  },
  {
    "id": -12,
    "enable": true,
    "name": "Chapter/Section/Part/Episode 序号 标题",
    "rule": "^[ 　\\t]{0,4}(?:[Cc]hapter|[Ss]ection|[Pp]art|ＰＡＲＴ|[Nn][oO][.、]|[Ee]pisode|(?:内容|文章)?简介|文案|前言|序章|楔子|正文(?!完|结)|终章|后记|尾声|番外)\\s{0,4}\\d{1,4}.{0,30}$",
    "example": "Chapter 1 MyGrandmaIsNB",
    "serialNumber": 11
  },
  {
    "id": -13,
    "enable": false,
    "name": "Chapter(去简介)",
    "rule": "^[ 　\\t]{0,4}(?:[Cc]hapter|[Ss]ection|[Pp]art|ＰＡＲＴ|[Nn][Oo]\\.|[Ee]pisode)\\s{0,4}\\d{1,4}.{0,30}$",
    "example": "Chapter 1 MyGrandmaIsNB",
    "serialNumber": 12
  },
  {
    "id": -14,
    "enable": true,
    "name": "特殊符号 序号 标题",
    "rule": "(?<=[\\s　])[【〔〖「『〈［\\[](?:第|[Cc]hapter)[\\d零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,10}[章节].{0,20}$",
    "example": "【第一章 后面的符号可以没有",
    "serialNumber": 13
  },
  {
    "id": -15,
    "enable": false,
    "name": "特殊符号 标题(成对)",
    "rule": "(?<=[\\s　]{0,4})(?:[\\[〈「『〖〔《（【\\(].{1,30}[\\)】）》〕〗』」〉\\]]?|(?:内容|文章)?简介|文案|前言|序章|楔子|正文(?!完|结)|终章|后记|尾声|番外)[ 　]{0,4}$",
    "example": "『加个直角引号更专业』\n(11)我奶常山赵子聋",
    "serialNumber": 14
  },
  {
    "id": -16,
    "enable": true,
    "name": "特殊符号 标题(单个)",
    "rule": "(?<=[\\s　]{0,4})(?:[☆★✦✧].{1,30}|(?:内容|文章)?简介|文案|前言|序章|楔子|正文(?!完|结)|终章|后记|尾声|番外)[ 　]{0,4}$",
    "example": "☆、晋江作者最喜欢的格式",
    "serialNumber": 15
  },
  {
    "id": -17,
    "enable": true,
    "name": "章/卷 序号 标题",
    "rule": "^[ \\t　]{0,4}(?:(?:内容|文章)?简介|文案|前言|序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|[卷章][\\d零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8})[ 　]{0,4}.{0,30}$",
    "example": "卷五 开源盛世",
    "serialNumber": 16
  },
  {
    "id": -18,
    "enable": false,
    "name": "顶格标题",
    "rule": "^\\S.{1,20}$",
    "example": "20字以内顶格写的都是标题",
    "serialNumber": 17
  },
  {
    "id": -19,
    "enable": false,
    "name": "双标题(前向)",
    "rule": "(?m)(?<=[ \\t　]{0,4})第[\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}章.{0,30}$(?=[\\s　]{0,8}第[\\d零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}章)",
    "example": "第一章 真正的标题\n第一章 这个不要",
    "serialNumber": 18
  },
  {
    "id": -20,
    "enable": false,
    "name": "双标题(后向)",
    "rule": "(?m)(?<=[ \\t　]{0,4}第[\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}章.{0,30}$[\\s　]{0,8})第[\\d零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}章.{0,30}$",
    "example": "第一章 这个标题不要\n第一章真正的标题",
    "serialNumber": 19
  },
  {
    "id": -21,
    "enable": true,
    "name": "书名 括号 序号",
    "rule": "^[一-龥]{1,20}[ 　\\t]{0,4}[(（][\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}[)）][ 　\\t]{0,4}$",
    "example": "标题后面数字有括号(12)",
    "serialNumber": 20
  },
  {
    "id": -22,
    "enable": true,
    "name": "书名 序号",
    "rule": "^[一-龥]{1,20}[ 　\\t]{0,4}[\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}[ 　\\t]{0,4}$",
    "example": "标题后面数字没有括号124",
    "serialNumber": 21
  },
  {
    "id": -23,
    "enable": false,
    "name": "特定字符 标题 特定符号",
    "rule": "(?<=\\={3,6}).{1,40}?(?=\\=)",
    "example": "===起这种标题干什么===",
    "serialNumber": 22
  },
  {
    "id": -24,
    "enable": true,
    "name": "字数分割 分节阅读",
    "rule": "(?<=[ 　\\t]{0,4})(?:.{0,15}分[页节章段]阅读[-_ ]|第\\s{0,4}[\\d零一二两三四五六七八九十百千万]{1,6}\\s{0,4}[页节]).{0,30}$",
    "example": "分节|分页|分段阅读\n第一页",
    "serialNumber": 23
  },
  {
    "id": -25,
    "enable": false,
    "name": "通用规则",
    "rule": "(?im)^.{0,6}(?:[引楔]子|正文(?!完|结)|[引序前]言|[序终]章|扉页|[上中下][部篇卷]|卷首语|后记|尾声|番外|={2,4}|第\\s{0,4}[\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]+?\\s{0,4}(?:章|节(?!课)|卷|页[、 　]|集(?![合和])|部(?![分是门落])|篇(?!张))).{0,40}$|^.{0,6}[\\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟a-z]{1,8}[、. 　].{0,20}$",
    "example": "激进规则,适配更多非常用格式",
    "serialNumber": 24
  },
  {
    "id": -100,
    "enable": false,
    "name": "默认分章规则",
    "rule": "",
    "example": "兜底规则，请勿改动此内容",
    "serialNumber": 99
  }
]
"""#
    public static func load(_ data:Data)->[Self]{
        guard !data.isEmpty else{return defaults}
        return (try? JSONDecoder().decode([Self].self,from:data)) ?? defaults
    }
    public static func decode(_ data:Data)throws->[Self]{
        guard data.count<=1024*1024 else{throw TXTError.limit}
        let decoder=JSONDecoder()
        let rules:[Self]
        if let array=try? decoder.decode([Self].self,from:data){rules=array}
        else{rules=[try decoder.decode(Self.self,from:data)]}
        guard !rules.isEmpty,rules.count<=256,rules.allSatisfy({!$0.name.isEmpty && $0.name.utf8.count<=1024 && $0.rule.utf8.count<=4096}) else{throw TXTError.limit}
        return rules
    }
    public static func merged(_ old:[Self],_ new:[Self])->[Self]{
        var result=old
        for item in new{
            if let index=result.firstIndex(where:{$0.id==item.id}){result[index]=item}else{result.append(item)}
        }
        return result.sorted{$0.serialNumber == $1.serialNumber ? $0.id<$1.id:$0.serialNumber<$1.serialNumber}
    }
    public func compiled()throws->NSRegularExpression{
        guard !rule.isEmpty else{throw TXTError.empty}
        // Built-in upstream patterns are trusted by exact content, not by imported IDs.
        // User rules use the existing bounded subset until full sandboxed Java regex parity.
        if !Self.defaults.contains(where:{$0.rule==rule}){_ = try BoundedRegex.validate(rule)}
        return try NSRegularExpression(pattern:rule,options:.anchorsMatchLines)
    }
    public static func best(in text:String,rules:[Self])->Self?{
        let sample=String(text.prefix(512000))
        let range=NSRange(sample.startIndex...,in:sample)
        var best:Self?,maxCount=1
        for rule in rules.filter({$0.enable && !$0.rule.isEmpty}).sorted(by:{$0.serialNumber<$1.serialNumber}).reversed(){
            guard let regex=try? rule.compiled() else{continue}
            var last=0,count=0
            regex.enumerateMatches(in:sample,range:range){match,_,stop in
                guard let match,match.range.length>0 else{return}
                if last==0 || match.range.location-last>1000{count+=1;last=NSMaxRange(match.range)}
                if count>=4096{stop.pointee=true}
            }
            if count>=maxCount{best=rule;maxCount=count}
        }
        return best
    }
}
