// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import RuleEngine
import JavaScriptRuntime

/// Pure, bounded nested selectors. No recursive JS or host privileges.
enum ScriptRuleBridge{
    static func evaluate(_ name:String,args:[JSONValue],context:SourceScriptContext,control:ScriptCallControl)throws->JSONValue{
        let list=name=="getElements" || name=="getElement"
        guard (1...3).contains(args.count),let rule=args.first?.string,rule.utf8.count<=512,!control.isCancelled else{throw RuleError.limitExceeded}
        if rule.isEmpty{return list ? (name=="getElement" ? .null:.array([])) : (name=="getString" ? .string(""):.array([]))}
        if list && args.count != 1{throw RuleError.unsupported("node overload")}
        let defaultInput=context.src == .null ? context.result:context.src
        let input:JSONValue
        if args.count>=2,args[1] != .null{
            if case .bool(let value)=args[1]{
                guard value,args.count==2 else{throw RuleError.unsupported("unescape overload")}
                input=defaultInput
            }else{input=args[1]}
        }else{input=defaultInput}
        var resolve=false
        if args.count==3{
            guard case .bool(let value)=args[2] else{throw RuleError.unsupported("URL flag")}
            resolve=value
        }
        let text:String
        if let raw=input.string{text=raw}
        else{text=String(decoding:try JSONEncoder().encode(input),as:UTF8.self)}
        guard text.utf8.count<=512*1024 else{throw RuleError.limitExceeded}
        try BoundedOnlineSelector.validate(rule,list:list)
        let lower=rule.lowercased(),json=lower.hasPrefix("@json:") || rule.hasPrefix("$")
        let values=list ? try RuleEngine().elements(rule,in:text):try RuleEngine().strings(rule,in:text,baseURL:context.baseURL,resolveURLs:resolve)
        guard !control.isCancelled,values.count<=5000,values.reduce(0,{$0+$1.utf8.count})<=512*1024 else{throw RuleError.limitExceeded}
        if list{
            let items=values.map{value -> JSONValue in
                if json,let decoded=try? JSONDecoder().decode(JSONValue.self,from:Data(value.utf8)){return decoded}
                return .string(value)
            }
            return name=="getElement" ? items.first ?? .null:.array(items)
        }
        return name=="getString" ? .string(values.joined(separator:"\n")):.array(values.map{.string($0)})
    }
}
