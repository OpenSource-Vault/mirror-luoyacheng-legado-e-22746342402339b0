// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RuleEngine

public enum ChineseConversion:String,CaseIterable,Codable,Sendable {case original,simplified,traditional}
public struct LiteralReplacement:Codable,Equatable,Sendable,Identifiable {
    public var id=UUID()
    public var name:String
    public var pattern:String
    public var replacement:String
    public var enabled:Bool=true
    public var title:Bool=false
    public var body:Bool=true
    public var scope:String=""
    public var excludedScope:String?
    // Original CCSSNE rule identity and editable metadata; optional for existing iOS settings.
    public var originalID:Int64?
    public var group:String?
    public var timeoutMillisecond:Int64?
    public var groups:[String]{Self.splitGroups(group ?? "")}
    public static func splitGroups(_ raw:String)->[String]{var seen=Set<String>();return raw.split(whereSeparator:{",;，；".contains($0)}).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty && seen.insert($0).inserted}}
    public var exportID:Int64{originalID ?? (Int64(id.uuidString.replacingOccurrences(of:"-",with:"").prefix(15),radix:16) ?? 0)}
    // Imported Android scope matches containment of book name or source URL.
    public var androidScope:Bool?
    // Optional for old JSON settings.
    public var regex:Bool?
    public var usesRegex:Bool{get{regex ?? false}set{regex=newValue}}
    public init(name:String,pattern:String,replacement:String=""){self.name=name;self.pattern=pattern;self.replacement=replacement}
    public var valid:Bool{
        guard !pattern.isEmpty,pattern.utf8.count<=1024,replacement.utf8.count<=4096,
              name.utf8.count<=256,(group?.utf8.count ?? 0)<=4096,scope.utf8.count<=1024,(excludedScope?.utf8.count ?? 0)<=1024,(title || body) else{return false}
        if usesRegex{
            guard let groups=try? BoundedRegex.validate(pattern) else{return false}
            do{try BoundedRegex.validateReplacement(replacement,groups:groups)}catch{return false}
        }
        return true
    }
}
public struct CleanupPreferences:Codable,Equatable,Sendable {
    public var conversion:ChineseConversion = .original
    public var rules:[LiteralReplacement]=[]
    public init(){}
    /// Subscribed rules receive fresh UUIDs on decode. Compare semantics rather
    /// than identity; preserve locally configured rule order and UUIDs.
    public static func appendingUnique(_ incoming:[LiteralReplacement],to current:[LiteralReplacement])throws->[LiteralReplacement]{
        guard current.count<=64,incoming.count<=64,(current+incoming).allSatisfy(\.valid) else{throw CleanupError.limit}
        func key(_ rule:LiteralReplacement)->LiteralReplacement{
            var value=rule;value.id=UUID(uuidString:"00000000-0000-0000-0000-000000000000")!;value.originalID=nil
            return value
        }
        var result=current
        for item in incoming where !result.contains(where:{key($0)==key(item)}){
            guard result.count<64 else{throw CleanupError.limit}
            result.append(item)
        }
        return result
    }
    public static func decode(_ data:Data)->Self{
        guard data.count<=256*1024,let value=try? JSONDecoder().decode(Self.self,from:data),
              value.rules.count<=64,value.rules.allSatisfy(\.valid) else{return Self()}
        return value
    }
    /// Export original rule fields, rather than the private iOS preferences schema.
    public static func exportOriginal(_ rules:[LiteralReplacement])throws->Data{
        guard rules.count<=64,rules.allSatisfy(\.valid) else{throw CleanupError.limit}
        struct Android:Encodable{
            let id:Int64
            let name:String
            let group:String?
            let pattern:String
            let replacement:String
            let scope:String?
            let scopeTitle:Bool
            let scopeContent:Bool
            let excludeScope:String?
            let isEnabled:Bool
            let isRegex:Bool
            let timeoutMillisecond:Int64
            let order:Int
        }
        let values=rules.enumerated().map{index,rule in
            Android(id:rule.exportID,name:rule.name,group:rule.group,pattern:rule.pattern,replacement:rule.replacement,scope:rule.scope.isEmpty ? nil:rule.scope,scopeTitle:rule.title,scopeContent:rule.body,excludeScope:rule.excludedScope,isEnabled:rule.enabled,isRegex:rule.usesRegex,timeoutMillisecond:rule.timeoutMillisecond ?? 3000,order:index)
        }
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        return try encoder.encode(values)
    }
    public static func mergingOriginal(_ incoming:[LiteralReplacement],into current:[LiteralReplacement])throws->[LiteralReplacement]{
        var result=current
        for var rule in incoming{
            if let originalID=rule.originalID,let index=result.firstIndex(where:{$0.exportID==originalID}){
                rule.id=result[index].id;result[index]=rule
            }else{result.append(rule)}
        }
        guard result.count<=64,result.allSatisfy(\.valid) else{throw CleanupError.limit}
        return result
    }
    /// Import the original Android literal subset; reject unsupported regex or scope
    /// semantics instead of quietly changing the meaning of an imported rule.
    public static func importLiteral(_ raw:String)throws->[LiteralReplacement] {
        try importCompatible(raw,allowRegex:false)
    }
    public static func importCompatible(_ raw:String,allowRegex:Bool=true)throws->[LiteralReplacement] {
        struct Android:Decodable {
            let id:Int64?
            let group:String?
            let timeoutMillisecond:Int64?
            let name:String?
            let pattern:String
            let replacement:String?
            let isRegex:Bool?
            let isEnabled:Bool?
            let scopeTitle:Bool?
            let scopeContent:Bool?
            let scope:String?
            let excludeScope:String?
            let scopeSource:Bool?
            let order:Int?
            let sortOrder:Int?
        }
        let data=Data(raw.utf8)
        guard data.count<=256*1024 else{throw CleanupError.limit}
        let decoder=JSONDecoder()
        let items:[Android]
        if let list=try? decoder.decode([Android].self,from:data){items=list}
        else{items=[try decoder.decode(Android.self,from:data)]}
        guard items.count<=64 else{throw CleanupError.limit}
        return try items.enumerated().sorted{
            let a=$0.element.order ?? $0.element.sortOrder ?? $0.offset,b=$1.element.order ?? $1.element.sortOrder ?? $1.offset
            return a==b ? $0.offset<$1.offset:a<b
        }.map{item in
            let value=item.element
            guard let isRegex=value.isRegex,(!isRegex || allowRegex),value.scopeSource != true else{throw CleanupError.unsupported}
            var rule=LiteralReplacement(name:value.name ?? "导入规则",pattern:value.pattern,replacement:value.replacement ?? "")
            rule.originalID=value.id;rule.group=value.group;rule.timeoutMillisecond=value.timeoutMillisecond
            rule.usesRegex=isRegex
            rule.enabled=value.isEnabled ?? true;rule.title=value.scopeTitle ?? false;rule.body=value.scopeContent ?? true
            rule.scope=value.scope ?? "";rule.excludedScope=value.excludeScope;rule.androidScope=true
            guard rule.valid else{throw CleanupError.unsupported}
            return rule
        }
    }
}
public enum CleanupError:Error {case limit,unsupported,empty}
public enum TextCleanup {
    public static func apply(_ input:ChapterContent,preferences:CleanupPreferences,bookTitle:String,sourceName:String,sourceURL:String="")throws->ChapterContent{
        guard preferences.rules.count<=64,preferences.rules.allSatisfy(\.valid),
              input.text.utf8.count<=512*1024,input.title.utf8.count<=8192 else{throw CleanupError.limit}
        var title=input.title,body=input.text
        func replace(_ text:String,_ rule:LiteralReplacement)throws->String{
            if rule.usesRegex{
                let groups=try BoundedRegex.validate(rule.pattern)
                try BoundedRegex.validateReplacement(rule.replacement,groups:groups)
                let regex=try NSRegularExpression(pattern:rule.pattern)
                let ns=text as NSString
                var out="",cursor=0,bytes=0,count=0
                func append(_ value:String)throws{
                    let size=value.utf8.count
                    guard size<=512*1024-bytes else{throw CleanupError.limit}
                    out+=value;bytes+=size
                }
                while cursor<ns.length{
                    try Task.checkCancellation()
                    // Preserve ^/$ semantics relative to the original string.
                    guard let match=regex.firstMatch(in:text,options:[.withTransparentBounds,.withoutAnchoringBounds],range:NSRange(location:cursor,length:ns.length-cursor)) else{break}
                    let range=match.range
                    guard range.length>0,range.location>=cursor else{throw CleanupError.unsupported}
                    count+=1;guard count<=32768 else{throw CleanupError.limit}
                    try append(ns.substring(with:NSRange(location:cursor,length:range.location-cursor)))
                    try append(regex.replacementString(for:match,in:text,offset:0,template:rule.replacement))
                    cursor=NSMaxRange(range)
                }
                try append(ns.substring(from:cursor))
                return out
            }
            // Bound growth BEFORE allocating the replaced string.
            var cursor=text.startIndex,count=0
            while let range=text.range(of:rule.pattern,options:.literal,range:cursor..<text.endIndex){
                count+=1;cursor=range.upperBound
                if count%256==0{try Task.checkCancellation()}
            }
            let growth=max(0,rule.replacement.utf8.count-rule.pattern.utf8.count)
            guard growth==0 || count<=(512*1024-text.utf8.count)/growth else{throw CleanupError.limit}
            let result=text.replacingOccurrences(of:rule.pattern,with:rule.replacement,options:.literal)
            guard result.utf8.count<=512*1024 else{throw CleanupError.limit}
            return result
        }
        func matches(_ rule:LiteralReplacement)->Bool{
            let identifiers=[bookTitle,rule.androidScope==true ? sourceURL:sourceName].filter{!$0.isEmpty}
            func contains(_ scope:String)->Bool{
                if rule.androidScope==true{return identifiers.contains{scope.localizedCaseInsensitiveContains($0)}}
                return identifiers.contains(scope)
            }
            return rule.enabled && (rule.scope.isEmpty || contains(rule.scope)) &&
                !(rule.excludedScope.map{!$0.isEmpty && contains($0)} ?? false)
        }
        for rule in preferences.rules where matches(rule){
            try Task.checkCancellation()
            if rule.title{title=try replace(title,rule)}
            if rule.body{body=try replace(body,rule)}
        }
        if preferences.conversion != .original{
            let transform=StringTransform(rawValue:preferences.conversion == .simplified ? "Traditional-Simplified":"Simplified-Traditional")
            guard let t=title.applyingTransform(transform,reverse:false),let b=body.applyingTransform(transform,reverse:false) else{throw CleanupError.unsupported}
            title=t;body=b
        }
        guard !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw CleanupError.empty}
        guard body.utf8.count<=512*1024 else{throw CleanupError.limit}
        return ChapterContent(title:String(title.prefix(1024)),text:body)
    }
}
