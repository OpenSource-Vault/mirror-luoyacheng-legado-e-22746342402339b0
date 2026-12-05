// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import Kanna

/// A bounded read-only DOM arena for ONE script invocation. Every registered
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
    public init(){}
    private func step()throws{
        calls+=1
        guard calls<=4096 else{throw RuleError.limitExceeded}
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
        return Entry(document:document,node:nil,baseURL:baseURL)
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
        let paths=try parts.map{try BoundedCSSAttributePath.compile($0.trimmingCharacters(in:.whitespacesAndNewlines),relative:value.node != nil,requireAttribute:false,includeSelf:true)}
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
                if tag=="text" || tag=="cdata"{result+=node.text ?? ""}
                else if tag=="br"{result+=" "}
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
            let value=try create(html,baseURL:defaultBase)
            let nodes=try select(value,rule)
            return single ? try optional(value,nodes.first):try list(value,nodes)
        case "__domReadRule":
            guard args.count==4,let raw=args[1].string,case .bool(let single)=args[2],case .bool(let resolve)=args[3] else{throw RuleError.unsupported("DOM_RULE")}
            let value=try entry(args[0])
            let rule=raw.lowercased().hasPrefix("@css:") ? String(raw.dropFirst(5)):raw
            let parts=try RuleSyntax.split(rule,tokens:["@"]).parts
            let values:[String]
            if parts.count==1,["text","html","ownText","outerHtml","all"].contains(rule){values=[try output(value,rule)]}
            else{
                guard parts.count==2,let selector=parts.first,let field=parts.last else{throw RuleError.unsupported("DOM_RULE")}
                values=try select(value,selector).map{try output(child(value,$0),field)}
            }
            let result:[String]
            if resolve{
                var seen=Set<String>()
                result=values.compactMap{raw in
                    guard let url=URL(string:raw,relativeTo:value.baseURL)?.absoluteURL,
                          ["http","https"].contains(url.scheme?.lowercased() ?? ""),url.host != nil,url.user==nil,url.password==nil,seen.insert(url.absoluteString).inserted else{return nil}
                    return url.absoluteString
                }
            }else{result=values}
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
