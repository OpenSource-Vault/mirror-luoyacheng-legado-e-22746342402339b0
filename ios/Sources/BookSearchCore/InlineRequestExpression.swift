// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import ScriptContextCore
import JavaScriptRuntime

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
                else if c=="/" || c=="`"{throw SearchFailure.unsupported}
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
    static func expand(_ raw:String,source:SourceDocument,permission:SearchPermission,key:String,page:Int,base:URL)async throws->String{
        guard raw.utf8.count<=8192,source.id==permission.sourceID,source.enabled,permission.origin.allows(base) else{throw SearchFailure.permission}
        let parts=try split(raw)
        if !parts.contains(where:{$0.expression && $0.text != "key" && $0.text != "page"}){return raw}
        guard permission.allowScript else{throw SearchFailure.permission}
        let runtime=ScriptRuntime(sharedScope:true)
        let context=SourceScriptContext(result:.string(raw),key:key,page:page,source:source.fields,baseURL:base)
        let started=DispatchTime.now().uptimeNanoseconds
        var result=""
        for part in parts{
            try Task.checkCancellation()
            guard permission.allows(SourceRequest(url:base)),DispatchTime.now().uptimeNanoseconds-started<10_000_000_000 else{throw SearchFailure.permission}
            if !part.expression{result+=part.text}
            else if part.text=="key" || part.text=="page"{result+="{{"+part.text+"}}"}
            else{
                let value=try await runtime.evaluate(part.text,bindings:context.bindings)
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
