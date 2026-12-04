// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import RuleEngine
import ScriptContextCore
import NetworkCore

/// A bounded rule execution scope for a single response. Script fields require
/// explicit permission; no network bridge, persisted state, or host objects.
public actor OnlineRuleSession {
    private let source:SourceDocument
    private let permission:SearchPermission
    private let session:SourceScriptSession
    private let started=DispatchTime.now().uptimeNanoseconds
    private var remaining=1600
    public init(source:SourceDocument,permission:SearchPermission){
        self.source=source;self.permission=permission;self.session=SourceScriptSession(sourceID:source.id)
    }
    public static func isScript(_ rule:String)->Bool{
        let value=rule.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return value.hasPrefix("@js:") || (value.hasPrefix("<js>") && value.hasSuffix("</js>"))
    }
    public static func validate(_ rule:String,list:Bool,permission:SearchPermission)throws{
        let value=rule.trimmingCharacters(in:.whitespacesAndNewlines)
        let candidate=list && (value.hasPrefix("-") || value.hasPrefix("+")) ? String(value.dropFirst()) : value
        if isScript(candidate){
            guard permission.allowScript,candidate.utf8.count<=64*1024,!candidate.contains("\0") else{throw SearchFailure.permission}
        }else{try OnlineSelector.validate(value,list:list)}
    }
    public func strings(_ rule:String,in input:String,baseURL:URL?=nil,resolveURLs:Bool=false,key:String="",page:Int=1,book:[String:JSONValue]?=nil,chapter:[String:JSONValue]?=nil)async throws->[String]{
        try await evaluate(rule,in:input,list:false,baseURL:baseURL,resolveURLs:resolveURLs,key:key,page:page,book:book,chapter:chapter)
    }
    public func elements(_ rule:String,in input:String,baseURL:URL?=nil,key:String="",page:Int=1,book:[String:JSONValue]?=nil)async throws->[String]{
        try await evaluate(rule,in:input,list:true,baseURL:baseURL,resolveURLs:false,key:key,page:page,book:book,chapter:nil)
    }
    private func evaluate(_ rule:String,in input:String,list:Bool,baseURL:URL?,resolveURLs:Bool,key:String,page:Int,book:[String:JSONValue]?,chapter:[String:JSONValue]?)async throws->[String]{
        try Task.checkCancellation()
        guard source.enabled,source.id==permission.sourceID,let sourceURL=URL(string:source.url),HTTPSOrigin(sourceURL)==permission.origin,
              baseURL.map({permission.origin.allows($0)}) ?? true,input.utf8.count<=512*1024 else{throw SearchFailure.permission}
        try Self.validate(rule,list:list,permission:permission)
        guard Self.isScript(rule) else{
            return list ? try RuleEngine().elements(rule,in:input) : try RuleEngine().strings(rule,in:input,baseURL:baseURL,resolveURLs:resolveURLs)
        }
        for name in ["mainJs","jsLib"] where !(source.fields[name]?.string ?? "").isEmpty{throw SearchFailure.unsupported}
        guard remaining>0,DispatchTime.now().uptimeNanoseconds-started<20_000_000_000 else{throw SearchFailure.limit}
        remaining-=1
        let context=SourceScriptContext(result:.string(input),key:key,page:page,book:book,chapter:chapter,source:source.fields,baseURL:baseURL ?? sourceURL,src:.string(input))
        let value=try await session.evaluate(rule,context:context)
        try Task.checkCancellation()
        guard DispatchTime.now().uptimeNanoseconds-started<20_000_000_000 else{throw SearchFailure.limit}
        let items:[JSONValue]
        if case .array(let array)=value{items=array}else{items=[value]}
        guard items.count<=5000 else{throw SearchFailure.limit}
        var output:[String]=[],bytes=0
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        for item in items{
            if item == .null{continue}
            let text:String
            if let value=item.string{text=value}else{text=String(decoding:try encoder.encode(item),as:UTF8.self)}
            bytes+=text.utf8.count
            guard bytes<=512*1024 else{throw SearchFailure.limit}
            if resolveURLs{
                guard !text.isEmpty,text.utf8.count<=8192,let url=URL(string:text,relativeTo:baseURL)?.absoluteURL,permission.origin.allows(url) else{throw SearchFailure.permission}
                output.append(url.absoluteString)
            }else{output.append(text)}
        }
        return output
    }
}
