// SPDX-License-Identifier: GPL-3.0-only
import Foundation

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
    public init(name:String,pattern:String,replacement:String=""){self.name=name;self.pattern=pattern;self.replacement=replacement}
    public var valid:Bool{
        !pattern.isEmpty && pattern.utf8.count<=1024 && replacement.utf8.count<=4096 &&
        name.utf8.count<=256 && scope.utf8.count<=1024 && (title || body)
    }
}
public struct CleanupPreferences:Codable,Equatable,Sendable {
    public var conversion:ChineseConversion = .original
    public var rules:[LiteralReplacement]=[]
    public init(){}
    public static func decode(_ data:Data)->Self{
        guard data.count<=256*1024,let value=try? JSONDecoder().decode(Self.self,from:data),
              value.rules.count<=64,value.rules.allSatisfy(\.valid) else{return Self()}
        return value
    }
    /// Import the original Android literal subset; reject unsupported regex or scope
    /// semantics instead of quietly changing the meaning of an imported rule.
    public static func importLiteral(_ raw:String)throws->[LiteralReplacement] {
        struct Android:Decodable {
            let name:String?
            let pattern:String
            let replacement:String?
            let isRegex:Bool?
            let isEnabled:Bool?
            let scopeTitle:Bool?
            let scopeContent:Bool?
            let scope:String?
            let excludeScope:String?
        }
        let data=Data(raw.utf8)
        guard data.count<=256*1024 else{throw CleanupError.limit}
        let decoder=JSONDecoder()
        let items:[Android]
        if let list=try? decoder.decode([Android].self,from:data){items=list}
        else{items=[try decoder.decode(Android.self,from:data)]}
        guard items.count<=64 else{throw CleanupError.limit}
        return try items.map{
            guard $0.isRegex==false,($0.scope ?? "").isEmpty,($0.excludeScope ?? "").isEmpty else{throw CleanupError.unsupported}
            var rule=LiteralReplacement(name:$0.name ?? "导入规则",pattern:$0.pattern,replacement:$0.replacement ?? "")
            rule.enabled=$0.isEnabled ?? true;rule.title=$0.scopeTitle ?? false;rule.body=$0.scopeContent ?? true
            guard rule.valid else{throw CleanupError.unsupported}
            return rule
        }
    }
}
public enum CleanupError:Error {case limit,unsupported,empty}
public enum TextCleanup {
    public static func apply(_ input:ChapterContent,preferences:CleanupPreferences,bookTitle:String,sourceName:String)throws->ChapterContent{
        guard preferences.rules.count<=64,preferences.rules.allSatisfy(\.valid),
              input.text.utf8.count<=512*1024,input.title.utf8.count<=8192 else{throw CleanupError.limit}
        var title=input.title,body=input.text
        func replace(_ text:String,_ rule:LiteralReplacement)throws->String{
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
        for rule in preferences.rules where rule.enabled && (rule.scope.isEmpty || rule.scope==bookTitle || rule.scope==sourceName){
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
