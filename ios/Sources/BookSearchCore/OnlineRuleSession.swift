// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import RuleEngine
import ScriptContextCore
import NetworkCore
import ScriptNetworkCore
import JavaScriptRuntime

/// A bounded rule execution scope for a single response. Script fields require
/// explicit permission; optional anonymous network and persisted state are separately granted.
public actor OnlineRuleSession {
    private let source:SourceDocument
    private let permission:SearchPermission
    private let session:SourceScriptSession
    private let started=DispatchTime.now().uptimeNanoseconds
    private var remaining=1600
    private var active=false
    private let transport:(any BookPageTransport)?
    private var library:String?
    private var network:SourceScriptNetwork?
    public init(source:SourceDocument,permission:SearchPermission,transport:(any BookPageTransport)?=nil){
        self.source=source;self.permission=permission;self.session=permission.scriptSession(source:source);self.transport=transport
    }
    public static func isScript(_ rule:String)->Bool{
        let value=rule.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return value.hasPrefix("@js:") || (value.hasPrefix("<js>") && value.hasSuffix("</js>"))
    }
    /// A static selector followed by an explicit JS transformation. Only a
    /// single terminal <js> block is recognized; no arbitrary token rewriting.
    private static func pipeline(_ rule:String)->(String,String)?{
        let value=rule.trimmingCharacters(in:.whitespacesAndNewlines)
        let lower=value.lowercased()
        guard !lower.hasPrefix("<js>"),!lower.hasPrefix("@js:"),lower.hasSuffix("</js>"),
              let start=value.range(of:"<js>",options:.caseInsensitive) else{return nil}
        let prefix=String(value[..<start.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)
        let suffix=String(value[start.lowerBound...])
        guard !prefix.isEmpty else{return nil}
        return (prefix,suffix)
    }
    public static func validate(_ rule:String,list:Bool,permission:SearchPermission)throws{
        let value=rule.trimmingCharacters(in:.whitespacesAndNewlines)
        let candidate=list && (value.hasPrefix("-") || value.hasPrefix("+")) ? String(value.dropFirst()) : value
        if let (prefix,script)=pipeline(candidate){
            guard permission.allowScript,script.utf8.count<=64*1024,!script.contains("\0") else{throw SearchFailure.permission}
            try OnlineSelector.validate(prefix,list:list)
        }else if isScript(candidate){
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
        guard !active else{throw SearchFailure.limit}
        active=true;defer{active=false}
        guard source.enabled,source.id==permission.sourceID,let sourceURL=URL(string:source.url),HTTPSOrigin(sourceURL)==permission.origin,
              baseURL.map({permission.origin.allows($0)}) ?? true,input.utf8.count<=512*1024 else{throw SearchFailure.permission}
        try Self.validate(rule,list:list,permission:permission)
        let pipeline=Self.pipeline(rule)
        guard Self.isScript(rule) || pipeline != nil else{
            return list ? try RuleEngine().elements(rule,in:input) : try RuleEngine().strings(rule,in:input,baseURL:baseURL,resolveURLs:resolveURLs)
        }
        let resultInput:JSONValue
        let script:String
        if let (prefix,suffix)=pipeline{
            let values=list ? try RuleEngine().elements(prefix,in:input):try RuleEngine().strings(prefix,in:input)
            guard values.count<=5000,values.reduce(0,{$0+$1.utf8.count})<=512*1024 else{throw SearchFailure.limit}
            resultInput=list ? .array(values.map{.string($0)}):.string(values.joined(separator:"\n"))
            script=suffix
        }else{resultInput = .string(input);script=rule}
        guard !MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        if library==nil{
            library=try await InlineSourceLibrary.resolveAuthorized(source,permission:permission,transport:transport)
        }
        if permission.allowScriptNetwork,network==nil{
            guard let transport,!permission.allowLogin else{throw SearchFailure.permission}
            network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[sourceURL],allowPOST:permission.allowPOST,maxRequests:6),transport:AuthorizedScriptTransport(source:source,permission:permission,transport:transport),baseURL:baseURL ?? sourceURL)
        }
        guard remaining>0,DispatchTime.now().uptimeNanoseconds-started<20_000_000_000 else{throw SearchFailure.limit}
        remaining-=1
        let context=SourceScriptContext(result:resultInput,key:key,page:page,book:book,chapter:chapter,source:source.fields,baseURL:baseURL ?? sourceURL,src:.string(input))
        let value=try await session.evaluate(script,context:context,library:library ?? "",limits:ScriptLimits(milliseconds:permission.allowScriptNetwork ? 15000:1000),additional:network)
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
