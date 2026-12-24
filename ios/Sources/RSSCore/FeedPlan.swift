// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import CryptoKit
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import RuleEngine
import ContentCore

public struct FeedPlan:Sendable{
    public let source:SourceDocument
    public let permission:SearchPermission
    public let request:SourceRequest
    private let rules:[String:String]
    public let categoryID:String?
    public init(source:SourceDocument,allowScript:Bool=false,category:OriginalFeedCategory?=nil,authorization:SourceAuthorizationLease?=nil)throws{
        guard source.kind == .rss,source.enabled,let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw SearchFailure.permission}
        let grant=SearchPermission(sourceID:source.id,origin:origin,authorization:authorization).grantingScript(allowScript)
        if let header=source.fields["header"]?.string,OnlineRuleSession.isScript(header){throw SearchFailure.unsupported}
        // Only response-local script rules; no injected scripts or login.
        for name in ["loginUrl","loginCheckJs","injectJs","preloadJs","startHtml","startJs","shouldOverrideUrlLoading"]{
            if let value=source.fields[name],value != .null,value != .string(""){throw SearchFailure.unsupported}
        }
        var rules:[String:String]=[:]
        for name in ["ruleArticles","ruleTitle","ruleDescription","ruleLink","rulePubDate","ruleImage"]{
            if let value=source.fields[name]?.string,!value.isEmpty{
                try OnlineRuleSession.validate(value,list:name=="ruleArticles",permission:grant);rules[name]=value
            }
        }
        if let next=source.fields["ruleNextPage"]?.string,!next.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
            try OnlineRuleSession.validate(next,list:false,permission:grant)
            rules["ruleNextPage"]=next
        }
        if rules["ruleArticles"] != nil, rules["ruleTitle"]==nil{throw SearchFailure.unsupported}
        if rules["ruleArticles"]==nil,!rules.keys.filter({$0 != "ruleNextPage"}).isEmpty{throw SearchFailure.unsupported}
        let chosen:OriginalFeedCategory
        if let category{chosen=category}
        else{guard let first=try OriginalFeedCategory.categories(source).first else{throw SearchFailure.unsupported};chosen=first}
        let endpoint=try StaticRequestRule.compile(chosen.rule,key:"",page:1,baseURL:url)
        guard origin.allows(endpoint.url) else{throw SearchFailure.permission}
        self.source=source;self.rules=rules;self.categoryID=chosen.id.isEmpty ? nil:chosen.id
        permission=grant
        request=try StaticPageRequest.validate(endpoint,source:source,permission:permission)
    }
    public func parse(_ response:SourceResponse)throws->[FeedArticle]{try parsePage(response).articles}
    private func parsePage(_ response:SourceResponse)throws->(articles:[FeedArticle],next:String?){
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let text=try response.text()
        guard text.utf8.count<=512*1024,!text.contains("\0") else{throw SearchFailure.limit}
        let upper=text.uppercased()
        guard !upper.contains("<!DOCTYPE"),!upper.contains("<!ENTITY") else{throw SearchFailure.unsupported}
        var entries:[RawEntry]=[],next:String?
        if let list=rules["ruleArticles"]{
            let engine=ScriptDOMArena()
            let reversed=list.hasPrefix("-")
            let selector=(reversed || list.hasPrefix("+")) ? String(list.dropFirst()):list
            let rawNodes=try engine.values(selector,in:.string(text),baseURL:response.url)
            let nodes=reversed ? Array(rawNodes.reversed()):rawNodes
            guard nodes.count<=200 else{throw SearchFailure.limit}
            for node in nodes{
                try Task.checkCancellation()
                try engine.validateValue(node,maxBytes:128*1024)
                func field(_ key:String)throws->String{
                    guard let rule=rules[key] else{return ""}
                    return try engine.readStrings(rule,in:node,baseURL:response.url).joined(separator:"\n")
                }
                entries.append(RawEntry(title:try field("ruleTitle"),body:try field("ruleDescription"),link:try field("ruleLink"),date:try field("rulePubDate"),image:try field("ruleImage")))
            }
        }else{
            // The HTTP decoder already converted the declared encoding. Remove
            // only the leading XML declaration before reparsing UTF-8.
            var xml=text
            if xml.hasPrefix("\u{FEFF}"){xml.removeFirst()}
            if xml.hasPrefix("<?xml"),let end=xml.range(of:"?>"){xml=String(xml[end.upperBound...])}
            let parser=XMLParser(data:Data(xml.utf8)),delegate=FeedXML(documentURL:response.url)
            parser.shouldResolveExternalEntities=false;parser.shouldProcessNamespaces=true
            parser.delegate=delegate
            guard parser.parse(),!delegate.invalid,delegate.recognized,delegate.validContainer else{throw SearchFailure.invalidResponse}
            entries=delegate.entries
            next=delegate.nextLink
        }
        if let rule=rules["ruleNextPage"]{
            let values=try RuleEngine().strings(rule,in:text).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
            guard values.count<=1 else{throw SearchFailure.invalidResponse}
            next=values.first
        }
        return (try articles(entries,response:response),next)
    }
    private func articles(_ entries:[RawEntry],response:SourceResponse)throws->[FeedArticle]{
        var seen=Set<String>(),result:[FeedArticle]=[]
        func plain(_ raw:String)throws->String{
            if raw.contains("<"),raw.contains(">"){return try PlainChapterText.fromHTML(raw)}
            return PlainChapterText.normalize(raw)
        }
        for item in entries{
            try Task.checkCancellation()
            let title=String(try plain(item.title).prefix(512))
            let body=String(try plain(item.body).prefix(16000))
            let link=URL(string:item.link.trimmingCharacters(in:.whitespacesAndNewlines),relativeTo:response.url)?.absoluteURL.absoluteString
            let safeLink=item.link.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? nil:link.flatMap{FeedArticle.externalURL($0)?.absoluteString}
            guard !title.isEmpty || !body.isEmpty else{continue}
            let identity=item.guid.isEmpty ? (safeLink ?? title+"\n"+body):item.guid
            let id=SHA256.hash(data:Data((source.id+"\n"+identity).utf8)).map{String(format:"%02x",$0)}.joined()
            let image=item.image.trimmingCharacters(in:.whitespacesAndNewlines)
            let imageURL=image.isEmpty ? nil:URL(string:image,relativeTo:response.url)?.absoluteURL.absoluteString
            let article=FeedArticle(id:id,sourceID:source.id,title:title.isEmpty ? "无标题":title,body:body,link:safeLink,dateLabel:String(item.date.prefix(200)),categoryIDs:categoryID.map{[$0]},imageURL:imageURL.flatMap{FeedArticle.externalURL($0)?.absoluteString})
            guard article.valid else{throw SearchFailure.limit}
            if seen.insert(id).inserted{result.append(article)}
        }
        return result
    }
    private func parseDynamic(_ response:SourceResponse,page:Int)async throws->(articles:[FeedArticle],next:String?){
        guard permission.allowScript,permission.origin.allows(response.url),(200..<300).contains(response.status),
              response.data.count<=512*1024,let list=rules["ruleArticles"] else{throw SearchFailure.unsupported}
        let text=try response.text()
        guard text.utf8.count<=512*1024,!text.contains("\0"),!text.uppercased().contains("<!DOCTYPE"),!text.uppercased().contains("<!ENTITY") else{throw SearchFailure.limit}
        let session=OnlineRuleSession(source:source,permission:permission)
        let reverse=list.hasPrefix("-")
        let selected=(reverse || list.hasPrefix("+")) ? String(list.dropFirst()):list
        let rawNodes=try await session.values(selected,in:.string(text),baseURL:response.url,page:page)
        let nodes=reverse ? Array(rawNodes.reversed()):rawNodes
        guard nodes.count<=200 else{throw SearchFailure.limit}
        var entries:[RawEntry]=[]
        for node in nodes{
            try Task.checkCancellation()
            try await session.validateValue(node,maxBytes:128*1024)
            func field(_ key:String)async throws->String{
                guard let rule=rules[key] else{return ""}
                return try await session.strings(rule,in:node,baseURL:response.url,page:page).joined(separator:"\n")
            }
            let title=try await field("ruleTitle"),body=try await field("ruleDescription")
            let link=try await field("ruleLink"),date=try await field("rulePubDate"),image=try await field("ruleImage")
            entries.append(RawEntry(title:title,body:body,link:link,date:date,image:image))
        }
        var next:String?
        if let rule=rules["ruleNextPage"]{
            let values=try await session.strings(rule,in:text,baseURL:response.url,page:page).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
            guard values.count<=1 else{throw SearchFailure.invalidResponse}
            next=values.first
        }
        return (try articles(entries,response:response),next)
    }
    private func canonical(_ url:URL)->URL{
        var parts=URLComponents(url:url,resolvingAgainstBaseURL:false)
        parts?.fragment=nil
        if parts?.port==443{parts?.port=nil}
        return parts?.url ?? url
    }
    /// Confirmed refresh, at most four same-origin pages and 200 unique
    /// articles. A failed page aborts the refresh before the store is changed.
    public func load(using transport:any BookPageTransport)async throws->[FeedArticle]{
        var current=request,visited=Set<String>(),seen=Set<String>(),result:[FeedArticle]=[]
        for page in 1...4{
            try Task.checkCancellation()
            guard permission.allows(current) else{throw SearchFailure.permission}
            let key=RuleRequestAddress.fingerprint(current)
            guard visited.insert(key).inserted else{throw SearchFailure.invalidResponse}
            let response=try await transport.fetchPage(current,source:source,permission:permission)
            try Task.checkCancellation()
            guard permission.allows(current) else{throw SearchFailure.permission}
            let actual=RuleRequestAddress.fingerprint(current,canonicalURL:response.url)
            if actual != key,!visited.insert(actual).inserted{throw SearchFailure.invalidResponse}
            let parsed:(articles:[FeedArticle],next:String?)
            if permission.allowScript,rules["ruleArticles"] != nil{parsed=try await parseDynamic(response,page:page)}else{parsed=try parsePage(response)}
            for article in parsed.articles where seen.insert(article.id).inserted{
                guard result.count<200 else{throw SearchFailure.limit}
                result.append(article)
            }
            guard permission.allows(current) else{throw SearchFailure.permission}
            guard let raw=parsed.next,!raw.isEmpty else{return result}
            guard page<4 else{throw SearchFailure.limit}
            current=try await RuleRequestAddress.preparePagination(raw,base:response.url,source:source,permission:permission,page:page+1)
        }
        throw SearchFailure.limit
    }
}
private struct RawEntry{
    var title="",body="",link="",date="",guid="",image=""
}
private final class FeedXML:NSObject,XMLParserDelegate{
    var recognized=false,invalid=false
    var validContainer=false
    var nextLink:String?
    var entries:[RawEntry]=[]
    private var stack:[String]=[]
    private var bases: [URL?]
    init(documentURL:URL) {
        bases = [documentURL]
        super.init()
    }
    // xml:base applies to descendants, including relative Atom links and
    // enclosure URLs. An unsafe base cannot turn into the feed URL by fallback.
    private func resolve(_ value:String) -> String? {
        let raw = value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !raw.isEmpty, raw.utf8.count <= 8192,
              let url = URL(string:raw,relativeTo:bases.last ?? nil)?.absoluteURL else { return nil }
        return FeedArticle.externalURL(url.absoluteString)?.absoluteString
    }
    private var count=0
    private var entry:RawEntry?
    private var depth=0
    private var field:String?
    private var value=""
    private var hidden=0
    private var preferredBody=false
    func parser(_ parser:XMLParser,didStartElement elementName:String,namespaceURI:String?,qualifiedName:String?,attributes attrs:[String:String]){
        count+=1
        guard count<=30000,stack.count<64 else{invalid=true;parser.abortParsing();return}
        let name=elementName.lowercased()
        if let raw = attrs["xml:base"], !raw.isEmpty {
            let resolved = resolve(raw).flatMap { URL(string:$0) }
            bases.append(resolved)
        } else {
            let parent = bases.last ?? nil
            bases.append(parent)
        }
        stack.append(name)
        if stack.count==1{
            recognized=(name=="rss" || name=="feed");validContainer=name=="feed"
            if !recognized{invalid=true;parser.abortParsing()}
        }
        if stack==["rss","channel"]{validContainer=true}
        if (stack==["feed","link"] || stack==["rss","channel","link"]),attrs["rel"]=="next",let href=attrs["href"]{
            guard let target = resolve(href), nextLink == nil || nextLink == target else {
                invalid=true;parser.abortParsing();return
            }
            nextLink=target
        }
        if entry==nil,(stack==["rss","channel","item"] || stack==["feed","entry"]){
            entry=RawEntry();depth=stack.count;preferredBody=false;return
        }
        guard entry != nil else{return}
        if hidden>0{hidden+=1;return}
        if ["script","style","iframe","object"].contains(name){hidden=1;return}
        if stack.count==depth+1{
            if ["thumbnail","content","enclosure"].contains(name),let url=attrs["url"],entry?.image.isEmpty==true,(name=="thumbnail" || attrs["type"]?.hasPrefix("image/")==true || attrs["medium"]=="image"){entry?.image=resolve(url) ?? ""}
            if name=="link",let href=attrs["href"]{
                if (attrs["rel"] ?? "alternate")=="alternate",entry?.link.isEmpty==true{entry?.link=resolve(href) ?? ""}
                return
            }
            if ["title","description","summary","content","encoded","link","guid","id","pubdate","published","updated"].contains(name){field=name;value=""}
        }else if field != nil,["p","div","br","li"].contains(name){value+="\n"}
    }
    func parser(_ parser:XMLParser,foundCharacters string:String){
        if field != nil,hidden==0{
            value+=string
            if value.utf8.count>256*1024{invalid=true;parser.abortParsing()}
        }
    }
    func parser(_ parser:XMLParser,foundCDATA CDATABlock:Data){
        if let string=String(data:CDATABlock,encoding:.utf8){self.parser(parser,foundCharacters:string)}
        else{invalid=true;parser.abortParsing()}
    }
    func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?){
        defer{if !stack.isEmpty{stack.removeLast();bases.removeLast()}}
        if hidden>0{hidden-=1;return}
        if entry != nil,stack.count==depth+1,field==elementName.lowercased(){
            let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
            switch field{
            case "title":entry?.title=text
            case "content","encoded":if !text.isEmpty{entry?.body=text;preferredBody=true}
            case "description","summary":if !preferredBody{entry?.body=text}
            case "link":if entry?.link.isEmpty==true{entry?.link=resolve(text) ?? ""}
            case "guid","id":entry?.guid=text
            case "pubdate","published":entry?.date=text
            case "updated":if entry?.date.isEmpty==true{entry?.date=text}
            default:break
            }
            field=nil;value=""
        }
        if stack.count==depth,let item=entry{
            entries.append(item);entry=nil;field=nil
            if entries.count>200{invalid=true;parser.abortParsing()}
        }
    }
}
