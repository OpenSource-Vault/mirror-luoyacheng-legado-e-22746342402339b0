// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import ScriptContextCore
import JavaScriptRuntime
import RuleEngine

/// Pure inline AnalyzeUrl expressions. Network and persisted variables are
/// deliberately unavailable in this first implementation.
enum InlineRequestExpression {
    private struct Part {
        let text:String
        let expression:Bool
    }
    private static func split(_ raw:String)throws->[Part]{
        let chars=Array(raw)
        var i=0,start=0,parts:[Part]=[]
        while i+1<chars.count{
            guard chars[i]=="{",chars[i+1]=="{" else{i+=1;continue}
            if start<i{parts.append(Part(text:String(chars[start..<i]),expression:false))}
            i+=2
            let begin=i
            var quote:Character?,escaped=false,stack:[Character]=[]
            while i<chars.count{
                let c=chars[i]
                if let q=quote{
                    if escaped{escaped=false}
                    else if c=="\\"{escaped=true}
                    else if c==q{quote=nil}
                }else if c=="\"" || c=="'"{quote=c}
                else if c=="/"{
                    // Handle comments; division and regex literal disambiguation
                    // remain deliberately outside this bounded scanner.
                    if i+1<chars.count,chars[i+1]=="*"{
                        i+=2
                        while i+1<chars.count && !(chars[i]=="*" && chars[i+1]=="/"){i+=1}
                        guard i+1<chars.count else{throw SearchFailure.unsupported}
                        i+=2;continue
                    }
                    if i+1<chars.count,chars[i+1]=="/"{
                        i+=2
                        while i<chars.count && chars[i] != "\n" && chars[i] != "\r"{i+=1}
                        continue
                    }
                    throw SearchFailure.unsupported
                }else if c=="`"{
                    // A non-interpolated template literal has ordinary quoted
                    // boundaries. Nested interpolation requires a full lexer.
                    var j=i+1,closed=false
                    while j<chars.count{
                        if chars[j]=="\\"{j+=2;continue}
                        if chars[j]=="$" && j+1<chars.count && chars[j+1]=="{"{throw SearchFailure.unsupported}
                        if chars[j]=="`"{closed=true;break}
                        j+=1
                    }
                    guard closed else{throw SearchFailure.unsupported}
                    i=j
                }
                else if stack.isEmpty && c=="}" && i+1<chars.count && chars[i+1]=="}"{break}
                else if c=="(" || c=="[" || c=="{"{
                    stack.append(c=="(" ? ")":c=="[" ? "]":"}")
                    guard stack.count<=32 else{throw SearchFailure.limit}
                }else if c==")" || c=="]" || c=="}"{
                    guard stack.last==c else{throw SearchFailure.unsupported}
                    stack.removeLast()
                }
                i+=1
            }
            guard i+1<chars.count,quote==nil,stack.isEmpty else{throw SearchFailure.unsupported}
            let expr=String(chars[begin..<i]).trimmingCharacters(in:.whitespacesAndNewlines)
            guard !expr.isEmpty,expr.utf8.count<=4096,parts.count<64 else{throw SearchFailure.limit}
            parts.append(Part(text:expr,expression:true))
            i+=2;start=i
        }
        if start<chars.count{parts.append(Part(text:String(chars[start...]),expression:false))}
        return parts
    }
    static func requiresScript(_ raw:String)->Bool{
        let lower=raw.lowercased()
        if lower.contains("<js>") || lower.hasPrefix("@js:"){return true}
        if let parts=try? split(raw),parts.contains(where:{$0.expression && $0.text != "key" && $0.text != "page"}){return true}
        if let marker=raw.range(of:#",\s*\{"#,options:.regularExpression),
           let fields=try? RequestOptions.decode("{"+raw[marker.upperBound...]){return fields["js"] != nil}
        return false
    }
    /// Explicit URL script segments are not selector rules. Literal segments
    /// substitute @result as in AnalyzeUrl, then the inline stage runs.
    static func mixed(_ raw:String,source:SourceDocument,permission:SearchPermission,key:String,page:Int,base:URL)async throws->String{
        guard raw.utf8.count<=8192,permission.allowScript,source.enabled,source.id==permission.sourceID,
              permission.allows(SourceRequest(url:base)) else{throw SearchFailure.permission}
        let runtime=ScriptRuntime(sharedScope:true)
        var rest=raw,result=raw,count=0
        let library=try InlineSourceLibrary.resolve(source,allowMain:true)
        while let open=rest.range(of:"<js>",options:.caseInsensitive){
            count+=1
            guard count<=8 else{throw SearchFailure.limit}
            let prefix=String(rest[..<open.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)
            if !prefix.isEmpty{result=prefix.replacingOccurrences(of:"@result",with:result)}
            let tail=rest[open.upperBound...]
            guard let close=tail.range(of:"</js>",options:.caseInsensitive) else{throw SearchFailure.unsupported}
            let script=String(tail[..<close.lowerBound])
            guard !script.isEmpty,!script.lowercased().contains("<js>") else{throw SearchFailure.unsupported}
            let context=SourceScriptContext(result:.string(result),key:key,page:page,source:source.fields,baseURL:base)
            let value=try await runtime.evaluate(script,bindings:context.bindings,library:library)
            guard let text=value.string,text.utf8.count<=8192,!text.contains("\0") else{throw SearchFailure.invalidResponse}
            try Task.checkCancellation()
            guard permission.allows(SourceRequest(url:base)) else{throw SearchFailure.permission}
            result=text
            rest=String(tail[close.upperBound...])
        }
        let suffix=rest.trimmingCharacters(in:.whitespacesAndNewlines)
        if !suffix.isEmpty{result=suffix.replacingOccurrences(of:"@result",with:result)}
        return result
    }
    /// option.js is evaluated on the resolved URL, after template/page
    /// processing. All original options are retained and validated again.
    static func request(_ raw:String,source:SourceDocument,permission:SearchPermission,key:String,page:Int,base:URL,book:[String:JSONValue]?=nil,chapter:[String:JSONValue]?=nil,session:SourceScriptSession?=nil)async throws->SourceRequest{
        let expanded=try await expand(raw,source:source,permission:permission,key:key,page:page,base:base,book:book,chapter:chapter,session:session)
        guard let marker=expanded.range(of:#",\s*\{"#,options:.regularExpression) else{
            return try StaticPageRequest.validate(StaticRequestRule.compile(expanded,key:key,page:page,baseURL:base),source:source,permission:permission)
        }
        var options=try RequestOptions.decode("{" + expanded[marker.upperBound...])
        guard let script=options.removeValue(forKey:"js") else{
            return try StaticPageRequest.validate(StaticRequestRule.compile(expanded,key:key,page:page,baseURL:base),source:source,permission:permission)
        }
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        let suffix=","+String(decoding:try encoder.encode(options),as:UTF8.self)
        let initial=try StaticPageRequest.validate(StaticRequestRule.compile(String(expanded[..<marker.lowerBound])+suffix,key:key,page:page,baseURL:base),source:source,permission:permission)
        if script == .null{return initial}
        guard permission.allowScript,let code=script.string,!code.isEmpty,code.utf8.count<=4096 else{throw SearchFailure.permission}
        let context=SourceScriptContext(result:.string(initial.url.absoluteString),key:key,page:page,book:book,chapter:chapter,source:source.fields,baseURL:base,url:initial.url.absoluteString)
        let library=try InlineSourceLibrary.resolve(source,allowMain:true)
        let result:JSONValue
        if let session{
            result=try await session.evaluate(code,context:context,library:library,commitCheck:{permission.allows(initial)})
        }else{
            result=try await ScriptRuntime().evaluate(code,bindings:context.bindings,library:library)
        }
        try Task.checkCancellation()
        guard permission.allows(initial) else{throw SearchFailure.permission}
        if result == .null{return initial}
        guard let text=result.string,!text.isEmpty,text.utf8.count<=8192,
              !text.contains(",{"),!text.contains("{{"),!text.contains("}}"),
              let url=URL(string:text,relativeTo:initial.url)?.absoluteURL else{throw SearchFailure.invalidResponse}
        var request=SourceRequest(url:url,method:initial.method,headers:initial.headers,body:initial.body,charset:initial.charset,retry:initial.retry)
        request=try StaticPageRequest.validate(request,source:source,permission:permission)
        return request
    }
    static func expand(_ raw:String,source:SourceDocument,permission:SearchPermission,key:String,page:Int,base:URL,book:[String:JSONValue]?=nil,chapter:[String:JSONValue]?=nil,session:SourceScriptSession?=nil)async throws->String{
        guard raw.utf8.count<=8192,source.id==permission.sourceID,source.enabled,permission.origin.allows(base) else{throw SearchFailure.permission}
        let parts=try split(raw)
        if !parts.contains(where:{$0.expression && $0.text != "key" && $0.text != "page"}){return raw}
        guard permission.allowScript else{throw SearchFailure.permission}
        let runtime=ScriptRuntime(sharedScope:true)
        let library=try InlineSourceLibrary.resolve(source,allowMain:true)
        let context=SourceScriptContext(result:.string(raw),key:key,page:page,book:book,chapter:chapter,source:source.fields,baseURL:base)
        let started=DispatchTime.now().uptimeNanoseconds
        var result=""
        for part in parts{
            try Task.checkCancellation()
            guard permission.allows(SourceRequest(url:base)),DispatchTime.now().uptimeNanoseconds-started<10_000_000_000 else{throw SearchFailure.permission}
            if !part.expression{result+=part.text}
            else if part.text=="key" || part.text=="page"{result+="{{"+part.text+"}}"}
            else{
                let value:JSONValue
                if let session{
                    value=try await session.evaluate(part.text,context:context,library:library,commitCheck:{permission.allows(SourceRequest(url:base))})
                }else{
                    value=try await runtime.evaluate(part.text,bindings:context.bindings,library:library)
                }
                switch value{
                case .null:break
                case .string(let text):result+=text
                case .integer(let n):result+=String(n)
                case .bool(let b):result+=b ? "true":"false"
                default:result+=String(decoding:try JSONEncoder().encode(value),as:UTF8.self)
                }
            }
            guard result.utf8.count<=8192,!result.contains("\0") else{throw SearchFailure.limit}
        }
        guard permission.allows(SourceRequest(url:base)) else{throw SearchFailure.permission}
        return result
    }
}
