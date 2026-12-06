// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import Kanna

/// A bounded read-only DOM arena for one invocation or a single response scope. Every registered
/// node retains its original HTMLDocument. No file, URL or class loading.
public final class ScriptDOMArena:@unchecked Sendable{
    private struct Entry{
        let document:any Kanna.HTMLDocument
        let node:(any Kanna.XMLElement)?
        let baseURL:URL?
    }
    private let lock=NSLock()
    private var entries:[String:Entry]=[:]
    private var calls=0
    private var documents=0
    private var inputBytes=0
    private var lastHTML:String?
    private var lastRoot:Entry?
    private var lastResponseBase:URL?
    public init(){}
    public static func token(_ value:JSONValue)->String?{
        guard case .object(let fields)=value,fields.count==1 else{return nil}
        return fields["__readerDOM"]?.string
    }
    public func materialize(_ value:JSONValue)throws->String{
        lock.lock();defer{lock.unlock()}
        if let id=Self.token(value){return root(try entry(.string(id))).toHTML ?? ""}
        if let string=value.string{return string}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        return String(decoding:try encoder.encode(value),as:UTF8.self)
    }
    public func values(_ rule:String,in input:JSONValue,baseURL:URL?=nil)throws->[JSONValue]{
        if let nodes=try selectRule(rule,in:input,baseURL:baseURL){return nodes}
        return try RuleEngine().elements(rule,in:materialize(input)).map{.string($0)}
    }
    public func readStrings(_ rule:String,in input:JSONValue,baseURL:URL?=nil,resolveURLs:Bool=false)throws->[String]{
        if let values=try strings(rule,in:input,baseURL:baseURL,resolveURLs:resolveURLs){return values}
        return try RuleEngine().strings(rule,in:materialize(input),baseURL:baseURL,resolveURLs:resolveURLs)
    }
    public func validateValue(_ input:JSONValue,maxBytes:Int)throws{
        if let id=Self.token(input){
            lock.lock();defer{lock.unlock()}
            // Validate the actual live fragment limit, not just the tiny token.
            guard (root(try entry(.string(id))).toHTML ?? "").utf8.count<=maxBytes else{throw RuleError.limitExceeded}
        }else{
            guard try materialize(input).utf8.count<=maxBytes else{throw RuleError.limitExceeded}
        }
    }
    private func scopedRoot(_ html:String,baseURL:URL?)throws->Entry{
        if lastHTML==html,let root=lastRoot,lastResponseBase==baseURL{return root}
        let value=try create(html,baseURL:baseURL)
        lastHTML=html;lastRoot=value;lastResponseBase=baseURL
        return value
    }
    private func step()throws{
        calls+=1
        guard calls<=12000 else{throw RuleError.limitExceeded}
    }
    private func register(_ entry:Entry)throws->JSONValue{
        guard entries.count<4096 else{throw RuleError.limitExceeded}
        let key=UUID().uuidString
        entries[key]=entry
        return .object(["__readerDOM":.string(key)])
    }
    private func entry(_ token:JSONValue)throws->Entry{
        guard let id=token.string,let value=entries[id] else{throw RuleError.unsupported("DOM_STALE_HANDLE")}
        return value
    }
    private func create(_ html:String,baseURL:URL?)throws->Entry{
        guard documents<16,html.utf8.count<=512*1024,inputBytes+html.utf8.count<=2*1024*1024,
              !html.contains("\0"),!html.uppercased().contains("<!ENTITY") else{throw RuleError.limitExceeded}
        let document=try Kanna.HTML(html:html.isEmpty ? "<html><head></head><body></body></html>":html,encoding:.utf8,
            option:.htmlParseUseLibxml([.RECOVER,.NONET,.NOERROR,.NOWARNING]))
        inputBytes+=html.utf8.count;documents+=1
        var effectiveBase=baseURL
        // HTML base affects URL resolution, not the network authorization origin.
        for node in document.xpath("//base[@href]"){
            guard let raw=node["href"],!raw.isEmpty,let url=URL(string:raw,relativeTo:baseURL)?.absoluteURL,
                  ["http","https"].contains(url.scheme?.lowercased() ?? ""),url.host != nil,url.user==nil,url.password==nil else{continue}
            effectiveBase=url;break
        }
        return Entry(document:document,node:nil,baseURL:effectiveBase)
    }
    private func child(_ parent:Entry,_ node:any Kanna.XMLElement)->Entry{
        Entry(document:parent.document,node:node,baseURL:parent.baseURL)
    }
    private func root(_ value:Entry)->(any Kanna.SearchableNode){
        if let node=value.node{return node}
        return value.document
    }
    private func xpath(_ value:Entry,_ expression:String)->[any Kanna.XMLElement]{
        Array(root(value).xpath(expression))
    }
    private func select(_ value:Entry,_ selector:String)throws->[any Kanna.XMLElement]{
        guard !selector.isEmpty,selector.utf8.count<=256 else{throw RuleError.limitExceeded}
        let parts=try RuleSyntax.split(selector,tokens:[","]).parts
        guard (1...8).contains(parts.count) else{throw RuleError.limitExceeded}
        let paths=try parts.map{try BoundedCSSAttributePath.compile($0.trimmingCharacters(in:.whitespacesAndNewlines),relative:value.node != nil,requireAttribute:false,includeSelf:true,advanced:true)}
        let nodes=xpath(value,paths.joined(separator:" | "))
        guard nodes.count<=1000 else{throw RuleError.limitExceeded}
        return nodes
    }
    private func list(_ parent:Entry,_ nodes:[any Kanna.XMLElement])throws->JSONValue{
        guard nodes.count<=1000 else{throw RuleError.limitExceeded}
        return .array(try nodes.map{try register(child(parent,$0))})
    }
    private func optional(_ parent:Entry,_ node:(any Kanna.XMLElement)?)throws->JSONValue{
        guard let node else{return .null}
        return try register(child(parent,node))
    }
    private func normalize(_ value:String)->String{
        value.split(whereSeparator:\.isWhitespace).joined(separator:" ")
    }
    private func text(_ value:Entry,own:Bool=false)throws->String{
        let blocks:Set<String>=["address","article","aside","blockquote","br","dd","div","dl","dt","fieldset","figcaption","figure","footer","form","h1","h2","h3","h4","h5","h6","header","hr","li","main","nav","ol","p","pre","section","table","tbody","td","th","tr","ul"]
        var result="",visited=0
        func visit(_ node:any Kanna.XMLElement,depth:Int)throws{
            visited+=1
            guard depth<=128,visited<=20000,result.utf8.count<=512*1024 else{throw RuleError.limitExceeded}
            let tag=node.tagName?.lowercased() ?? ""
            if tag=="text" || tag=="cdata"{result+=node.text ?? "";return}
            if ["comment","script","style"].contains(tag){return}
            if blocks.contains(tag){result+=" "}
            if tag != "br"{for child in node.xpath("./node()"){try visit(child,depth:depth+1)}}
            if blocks.contains(tag){result+=" "}
        }
        if own{
            for node in xpath(value,"./node()"){
                let tag=node.tagName?.lowercased() ?? ""
                if tag=="text" || tag=="cdata"{
                    let segment=node.text ?? ""
                    if !segment.isEmpty{result+=segment}
                }else if tag=="br"{result+=" "}
            }
        }else if let node=value.node{try visit(node,depth:0)}
        else{for node in xpath(value,"/*"){try visit(node,depth:0)}}
        guard result.utf8.count<=512*1024 else{throw RuleError.limitExceeded}
        return normalize(result)
    }
    private func attribute(_ value:Entry,_ key:String)throws->String{
        let raw=key.hasPrefix("abs:") ? String(key.dropFirst(4)):key
        guard raw.range(of:#"^[A-Za-z_][A-Za-z0-9_:-]{0,127}$"#,options:.regularExpression) != nil else{throw RuleError.unsupported("DOM_ATTR")}
        let text=value.node?[raw.lowercased()] ?? ""
        if key.hasPrefix("abs:"){
            guard !text.isEmpty,let url=URL(string:text,relativeTo:value.baseURL)?.absoluteURL,
                  ["http","https"].contains(url.scheme?.lowercased() ?? ""),url.host != nil,url.user==nil,url.password==nil else{return ""}
            return url.absoluteString
        }
        return text
    }
    private func output(_ value:Entry,_ field:String)throws->String{
        switch field{
        case "text":return try text(value)
        case "ownText":return try text(value,own:true)
        case "html":return root(value).innerHTML ?? ""
        case "outerHtml","all":return root(value).toHTML ?? ""
        default:return try attribute(value,field)
        }
    }
    private func scope(_ input:JSONValue,baseURL:URL?)throws->Entry?{
        if let id=Self.token(input){return try entry(.string(id))}
        guard let html=input.string,html.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("<"),
              !html.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("<?xml") else{return nil}
        return try scopedRoot(html,baseURL:baseURL)
    }
    private func ruleMode(_ raw:String)->(String,String){
        for (prefix,mode) in [("@css:","css"),("@xpath:","xpath"),("@json:","json"),("@regex:","regex")] where raw.lowercased().hasPrefix(prefix){
            return (mode,String(raw.dropFirst(prefix.count)))
        }
        if raw.hasPrefix("//") || raw.hasPrefix("./"){return ("xpath",raw)}
        if raw.hasPrefix("$") || raw.contains("{$"){return ("json",raw)}
        if raw.hasPrefix(":"){return ("regex",String(raw.dropFirst()))}
        return ("css",raw)
    }
    private func cssNodes(_ value:Entry,_ rule:String)throws->[any Kanna.XMLElement]{
        let parts=try RuleSyntax.split(rule,tokens:["@"]).parts
        guard !parts.isEmpty,parts.count<=8 else{throw RuleError.limitExceeded}
        var nodes:[any Kanna.XMLElement]=[]
        for (index,part) in parts.enumerated(){
            try Task.checkCancellation()
            let stage=try OriginalLegacySelector.parse(part)
            if index==0{
                if stage.children{
                    let start=value.node ?? value.document.body
                    if let start{nodes=stage.apply(Array(start.xpath("./*")))}
                }else{nodes=stage.apply(try select(value,stage.selector))}
            }else{
                var next:[any Kanna.XMLElement]=[]
                for node in nodes{
                    let values=stage.children ? Array(node.xpath("./*")):try select(child(value,node),stage.selector)
                    next.append(contentsOf:stage.apply(values))
                    guard next.count<=1000 else{throw RuleError.limitExceeded}
                }
                nodes=next
            }
        }
        return nodes
    }
    private func combine<T>(_ lists:[[T]],separator:String?)->[T]{
        if separator=="%%",let first=lists.first{
            return first.indices.flatMap{index in lists.compactMap{list in list.indices.contains(index) ? list[index]:nil}}
        }
        return lists.flatMap{$0}
    }
    /// Returns nil only for an input/mode that is not an HTML node rule.
    /// Once a live node is present, an unsupported rule throws instead of
    /// silently serializing and reparsing the fragment.
    public func selectRule(_ raw:String,in input:JSONValue,baseURL:URL?=nil)throws->[JSONValue]?{
        lock.lock();defer{lock.unlock()}
        let (mode,rule)=ruleMode(raw)
        guard mode=="css" || mode=="xpath" else{
            if Self.token(input) != nil{throw RuleError.unsupported("DOM_MODE:"+mode)}
            return nil
        }
        if mode=="xpath",let html=input.string,html.uppercased().contains("<!DOCTYPE"){throw RuleError.unsupported("XML DTD")}
        guard let value=try scope(input,baseURL:baseURL) else{return nil}
        try step()
        try BoundedOnlineSelector.validate(raw,list:true)
        let split=try RuleSyntax.split(rule,tokens:["&&","||","%%"])
        var lists:[[any Kanna.XMLElement]]=[]
        for branch in split.parts{
            let nodes:[any Kanna.XMLElement]
            let (branchMode,body)=ruleMode(branch)
            if mode=="xpath"{
                let raw=branchMode=="xpath" ? body:branch
                let expression=value.node != nil && raw.hasPrefix("//") ? "."+raw:raw
                nodes=xpath(value,expression)
            }else{nodes=try cssNodes(value,body)}
            if !nodes.isEmpty{lists.append(nodes);if split.separator=="||"{break}}
        }
        let nodes=combine(lists,separator:split.separator)
        guard nodes.count<=1000 else{throw RuleError.limitExceeded}
        return try nodes.map{try register(child(value,$0))}
    }
    private func fieldValues(_ value:Entry,_ rule:String)throws->[String]{
        let (mode,body)=ruleMode(rule)
        if mode=="xpath"{
            let expression=value.node != nil && body.hasPrefix("//") ? "."+body:body
            switch root(value).xpath(expression){
            case .String(let text):return [text]
            case .Bool(let flag):return [String(flag)]
            case .Number(let number):return [String(number)]
            case .NodeSet(let nodes):return nodes.compactMap{$0.text}
            case .none:return []
            }
        }
        guard mode=="css" else{throw RuleError.unsupported("DOM_MODE:"+mode)}
        let parts=try RuleSyntax.split(body,tokens:["@"]).parts
        guard let field=parts.last,!field.isEmpty else{throw RuleError.malformed("DOM_FIELD")}
        let fields=["text","html","outerHtml","all","ownText","textNodes"]
        let nodes:[Entry]
        if parts.count==1,fields.contains(field){
            if value.node != nil{nodes=[value]}
            else{nodes=value.document.body.map{[child(value,$0)]} ?? []}
        }else{
            guard parts.count>=2 else{throw RuleError.unsupported("DOM_FIELD")}
            nodes=try cssNodes(value,parts.dropLast().joined(separator:"@")).map{child(value,$0)}
        }
        if field=="all"{return [nodes.compactMap{root($0).toHTML}.joined(separator:"\n")]}
        var result:[String]=[]
        for node in nodes{
            if field=="textNodes"{
                let items=xpath(node,"text()").compactMap{$0.text?.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
                if !items.isEmpty{result.append(items.joined(separator:"\n"))}
            }else if fields.contains(field){result.append(try output(node,field))}
            else if let raw=node.node?[field]{result.append(raw)}
        }
        if OriginalLegacySelector.needsLegacy(body){
            var seen=Set<String>()
            result=result.filter{!$0.isEmpty && (fields.contains(field) || seen.insert($0).inserted)}
        }
        return result
    }
    private func readRule(_ value:Entry,_ raw:String,resolveURLs:Bool,baseURL:URL?)throws->[String]{
        try BoundedOnlineSelector.validate(raw,list:false)
        let firstOnly=raw.hasSuffix("###")
        let expression=firstOnly ? String(raw.dropLast(3)):raw
        let replacement=try RuleSyntax.split(expression,tokens:["##"]).parts
        guard (1...3).contains(replacement.count) else{throw RuleError.malformed("DOM_REPLACEMENT")}
        let split=try RuleSyntax.split(replacement[0],tokens:["&&","||","%%"])
        let inherited=ruleMode(replacement[0]).0
        var lists:[[String]]=[]
        for branch in split.parts{
            let rule=branch.lowercased().hasPrefix("@css:") || branch.lowercased().hasPrefix("@xpath:") || inherited != "xpath" ? branch:"@xpath:"+branch
            let values=branch.isEmpty ? [root(value).toHTML ?? ""]:try fieldValues(value,rule)
            if !values.isEmpty{lists.append(values);if split.separator=="||"{break}}
        }
        var values=combine(lists,separator:split.separator)
        if replacement.count>1{
            let rx=try NSRegularExpression(pattern:replacement[1])
            let template=replacement.count==3 ? replacement[2]:""
            values=values.map{raw in
                let range=NSRange(raw.startIndex...,in:raw)
                if firstOnly{
                    guard let match=rx.firstMatch(in:raw,range:range) else{return ""}
                    return rx.replacementString(for:match,in:raw,offset:0,template:template)
                }
                return rx.stringByReplacingMatches(in:raw,range:range,withTemplate:template)
            }
        }
        if resolveURLs{
            var seen=Set<String>()
            values=values.compactMap{raw in
                let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !text.isEmpty,let url=URL(string:text,relativeTo:value.baseURL ?? baseURL)?.absoluteURL,
                      ["http","https"].contains(url.scheme?.lowercased() ?? ""),url.host != nil,url.user==nil,url.password==nil,seen.insert(url.absoluteString).inserted else{return nil}
                return url.absoluteString
            }
        }
        guard values.count<=5000,values.reduce(0,{$0+$1.utf8.count})<=512*1024 else{throw RuleError.limitExceeded}
        return values
    }
    public func strings(_ rule:String,in input:JSONValue,baseURL:URL?=nil,resolveURLs:Bool=false)throws->[String]?{
        lock.lock();defer{lock.unlock()}
        // For untyped raw text, preserve the old evaluator's semantics. The
        // live-node path must stay within this arena.
        guard let id=Self.token(input) else{return nil}
        try step()
        return try readRule(entry(.string(id)),rule,resolveURLs:resolveURLs,baseURL:baseURL)
    }
    public func invoke(_ name:String,args:[JSONValue],defaultHTML:String?,defaultBase:URL?)throws->JSONValue{
        lock.lock();defer{lock.unlock()}
        try step()
        switch name{
        case "__domParse":
            guard (1...2).contains(args.count),let html=args[0].string else{throw RuleError.unsupported("Jsoup.parse")}
            var base=defaultBase
            if args.count==2{
                guard let raw=args[1].string else{throw RuleError.unsupported("Jsoup.parse baseUri")}
                if raw.isEmpty{base=nil}
                else{
                    guard let url=URL(string:raw),["http","https"].contains(url.scheme?.lowercased() ?? ""),url.host != nil,url.user==nil,url.password==nil else{throw RuleError.unsupported("Jsoup.parse baseUri")}
                    base=url
                }
            }
            return try register(create(html,baseURL:base))
        case "__domSelectRule":
            guard args.count==2,let rule=args[0].string,case .bool(let single)=args[1],let html=defaultHTML else{throw RuleError.unsupported("DOM_RULE")}
            let value=try scopedRoot(html,baseURL:defaultBase)
            let nodes=try select(value,rule)
            return single ? try optional(value,nodes.first):try list(value,nodes)
        case "__domReadRule":
            guard args.count==4,let raw=args[1].string,case .bool(let single)=args[2],case .bool(let resolve)=args[3] else{throw RuleError.unsupported("DOM_RULE")}
            let value=try entry(args[0])
            let result=try readRule(value,raw,resolveURLs:resolve,baseURL:defaultBase)
            return single ? .string(resolve ? (result.first ?? ""):result.joined(separator:"\n")):.array(result.map{.string($0)})
        case "__domInvoke":
            guard (2...3).contains(args.count),let method=args[1].string else{throw RuleError.unsupported("DOM_METHOD")}
            let value=try entry(args[0])
            if ["select","selectFirst","attr","absUrl","hasAttr"].contains(method){
                guard args.count==3,let raw=args[2].string else{throw RuleError.unsupported("DOM_METHOD:"+method)}
                switch method{
                case "select","selectFirst":
                    let nodes=try select(value,raw)
                    return method=="select" ? try list(value,nodes):try optional(value,nodes.first)
                case "attr":return .string(try attribute(value,raw))
                case "absUrl":return .string(try attribute(value,"abs:"+raw))
                default:
                    _=try attribute(value,raw)
                    return .bool(value.node?[raw.lowercased()] != nil)
                }
            }
            guard args.count==2 else{throw RuleError.unsupported("DOM_METHOD:"+method)}
            switch method{
            case "text":return .string(try text(value))
            case "ownText":return .string(try text(value,own:true))
            case "html":return .string(root(value).innerHTML ?? "")
            case "outerHtml","toString":return .string(root(value).toHTML ?? "")
            case "tagName":return .string(value.node?.tagName ?? "#root")
            case "id":return .string(value.node?["id"] ?? "")
            case "className":return .string(value.node?["class"] ?? "")
            case "children":return try list(value,xpath(value,value.node==nil ? "/*":"./*"))
            case "parent":return try optional(value,xpath(value,"parent::*").first)
            case "nextElementSibling":return try optional(value,xpath(value,"following-sibling::*[1]").first)
            case "previousElementSibling":return try optional(value,xpath(value,"preceding-sibling::*[1]").first)
            case "body":return try optional(value,value.document.body)
            case "head":return try optional(value,value.document.head)
            case "title":return .string(value.document.title ?? "")
            default:throw RuleError.unsupported("DOM_METHOD:"+method)
            }
        default:throw RuleError.unsupported("DOM_METHOD:"+name)
        }
    }
}
