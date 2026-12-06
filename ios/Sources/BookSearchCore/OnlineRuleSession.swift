// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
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
    private var remaining=10000
    private let dom=ScriptDOMArena()
    private var active=false
    private let transport:(any BookPageTransport)?
    private var library:String?
    private var network:SourceScriptNetwork?
    private var itemScopes=Set<String>()
    private func itemKey(_ value:JSONValue)throws->String{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        return SHA256.hash(data:try encoder.encode(value)).map{String(format:"%02x",$0)}.joined()
    }
    public init(source:SourceDocument,permission:SearchPermission,transport:(any BookPageTransport)?=nil){
        self.source=source;self.permission=permission;self.session=permission.scriptSession(source:source,sharedScope:true);self.transport=transport
    }
    public static func isScript(_ rule:String)->Bool{
        let value=rule.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return value.hasPrefix("@js:") || (value.hasPrefix("<js>") && value.hasSuffix("</js>"))
    }
    private enum Stage{
        case selector(String),script(String)
    }
    // Parse an explicitly delimited chain, preflight every stage before executing
    // any script. Embedded closing tags in a JS string are not supported.
    private static func stages(_ raw:String,list:Bool,permission:SearchPermission)throws->[Stage]{
        var rule=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if list && (rule.hasPrefix("-") || rule.hasPrefix("+")){rule.removeFirst()}
        guard !rule.isEmpty,rule.utf8.count<=64*1024,!rule.contains("\0") else{throw SearchFailure.unsupported}
        var stages:[Stage]=[]
        while !rule.isEmpty{
            if rule.lowercased().hasPrefix("@js:"){
                guard permission.allowScript else{throw SearchFailure.permission}
                stages.append(.script(rule));break
            }
            if let opening=rule.range(of:"<js>",options:.caseInsensitive){
                let prefix=String(rule[..<opening.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)
                if !prefix.isEmpty{stages.append(.selector(prefix))}
                let rest=rule[opening.upperBound...]
                guard permission.allowScript,let closing=rest.range(of:"</js>",options:.caseInsensitive) else{throw SearchFailure.permission}
                let script=String(rest[..<closing.lowerBound])
                guard !script.isEmpty,!script.lowercased().contains("<js>") else{throw SearchFailure.unsupported}
                stages.append(.script("@js:"+script))
                rule=String(rest[closing.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines)
            }else{stages.append(.selector(rule));break}
            guard stages.count<=8 else{throw SearchFailure.limit}
        }
        guard !stages.isEmpty,stages.count<=8 else{throw SearchFailure.limit}
        for stage in stages{
            if case .selector(let selector)=stage{try OnlineSelector.validate(selector,list:list)}
        }
        return stages
    }
    public static func validate(_ rule:String,list:Bool,permission:SearchPermission)throws{
        let directive=try RuleVariableDirective.parse(rule)
        if directive.present{
            guard !list || directive.readKey==nil else{throw SearchFailure.unsupported}
            if !directive.remainder.isEmpty{
                // This initial directive subset accepts static selectors only.
                try OnlineSelector.validate(directive.remainder,list:list)
            }
        }else{_=try stages(rule,list:list,permission:permission)}
    }
    public func strings(_ rule:String,in input:String,baseURL:URL?=nil,resolveURLs:Bool=false,key:String="",page:Int=1,book:[String:JSONValue]?=nil,chapter:[String:JSONValue]?=nil,nextChapterURL:String?=nil)async throws->[String]{
        try await strings(rule,in:.string(input),baseURL:baseURL,resolveURLs:resolveURLs,key:key,page:page,book:book,chapter:chapter,nextChapterURL:nextChapterURL)
    }
    public func elements(_ rule:String,in input:String,baseURL:URL?=nil,key:String="",page:Int=1,book:[String:JSONValue]?=nil)async throws->[String]{
        try await values(rule,in:.string(input),baseURL:baseURL,key:key,page:page,book:book).map{try dom.materialize($0)}
    }
    public func validateValue(_ input:JSONValue,maxBytes:Int)throws{try dom.validateValue(input,maxBytes:maxBytes)}
    /// Resolve an extracted pagination rule with the same scoped variable
    /// session as the field rules. No new network bridge is installed here.
    public func prepareLinkedRequest(_ raw:String,baseURL:URL,page:Int,book:[String:JSONValue]?=nil,chapter:[String:JSONValue]?=nil)async throws->SourceRequest{
        guard !active,remaining>0,DispatchTime.now().uptimeNanoseconds-started<20_000_000_000,
              permission.allows(SourceRequest(url:baseURL)) else{throw SearchFailure.permission}
        active=true;defer{active=false};remaining-=1
        let request=try await InlineRequestExpression.request(raw,source:source,permission:permission,key:"",page:page,base:baseURL,book:book,chapter:chapter,session:session)
        try Task.checkCancellation()
        guard permission.allows(request) else{throw SearchFailure.permission}
        return request
    }
    public func values(_ rule:String,in input:JSONValue,baseURL:URL?=nil,key:String="",page:Int=1,book:[String:JSONValue]?=nil)async throws->[JSONValue]{
        let values=try await evaluate(rule,in:input,list:true,baseURL:baseURL,resolveURLs:false,key:key,page:page,book:book,chapter:nil,nextChapterURL:nil)
        guard itemScopes.count+values.count<=10000 else{throw SearchFailure.limit}
        for value in values{itemScopes.insert(try itemKey(value))}
        return values
    }
    public func strings(_ rule:String,in input:JSONValue,baseURL:URL?=nil,resolveURLs:Bool=false,key:String="",page:Int=1,book:[String:JSONValue]?=nil,chapter:[String:JSONValue]?=nil,nextChapterURL:String?=nil)async throws->[String]{
        try await evaluate(rule,in:input,list:false,baseURL:baseURL,resolveURLs:resolveURLs,key:key,page:page,book:book,chapter:chapter,nextChapterURL:nextChapterURL).map{try dom.materialize($0)}
    }
    private func evaluate(_ rule:String,in input:JSONValue,list:Bool,baseURL:URL?,resolveURLs:Bool,key:String,page:Int,book:[String:JSONValue]?,chapter:[String:JSONValue]?,nextChapterURL:String?)async throws->[JSONValue]{
        try Task.checkCancellation()
        guard !active else{throw SearchFailure.limit}
        active=true;defer{active=false}
        guard source.enabled,source.id==permission.sourceID,let sourceURL=URL(string:source.url),HTTPSOrigin(sourceURL)==permission.origin,
              baseURL.map({permission.origin.allows($0)}) ?? true else{throw SearchFailure.permission}
        func checkLease()throws{
            try Task.checkCancellation()
            guard permission.allows(SourceRequest(url:baseURL ?? sourceURL)) else{throw SearchFailure.permission}
        }
        try checkLease()
        try dom.validateValue(input,maxBytes:512*1024)
        guard remaining>0,DispatchTime.now().uptimeNanoseconds-started<20_000_000_000 else{throw SearchFailure.limit}
        let itemID=try itemKey(input)
        let scopedID=itemScopes.contains(itemID) ? itemID:nil
        let authorizationCheck:@Sendable ()->Bool={ [permission] in
            permission.allows(SourceRequest(url:baseURL ?? sourceURL))
        }
        let directive=try RuleVariableDirective.parse(rule)
        if directive.present{
            try Self.validate(rule,list:list,permission:permission)
            guard remaining>directive.assignments.count else{throw SearchFailure.limit}
            remaining-=directive.assignments.count+1
            var assignments:[String:String]=[:]
            for (name,selector) in directive.assignments{
                try checkLease()
                assignments[name]=try dom.readStrings(selector,in:input,baseURL:baseURL).joined(separator:"\n")
            }
            var values:[JSONValue]=[]
            if !directive.remainder.isEmpty{
                if list{values=try dom.values(directive.remainder,in:input,baseURL:baseURL)}
                else{values=try dom.readStrings(directive.remainder,in:input,baseURL:baseURL,resolveURLs:resolveURLs).map{.string($0)}}
            }
            let context=SourceScriptContext(result:input,key:key,page:page,book:book,chapter:chapter,source:source.fields,baseURL:baseURL ?? sourceURL,ruleDataID:scopedID)
            try checkLease()
            if let read=try await session.applyRuleVariables(assignments,readKey:directive.readKey,context:context,commitCheck:authorizationCheck){
                if resolveURLs{
                    guard let url=URL(string:read,relativeTo:baseURL)?.absoluteURL,permission.origin.allows(url) else{throw SearchFailure.permission}
                    values=[.string(url.absoluteString)]
                }else{values=[.string(read)]}
            }
            try checkLease()
            return values
        }
        let stages=try Self.stages(rule,list:list,permission:permission)
        if stages.count==1,case .selector(let selector)=stages[0]{
            remaining-=1
            if list,let values=try dom.selectRule(selector,in:input,baseURL:baseURL){try checkLease();return values}
            if !list,let values=try dom.strings(selector,in:input,baseURL:baseURL,resolveURLs:resolveURLs){
                try checkLease()
                return values.map{.string($0)}
            }
            let raw=try dom.materialize(input)
            let values=list ? try RuleEngine().elements(selector,in:raw):try RuleEngine().strings(selector,in:raw,baseURL:baseURL,resolveURLs:resolveURLs)
            try checkLease()
            return values.map{.string($0)}
        }
        guard !MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        if library==nil{
            library=try await InlineSourceLibrary.resolveAuthorized(source,permission:permission,transport:transport)
        }
        if permission.allowScriptNetwork,network==nil{
            guard let transport,!permission.allowLogin else{throw SearchFailure.permission}
            network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[sourceURL],allowPOST:permission.allowPOST,maxRequests:6,authorization:permission.authorization),transport:AuthorizedScriptTransport(source:source,permission:permission,transport:transport),baseURL:baseURL ?? sourceURL)
        }
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        func serialized(_ value:JSONValue)throws->String{
            if let text=value.string{return text}
            return String(decoding:try encoder.encode(value),as:UTF8.self)
        }
        var value:JSONValue = input
        for stage in stages{
            try checkLease()
            guard remaining>0,DispatchTime.now().uptimeNanoseconds-started<20_000_000_000 else{throw SearchFailure.limit}
            remaining-=1
            switch stage{
            case .selector(let selector):
                let inputs:[JSONValue]
                if case .array(let items)=value{inputs=items}else{inputs=[value]}
                guard inputs.count<=5000 else{throw SearchFailure.limit}
                var output:[JSONValue]=[],bytes=0
                for item in inputs{
                    try Task.checkCancellation()
                    guard DispatchTime.now().uptimeNanoseconds-started<20_000_000_000 else{throw SearchFailure.limit}
                    let values:[JSONValue]
                    if list,let nodes=try dom.selectRule(selector,in:item,baseURL:baseURL){values=nodes}
                    else if !list,let fields=try dom.strings(selector,in:item,baseURL:baseURL){values=fields.map{.string($0)}}
                    else{
                        let raw=try serialized(item)
                        let strings=list ? try RuleEngine().elements(selector,in:raw):try RuleEngine().strings(selector,in:raw)
                        values=strings.map{.string($0)}
                    }
                    for item in values{
                        bytes+=try encoder.encode(item).count
                        guard output.count<5000,bytes<=512*1024 else{throw SearchFailure.limit}
                        output.append(item)
                    }
                }
                value=list ? .array(output):.string(output.compactMap(\.string).joined(separator:"\n"))
            case .script(let script):
                let context=SourceScriptContext(result:value,key:key,page:page,book:book,chapter:chapter,source:source.fields,baseURL:baseURL ?? sourceURL,src:input,nextChapterURL:nextChapterURL,preserveDOM:true,ruleDataID:scopedID)
                value=try await session.evaluate(script,context:context,library:library ?? "",limits:ScriptLimits(milliseconds:permission.allowScriptNetwork ? 15000:1000),additional:network,domArena:dom,commitCheck:authorizationCheck)
            }
            try checkLease()
            guard try encoder.encode(value).count<=512*1024,DispatchTime.now().uptimeNanoseconds-started<20_000_000_000 else{throw SearchFailure.limit}
        }
        let items:[JSONValue]
        if case .array(let array)=value{items=array}else{items=[value]}
        guard items.count<=5000 else{throw SearchFailure.limit}
        var output:[JSONValue]=[],bytes=0
        for item in items{
            if item == .null{continue}
            if list,ScriptDOMArena.token(item) != nil{
                // Validate ownership now; do not expose unknown/stale markers.
                _=try dom.materialize(item)
                output.append(item);continue
            }
            let text=try dom.materialize(item)
            bytes+=text.utf8.count
            guard bytes<=512*1024 else{throw SearchFailure.limit}
            if resolveURLs{
                guard !text.isEmpty,text.utf8.count<=8192,let url=URL(string:text,relativeTo:baseURL)?.absoluteURL,permission.origin.allows(url) else{throw SearchFailure.permission}
                output.append(.string(url.absoluteString))
            }else{output.append(.string(text))}
        }
        try checkLease()
        return output
    }
}
