// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import RuleEngine
import JavaScriptRuntime

/// Pure, bounded nested selectors. No recursive JS or host privileges.
enum ScriptRuleBridge{
    static func evaluate(_ name:String,args:[JSONValue],context:SourceScriptContext,control:ScriptCallControl)throws->JSONValue{
        let list=name=="getElements" || name=="getElement"
        guard (1...3).contains(args.count),!control.isCancelled else{throw RuleError.limitExceeded}
        let rule:String
        if args[0] == .null,!list{rule=""}
        else{guard let raw=args[0].string,raw.utf8.count<=512 else{throw RuleError.limitExceeded};rule=raw}
        if rule.isEmpty{return list ? (name=="getElement" ? .null:.array([])) : (name=="getString" ? .string(""):.null)}
        if list && args.count != 1{throw RuleError.unsupported("node overload")}
        let defaultInput=context.src == .null ? context.result:context.src
        let input:JSONValue
        var unescape=true
        if args.count>=2,args[1] != .null{
            if name=="getString",args.count==2,case .bool(let value)=args[1]{
                unescape=value
                input=defaultInput
            }else{input=args[1]}
        }else{input=defaultInput}
        func finish(_ value:String)throws->String{
            let result=unescape ? try HTML4Entities.decode(value):value
            guard result.utf8.count<=512*1024,!control.isCancelled else{throw RuleError.limitExceeded}
            return result
        }
        var resolve=false
        if args.count==3{
            guard case .bool(let value)=args[2] else{throw RuleError.unsupported("URL flag")}
            resolve=value
        }
        // Rhino NativeObject exposes direct properties for a simple rule name.
        // This handles JSON-serializable own scalar fields and string lists only.
        // No prototype lookup, getters, nested JS, or host object access.
        if !list,case .object(let fields)=input,rule.range(of:#"^[A-Za-z_][A-Za-z0-9_-]{0,127}$"#,options:.regularExpression) != nil{
            guard try JSONEncoder().encode(input).count<=512*1024 else{throw RuleError.limitExceeded}
            let item=fields[rule] ?? .null
            var value:String
            func scalar(_ item:JSONValue)throws->String{
                switch item{
                case .null:return ""
                case .string(let value):return value
                case .bool(let value):return value ? "true":"false"
                case .integer,.unsigned,.decimal:return String(decoding:try JSONEncoder().encode(item),as:UTF8.self)
                default:throw RuleError.unsupported("NativeObject nested value")
                }
            }
            var values:[String]=[]
            if name=="getStringList"{
                switch item{
                case .null:return .null
                case .string(let text):values=text.components(separatedBy:"\n")
                case .array(let items):
                    guard items.count<=5000,items.allSatisfy({$0.string != nil}) else{throw RuleError.unsupported("NativeObject non-string list")}
                    values=items.compactMap(\.string)
                default:return .null
                }
                value=values.joined(separator:"\n")
            }else{
                if case .array(let items)=item{
                    guard items.count<=5000 else{throw RuleError.limitExceeded}
                    value=try items.map(scalar).joined(separator:",")
                }else{value=try scalar(item)}
                value=try finish(value)
                values=[value]
            }
            guard !control.isCancelled,values.count<=5000,value.utf8.count<=512*1024 else{throw RuleError.limitExceeded}
            if resolve{
                // Original getString returns baseUrl for a blank resolved value.
                if name=="getString",value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                    return .string(context.baseURL?.absoluteString ?? "")
                }
                var seen=Set<String>()
                values=values.compactMap{raw in
                    guard !raw.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,let url=URL(string:raw,relativeTo:context.baseURL)?.absoluteURL,
                          ["https","http"].contains(url.scheme?.lowercased() ?? ""),url.host != nil,url.user==nil,url.password==nil,
                          seen.insert(url.absoluteString).inserted else{return nil}
                    return url.absoluteString
                }
                if name=="getString"{return .string(values.first ?? "")}
            }
            return name=="getString" ? .string(value):.array(values.map{.string($0)})
        }
        let text:String
        if let raw=input.string{text=raw}
        else{text=String(decoding:try JSONEncoder().encode(input),as:UTF8.self)}
        guard text.utf8.count<=512*1024 else{throw RuleError.limitExceeded}
        try BoundedOnlineSelector.validate(rule,list:list)
        let lower=rule.lowercased(),json=lower.hasPrefix("@json:") || rule.hasPrefix("$")
        let values=list ? try RuleEngine().elements(rule,in:text):try RuleEngine().strings(rule,in:text,baseURL:context.baseURL,resolveURLs:resolve && name != "getString")
        guard !control.isCancelled,values.count<=5000,values.reduce(0,{$0+$1.utf8.count})<=512*1024 else{throw RuleError.limitExceeded}
        if list{
            let items=values.map{value -> JSONValue in
                if json,let decoded=try? JSONDecoder().decode(JSONValue.self,from:Data(value.utf8)){return decoded}
                return .string(value)
            }
            return name=="getElement" ? items.first ?? .null:.array(items)
        }
        if name=="getString"{
            if resolve{
                // The upstream single URL selector chooses a single value, not a URL list.
                let raw=try finish(values.first ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                if raw.isEmpty{return .string(context.baseURL?.absoluteString ?? "")}
                guard let url=URL(string:raw,relativeTo:context.baseURL)?.absoluteURL,
                      ["https","http"].contains(url.scheme?.lowercased() ?? ""),url.host != nil,url.user==nil,url.password==nil else{return .string("")}
                return .string(url.absoluteString)
            }
            return .string(try finish(values.joined(separator:"\n")))
        }
        return .array(values.map{.string($0)})
    }
}
