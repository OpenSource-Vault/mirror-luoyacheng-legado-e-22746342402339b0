// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import ContentCore
import RuleEngine
import ScriptContextCore
import ScriptNetworkCore
import JavaScriptRuntime

/// Optional durable callback sink commits each accepted chapter immediately using the job CAS.
    /// Without a sink, the caller receives an in-memory preview only.
public struct BatchChapterLoader:Sendable{
    public static func size(for source:SourceDocument)->Int?{
        if MainSourceEngine.isMain(source){
            let size:Int?
            if case .object(let rules)=source.fields["ruleContent"]{size=rules["maxBatchSize"]?.int ?? source.fields["maxBatchSize"]?.int}
            else{size=source.fields["maxBatchSize"]?.int}
            guard let size,size>1 else{return nil}
            return min(size,20)
        }
        guard case .object(let rules)=source.fields["ruleContent"],
              let script=rules["contentBatch"]?.string,!script.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let size=rules["maxBatchSize"]?.int,size>0 else{return nil}
        return min(size,20)
    }
    private let transport:any BookPageTransport
    public init(transport:any BookPageTransport){self.transport=transport}
    public func load(source:SourceDocument,book:LibraryRecord,chapters:[ChapterRecord],permission:SearchPermission,onSave:(@Sendable (ChapterRecord,ChapterContent)throws->Void)?=nil)async throws->[String:ChapterContent]{
        guard permission.allowScript,permission.allowScriptNetwork,!permission.allowLogin,!permission.allowPOST,
              permission.scriptStorage==nil,source.enabled,source.bookType == .text,book.isTextBook,!book.isLocalBook,
              book.origin==source.url,source.id==permission.sourceID,
              let base=URL(string:source.url),HTTPSOrigin(base)==permission.origin,
              let size=Self.size(for:source),!chapters.isEmpty,chapters.count<=size,
              Set(chapters.map(\.index)).count==chapters.count,Set(chapters.map(\.url)).count==chapters.count else{throw SearchFailure.permission}
        let main=MainSourceEngine.isMain(source)
        let rules:[String:JSONValue]
        if case .object(let fields)=source.fields["ruleContent"]{rules=fields}else{rules=[:]}
        let raw:String
        if main{
            raw="typeof getContentBatch === 'function' ? (getContentBatch(result,book), true) : false"
        }else{
            guard let rule=rules["contentBatch"]?.string else{throw SearchFailure.unsupported}
            raw=rule
        }
        for chapter in chapters{
            guard chapter.bookURL==book.id,chapter.index>=0,chapter.fields["isVip"] != .bool(true),
                  chapter.fields["isPay"] != .bool(true),chapter.fields["isVolume"] != .bool(true),
                  let url=URL(string:chapter.requestURL),permission.origin.allows(url) else{throw SearchFailure.permission}
        }
        for field in ["webJs","sourceRegex","imageDecode","payAction","callBackJs"]{
            if let value=rules[field],value != .null,value != .string(""){throw SearchFailure.unsupported}
        }
        let replacement=rules["replaceRegex"]?.string.flatMap{$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? nil:$0}
        if let replacement{_=try BoundedRegex.wholeContentRule(replacement)}
        let tocBase=book.fields["tocUrl"]?.string.flatMap{URL(string:$0,relativeTo:base)?.absoluteURL} ?? base
        guard permission.origin.allows(tocBase) else{throw SearchFailure.permission}
        let script=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard script.utf8.count<=64*1024,!script.contains("\0") else{throw SearchFailure.limit}
        if script.lowercased().hasPrefix("<js>"){
            guard script.lowercased().hasSuffix("</js>"),!String(script.dropFirst(4).dropLast(5)).lowercased().contains("</js>") else{throw SearchFailure.unsupported}
        }
        var library=try await InlineSourceLibrary.resolveAuthorized(source,permission:permission,transport:transport)
        if main{
            guard let program=source.fields["mainJs"]?.string,program.utf8.count<=128*1024 else{throw SearchFailure.limit}
            library += "\n;\n"+program
            guard library.utf8.count<=128*1024 else{throw SearchFailure.limit}
        }
        guard permission.allows(SourceRequest(url:base)),permission.authorization?.isActive(capability:.script) ?? true else{throw SearchFailure.permission}
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base],maxRequests:6,authorization:permission.authorization),transport:BatchTransport(source:source,permission:permission,transport:transport),baseURL:tocBase)
        let bridge=BatchCallback(chapters:chapters,base:tocBase,origin:permission.origin,replacement:replacement,network:network,authorization:permission.authorization,onSave:onSave)
        let allowed:Set<String>=["title","url","bookUrl","index","isVolume","tag","baseUrl"]
        let result:JSONValue = .array(chapters.map{.object($0.fields.filter{allowed.contains($0.key)})})
        let context=SourceScriptContext(result:result,book:book.fields,chapter:chapters.first?.fields,source:source.fields,baseURL:tocBase)
        try Task.checkCancellation()
        do{
            _=try await SourceScriptSession(sourceID:source.id).evaluate(script,context:context,library:library,limits:ScriptLimits(milliseconds:15000),additional:bridge)
        }catch{
            if let failure=bridge.sinkFailure(){throw failure}
            throw error
        }
        if let failure=bridge.sinkFailure(){throw failure}
        try Task.checkCancellation()
        guard permission.allows(SourceRequest(url:base)),permission.authorization?.isActive(capability:.script) ?? true else{throw SearchFailure.permission}
        return bridge.snapshot()
    }
}
private struct BatchTransport:ScriptHTTPTransport{
    let source:SourceDocument
    let permission:SearchPermission
    let transport:any BookPageTransport
    func send(_ request:SourceRequest)async throws->SourceResponse{
        let checked=try StaticPageRequest.validate(request,source:source,permission:permission)
        return try await transport.fetchPage(checked,source:source,permission:permission)
    }
}
private final class BatchCallback:ScriptUtilityProvider,@unchecked Sendable{
    private let lock=NSLock()
    private let chapters:[ChapterRecord]
    private let base:URL
    private let origin:HTTPSOrigin
    private let replacement:String?
    private let network:SourceScriptNetwork
    private let authorization:SourceAuthorizationLease?
    private var saved:[String:ChapterContent]=[:]
    private var bytes=0
    private var calls=0
    private let onSave:(@Sendable (ChapterRecord,ChapterContent)throws->Void)?
    private var saveError:Error?
    func sinkFailure()->Error?{lock.lock();defer{lock.unlock()};return saveError}
    var additionalMethods:[String]{["cacheContent"]+network.additionalMethods}
    init(chapters:[ChapterRecord],base:URL,origin:HTTPSOrigin,replacement:String?,network:SourceScriptNetwork,authorization:SourceAuthorizationLease?,onSave:(@Sendable (ChapterRecord,ChapterContent)throws->Void)?){
        self.chapters=chapters;self.base=base;self.origin=origin;self.replacement=replacement;self.network=network;self.authorization=authorization;self.onSave=onSave
    }
    func snapshot()->[String:ChapterContent]{lock.lock();defer{lock.unlock()};return saved}
    func invoke(_ request:String)->String{ScriptEnvelope.fail("Controlled invocation required")}
    func invoke(_ request:String,control:ScriptCallControl)->String{
        guard !control.isCancelled,let (name,args)=try? ScriptEnvelope.decode(request) else{return ScriptEnvelope.fail("Invalid callback")}
        guard name=="cacheContent" else{return network.invoke(request,control:control)}
        guard authorization?.isActive(capability:.script) ?? true else{return ScriptEnvelope.fail("NETWORK_DENIED")}
        lock.lock();defer{lock.unlock()}
        do{
            guard saveError==nil else{throw SearchFailure.permission}
            calls+=1
            guard calls<=chapters.count*3,args.count==2,let raw=args[1].string,raw.utf8.count<=512*1024 else{throw SearchFailure.limit}
            let matches:[ChapterRecord]
            if let identifier=args[0].string{
                guard !identifier.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                      let url=URL(string:identifier.trimmingCharacters(in:.whitespacesAndNewlines),relativeTo:base)?.absoluteURL,origin.allows(url) else{throw SearchFailure.permission}
                matches=chapters.filter{$0.requestURL==url.absoluteString || $0.requestURL==identifier}
            }else if case .object(let fields)=args[0],let index=fields["index"]?.int,let url=fields["url"]?.string{
                matches=chapters.filter{$0.index==index && $0.requestURL==url}
            }else{throw SearchFailure.permission}
            guard matches.count==1,let chapter=matches.first else{throw SearchFailure.permission}
            var text=PlainChapterText.normalize(raw)
            if let replacement{text=PlainChapterText.normalize(try BoundedRegex.replaceWholeContent(text,rule:replacement))}
            guard !text.isEmpty else{return ScriptEnvelope.ok(.bool(false))}
            // First successful callback wins, matching the durable store's INSERT
            // conflict behavior. Repeated callbacks cannot overwrite prior text.
            if saved[chapter.url] != nil{return ScriptEnvelope.ok(.bool(true))}
            let next=bytes+text.utf8.count
            guard text.utf8.count<=512*1024,next<=4*1024*1024,!control.isCancelled else{throw SearchFailure.limit}
            let value=ChapterContent(title:chapter.title,text:text)
            guard authorization?.isActive(capability:.script) ?? true else{return ScriptEnvelope.fail("NETWORK_DENIED")}
            if let onSave{
                do{try onSave(chapter,value)}
                catch{saveError=error;throw error}
            }
            saved[chapter.url]=value;bytes=next
            return ScriptEnvelope.ok(.bool(true))
        }catch{return ScriptEnvelope.fail("Invalid batch chapter identity, content or quota")}
    }
}
