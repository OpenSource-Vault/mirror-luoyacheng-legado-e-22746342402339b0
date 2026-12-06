// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RuleEngine
import SigmaCore

/// A bounded static directive grammar. The assignment values are selectors,
/// not executable JSON or JS. Validate all before applying any writes.
struct RuleVariableDirective {
    var assignments:[String:String]=[:]
    var remainder:String
    var readKey:String?
    var present:Bool{!assignments.isEmpty || readKey != nil}
    static func parse(_ raw:String)throws->RuleVariableDirective{
        var result=RuleVariableDirective(remainder:raw.trimmingCharacters(in:.whitespacesAndNewlines))
        while result.remainder.lowercased().hasPrefix("@put:"){
            let body=Array(result.remainder.dropFirst(5))
            guard body.first=="{" else{throw SearchFailure.unsupported}
            var depth=0,quote:Character?,escaped=false,end:Int?
            for (i,c) in body.enumerated(){
                if let q=quote{
                    if escaped{escaped=false}
                    else if c=="\\"{escaped=true}
                    else if c==q{quote=nil}
                }else if c=="\"" || c=="'"{quote=c}
                else if c=="{"{depth+=1;guard depth<=16 else{throw SearchFailure.limit}}
                else if c=="}"{depth-=1;if depth==0{end=i;break}}
            }
            guard let end else{throw SearchFailure.unsupported}
            let fields=try RequestOptions.decode(String(body[...end]))
            guard !fields.isEmpty,result.assignments.count+fields.count<=16 else{throw SearchFailure.limit}
            for (key,value) in fields{
                guard validKey(key),result.assignments[key]==nil,let rule=value.string,!rule.isEmpty else{throw SearchFailure.unsupported}
                try OnlineSelector.validate(rule,list:false)
                result.assignments[key]=rule
            }
            result.remainder=String(body.dropFirst(end+1)).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        if result.remainder.lowercased().hasPrefix("@get:{"),result.remainder.hasSuffix("}"){
            let key=String(result.remainder.dropFirst(6).dropLast())
            guard validKey(key) else{throw SearchFailure.unsupported}
            result.readKey=key;result.remainder=""
        }
        return result
    }
    private static func validKey(_ key:String)->Bool{
        !key.isEmpty && key.utf8.count<=256 && !key.contains("\0") && !key.contains("{") && !key.contains("}")
    }
}
