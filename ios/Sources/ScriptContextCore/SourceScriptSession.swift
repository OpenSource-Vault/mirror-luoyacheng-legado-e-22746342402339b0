// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import JavaScriptRuntime
import JavaScriptBridge
import StorageCore
import SourceCore
import RuleEngine
import NetworkCore

public struct SourceScriptContext: Sendable {
    public let result:JSONValue
    public let key:String
    public let page:Int
    public let book:[String:JSONValue]?
    public let chapter:[String:JSONValue]?
    public let source:[String:JSONValue]
    public let baseURL:URL?
    public let src:JSONValue
    public let nextChapterURL:String?
    public let rssArticle:[String:JSONValue]?
    public let fromBookInfo:Bool
    public let url:String?
    public let preserveDOM:Bool
    public let tocFormatIndex:Int?
    public init(result:JSONValue = .null,key:String="",page:Int=1,book:[String:JSONValue]?=nil,chapter:[String:JSONValue]?=nil,source:[String:JSONValue]=[:],baseURL:URL?=nil,src:JSONValue = .null,nextChapterURL:String?=nil,rssArticle:[String:JSONValue]?=nil,fromBookInfo:Bool=false,url:String?=nil,preserveDOM:Bool=false,tocFormatIndex:Int?=nil) {
        self.result=result;self.key=key;self.page=page;self.book=book;self.chapter=chapter;self.source=source;self.baseURL=baseURL;self.src=src;self.nextChapterURL=nextChapterURL;self.rssArticle=rssArticle;self.fromBookInfo=fromBookInfo;self.url=url;self.preserveDOM=preserveDOM;self.tocFormatIndex=tocFormatIndex
    }
    public var bindings:[String:JSONValue] {
        // Expose a conservative set of metadata; never source login credentials,
        // headers, cookies, or arbitrary platform handles.
        func filtered(_ object:[String:JSONValue],_ keys:Set<String>)->JSONValue {
            .object(object.filter{keys.contains($0.key)})
        }
        var bindings:[String:JSONValue]=["result":result,"key":.string(key),"page":.integer(Int64(page)),
                "book":book.map{filtered($0,["name","author","bookUrl","tocUrl","origin","originName","durChapterIndex","durChapterPos","type"])} ?? .null,
                "chapter":chapter.map{filtered($0,["title","url","bookUrl","index","isVolume"])} ?? .null,
                "source":filtered(source,["bookSourceUrl","bookSourceName","bookSourceGroup","bookSourceType","sourceUrl","sourceName","sourceGroup"]),
                "baseUrl":baseURL.map{.string($0.absoluteString)} ?? .null,"src":src,
                "title":chapter?["title"] ?? .null,"nextChapterUrl":nextChapterURL.map{.string($0)} ?? .null,
                "rssArticle":rssArticle.map{filtered($0,["title","link","origin","description"])} ?? .null,
                "fromBookInfo":.bool(fromBookInfo),"url":url.map{.string($0)} ?? .null,"__reader_preserve_dom":.bool(preserveDOM)]
        if let tocFormatIndex{bindings["index"] = .integer(Int64(tocFormatIndex))}
        return bindings
    }
}
public struct ScriptVariables: Codable, Equatable, Sendable {
    public var source:[String:String]
    public var books:[String:[String:String]]
    public var chapters:[String:[String:String]]
    // Independent BaseSource variable, not a magic key in the named map.
    public var sourceVariable:String?
    public var cache:[String:ScriptCacheEntry]?
    public init(source:[String:String]=[:],books:[String:[String:String]]=[:],chapters:[String:[String:String]]=[:]) {
        self.source=source;self.books=books;self.chapters=chapters
    }
}
public enum ScriptEnvelope {
    public static func ok(_ value:JSONValue)->String { encode(["ok":.bool(true),"value":value]) }
    public static func fail(_ message:String)->String { encode(["ok":.bool(false),"error":.string(message)]) }
    private static func encode(_ fields:[String:JSONValue])->String {
        guard let data=try? JSONEncoder().encode(fields),data.count<=512*1024 else { return #"{"ok":false,"error":"Response limit"}"# }
        return String(decoding:data,as:UTF8.self)
    }
    public static func decode(_ request:String)throws -> (String,[JSONValue]) {
        guard request.utf8.count<=512*1024,case .array(let parts)=try JSONDecoder().decode(JSONValue.self,from:Data(request.utf8)),
              parts.count==2,let name=parts[0].string,case .array(let args)=parts[1],args.count<=4 else { throw ScriptFailure.invalidResult }
        return (name,args)
    }
}
private final class VariableBridge: ScriptUtilityProvider,@unchecked Sendable {
    private let lock=NSLock()
    private var variables:ScriptVariables
    private let context:SourceScriptContext
    private let downstream:(any ScriptUtilityProvider)?
    private let pure=JavaUtilityBridge()
    private let dom:ScriptDOMArena
    private let now:@Sendable ()->Date
    init(variables:ScriptVariables,context:SourceScriptContext,downstream:(any ScriptUtilityProvider)?,now:@escaping @Sendable ()->Date,dom:ScriptDOMArena) {
        self.variables=variables;self.context=context;self.downstream=downstream;self.now=now;self.dom=dom
    }
    var additionalMethods:[String] { ["get","put","getSourceVariable","putSourceVariable","getVariable","putVariable","getString","getStringList","getElement","getElements","cacheGet","cachePut","cacheDelete","__domParse","__domInvoke","__domSelectRule","__domReadRule","__domReadRuleRaw"]+(downstream?.additionalMethods ?? []) }
    func snapshot()->ScriptVariables { lock.lock();defer{lock.unlock()};return variables }
    func invoke(_ request:String)->String { invoke(request,control:ScriptCallControl(isCancelled:{false})) }
    func invoke(_ request:String,control:ScriptCallControl)->String {
        guard !control.isCancelled,let (name,args)=try? ScriptEnvelope.decode(request) else { return ScriptEnvelope.fail("Invalid or cancelled call") }
        if ["__domParse","__domInvoke","__domSelectRule","__domReadRule","__domReadRuleRaw"].contains(name){
            do{
                let input=context.src == .null ? context.result:context.src
                let value:JSONValue
                if name=="__domSelectRule",ScriptDOMArena.token(input) != nil,args.count==2,let rule=args[0].string,case .bool(let single)=args[1]{
                    let nodes=try dom.values("@CSS:"+rule,in:input,baseURL:context.baseURL)
                    value=single ? (nodes.first ?? .null):.array(nodes)
                }else{
                    let result=try dom.invoke(name=="__domReadRuleRaw" ? "__domReadRule":name,args:args,defaultHTML:input.string,defaultBase:context.baseURL)
                    if name=="__domReadRule",args.count==4,case .bool(true)=args[2],let raw=result.string{
                        value = .string(try HTML4Entities.decode(raw))
                    }else{value=result}
                }
                guard !control.isCancelled else{return ScriptEnvelope.fail("DOM_CANCELLED")}
                return ScriptEnvelope.ok(value)
            }catch let error as RuleError{
                if case .unsupported(let method)=error{return ScriptEnvelope.fail("DOM_UNSUPPORTED:"+String(method.prefix(128)))}
                return ScriptEnvelope.fail("DOM_LIMIT_OR_INVALID")
            }catch{return ScriptEnvelope.fail("DOM_INVALID")}
        }
        if ["cacheGet","cachePut","cacheDelete"].contains(name){
            lock.lock();defer{lock.unlock()}
            do{
                var next=variables
                let result=try ScriptCache.apply(name,args:args,to:&next,now:now())
                variables=next
                return ScriptEnvelope.ok(result)
            }catch{return ScriptEnvelope.fail("Invalid cache call or quota")}
        }
        if ["getString","getStringList","getElement","getElements"].contains(name){
            do{return ScriptEnvelope.ok(try ScriptRuleBridge.evaluate(name,args:args,context:context,control:control))}
            catch{return ScriptEnvelope.fail("Invalid or unsupported nested rule")}
        }
        if name=="getVariable" || name=="putVariable"{
            lock.lock();defer{lock.unlock()}
            if name=="getVariable"{
                guard args.isEmpty else{return ScriptEnvelope.fail("Invalid variable call")}
                return ScriptEnvelope.ok(.string(variables.sourceVariable ?? ""))
            }
            guard args.count==1 else{return ScriptEnvelope.fail("Invalid variable call")}
            var next=variables
            if args[0] == .null{next.sourceVariable=nil}
            else{
                guard let value=args[0].string,value.utf8.count<=64*1024 else{return ScriptEnvelope.fail("Invalid variable value")}
                next.sourceVariable=value
            }
            guard let data=try? JSONEncoder().encode(next),data.count<=512*1024 else{return ScriptEnvelope.fail("Variable quota")}
            variables=next;return ScriptEnvelope.ok(.null)
        }
        if !["get","put","getSourceVariable","putSourceVariable"].contains(name) || (name=="get" && args.count>=2) {
            if let downstream,downstream.additionalMethods.contains(name) { return downstream.invoke(request,control:control) }
            return pure.invoke(request,control:control)
        }
        guard (name=="get" || name=="getSourceVariable" ? args.count==1 : args.count==2),let key=args.first?.string,!key.isEmpty,key.utf8.count<=256,!key.contains("\0") else { return ScriptEnvelope.fail("Invalid variable key") }
        lock.lock();defer{lock.unlock()}
        let bookID=context.book?["bookUrl"]?.string
        let chapterID=context.chapter?["url"]?.string.flatMap { url in
            bookID.map { "\($0.utf8.count):\($0)\(url)" }
        }
        if name=="getSourceVariable" { return ScriptEnvelope.ok(.string(variables.source[key] ?? "")) }
        if name=="get" {
            if key=="bookName",let title=context.book?["name"]?.string { return ScriptEnvelope.ok(.string(title)) }
            if key=="title",let title=context.chapter?["title"]?.string { return ScriptEnvelope.ok(.string(title)) }
            let values=[chapterID.flatMap{variables.chapters[$0]?[key]},bookID.flatMap{variables.books[$0]?[key]},variables.source[key]]
            return ScriptEnvelope.ok(.string(values.compactMap{$0}.first{ !$0.isEmpty } ?? ""))
        }
        guard args.count==2,let value=args[1].string,value.utf8.count<=64*1024 else { return ScriptEnvelope.fail("Invalid variable value") }
        var next=variables
        if name=="putSourceVariable" { next.source[key]=value }
        else if let chapterID { next.chapters[chapterID,default:[:]][key]=value }
        else if let bookID { next.books[bookID,default:[:]][key]=value }
        else { next.source[key]=value }
        guard let data=try? JSONEncoder().encode(next),data.count<=512*1024 else { return ScriptEnvelope.fail("Variable quota") }
        variables=next
        return ScriptEnvelope.ok(.string(value))
    }
}
/// One instance for one trusted source identity. Snapshot persistence is host-controlled.
/// Changes are published only when the script finishes successfully.
public actor SourceScriptSession {
    public let sourceID:String
    private let runtime:ScriptRuntime
    private var variables:ScriptVariables
    private var active=false
    private let storage:SQLiteSourceStore?
    private let expectedSource:SourceDocument?
    private let now:@Sendable ()->Date
    private let authorizationCheck:(@Sendable ()->Bool)?
    private let commitLease:SourceAuthorizationLease?
    private let commitCapability:SourceAuthorizationCapability
    public init(sourceID:String,variables:ScriptVariables=ScriptVariables(),storage:SQLiteSourceStore?=nil,expectedSource:SourceDocument?=nil,now:@escaping @Sendable ()->Date={Date()},sharedScope:Bool=false,authorizationCheck:(@Sendable ()->Bool)?=nil,commitLease:SourceAuthorizationLease?=nil,commitCapability:SourceAuthorizationCapability = .page) { self.sourceID=sourceID;self.variables=variables;self.storage=storage;self.expectedSource=expectedSource;self.now=now;self.authorizationCheck=authorizationCheck;self.commitLease=commitLease;self.commitCapability=commitCapability;self.runtime=ScriptRuntime(sharedScope:sharedScope && storage==nil) }
    public func snapshot()->ScriptVariables { variables }
    public func evaluate(_ rule:String,context:SourceScriptContext,library:String="",limits:ScriptLimits=ScriptLimits(),additional:(any ScriptUtilityProvider)?=nil,domArena:ScriptDOMArena?=nil) async throws -> JSONValue {
        guard !sourceID.isEmpty,!active,context.page>0,let stored=try? JSONEncoder().encode(variables),stored.count<=512*1024 else { throw ScriptFailure.limit }
        guard authorizationCheck?() ?? true,
              commitLease.map({$0.sourceKey==sourceID && $0.isActive(capability:commitCapability)}) ?? true else{throw CancellationError()}
        active=true;defer{active=false}
        let persisted=try storage?.scriptState(sourceID:sourceID,expectedSource:expectedSource)
        let before:ScriptVariables
        if let persisted { before=try JSONDecoder().decode(ScriptVariables.self,from:persisted.payload) }
        else { before=variables }
        let bridge=VariableBridge(variables:before,context:context,downstream:additional,now:now,dom:domArena ?? ScriptDOMArena())
        let trimmed=rule.trimmingCharacters(in:.whitespacesAndNewlines)
        let script:String
        if trimmed.lowercased().hasPrefix("@js:") { script=String(trimmed.dropFirst(4)) }
        else if trimmed.lowercased().hasPrefix("<js>"),trimmed.lowercased().hasSuffix("</js>") { script=String(trimmed.dropFirst(4).dropLast(5)) }
        else { script=rule }
        let value=try await runtime.evaluate(script,limits:limits,utilities:bridge,bindings:context.bindings,library:library)
        try Task.checkCancellation()
        let next=bridge.snapshot()
        guard authorizationCheck?() ?? true else{throw CancellationError()}
        if let lease=commitLease{
            guard lease.sourceKey==sourceID,lease.isActive(capability:commitCapability) else{throw SourceAuthorizationError.denied}
        }
        if let storage,next != before {
            let payload=try JSONEncoder().encode(next)
            if let lease=commitLease {
                _=try lease.withAuthorizedCommit(capability:commitCapability){
                    try storage.saveScriptState(sourceID:sourceID,payload:payload,expectedRevision:persisted?.revision ?? 0,expectedSource:expectedSource)
                }
            }else{
                _=try storage.saveScriptState(sourceID:sourceID,payload:payload,expectedRevision:persisted?.revision ?? 0,expectedSource:expectedSource)
            }
        }
        variables=next
        return value
    }
}
