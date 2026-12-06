// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore

/// Bounded data-only Gson-style options. Never evaluate an object as JS.
/// Supports quoted/bare keys, single quotes, comments, trailing commas,
/// and = / => separators. Reject duplicate keys before decoding values.
public enum RequestOptions {
    public static func decode(_ text:String)throws->[String:JSONValue]{
        guard text.utf8.count<=8192,!text.contains("\0") else{throw RuleError.limitExceeded}
        var parser=Parser(bytes:Array(text.utf8))
        let result=try parser.value(depth:0)
        try parser.space()
        guard parser.index==parser.bytes.count,case .object(let fields)=result else{throw RuleError.malformed("request options")}
        return fields
    }
    private struct Parser{
        let bytes:[UInt8]
        var index=0
        var nodes=0
        var peek:UInt8?{index<bytes.count ? bytes[index]:nil}
        mutating func space()throws{
            while let b=peek{
                if [9,10,13,32].contains(b){index+=1;continue}
                if b==47,index+1<bytes.count{
                    if bytes[index+1]==47{
                        index+=2
                        while let x=peek,x != 10 && x != 13{index+=1}
                        continue
                    }
                    if bytes[index+1]==42{
                        index+=2
                        while index+1<bytes.count && !(bytes[index]==42 && bytes[index+1]==47){index+=1}
                        guard index+1<bytes.count else{throw RuleError.malformed("request comment")}
                        index+=2;continue
                    }
                }
                break
            }
        }
        mutating func take(_ b:UInt8)throws->Bool{
            try space()
            guard peek==b else{return false}
            index+=1;return true
        }
        mutating func quoted()throws->String{
            guard let q=peek,q==34 || q==39 else{throw RuleError.malformed("request string")}
            index+=1
            var json:[UInt8]=[34]
            while let b=peek{
                index+=1
                if b==q{
                    json.append(34)
                    return try JSONDecoder().decode(String.self,from:Data(json))
                }
                guard b>=32 else{throw RuleError.malformed("request string control")}
                if b==92{
                    guard let escaped=peek else{throw RuleError.malformed("request string escape")}
                    index+=1
                    if q==39 && escaped==39{json.append(39)}
                    else{json.append(92);json.append(escaped)}
                }else{
                    if b==34{json.append(92)}
                    json.append(b)
                }
            }
            throw RuleError.malformed("unterminated request string")
        }
        mutating func token()throws->String{
            let start=index
            while let b=peek,
                  (65...90).contains(b)||(97...122).contains(b)||(48...57).contains(b)||[36,43,45,46,95].contains(b){index+=1}
            guard start<index else{throw RuleError.malformed("request token")}
            return String(decoding:bytes[start..<index],as:UTF8.self)
        }
        mutating func value(depth:Int)throws->JSONValue{
            try space();nodes+=1
            guard depth<=16,nodes<=512 else{throw RuleError.limitExceeded}
            if try take(123){
                var fields:[String:JSONValue]=[:]
                if try take(125){return .object(fields)}
                while true{
                    try space()
                    let key:String
                    if peek==34 || peek==39{key=try quoted()}else{key=try token()}
                    guard !key.isEmpty,key.utf8.count<=256,fields[key]==nil else{throw RuleError.malformed("duplicate or invalid option key")}
                    if try take(61){_ = try take(62)}
                    else if try !take(58){throw RuleError.malformed("request separator")}
                    fields[key]=try value(depth:depth+1)
                    if try take(125){break}
                    guard try take(44) else{throw RuleError.malformed("request comma")}
                    if try take(125){break}
                }
                return .object(fields)
            }
            if try take(91){
                var items:[JSONValue]=[]
                if try take(93){return .array(items)}
                while true{
                    items.append(try value(depth:depth+1))
                    if try take(93){break}
                    guard try take(44) else{throw RuleError.malformed("request array")}
                    // Gson missing-array-value semantics are not implemented.
                    guard peek != 93 else{throw RuleError.malformed("request array trailing comma")}
                }
                return .array(items)
            }
            if peek==34 || peek==39{return .string(try quoted())}
            let raw=try token()
            switch raw.lowercased(){
            case "null":return .null
            case "true":return .bool(true)
            case "false":return .bool(false)
            default:
                if raw.range(of:#"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#,options:.regularExpression) != nil{
                    return try JSONDecoder().decode(JSONValue.self,from:Data(raw.utf8))
                }
                guard raw.range(of:#"^[A-Za-z_$][A-Za-z0-9_$.-]*$"#,options:.regularExpression) != nil else{throw RuleError.malformed("request literal")}
                return .string(raw)
            }
        }
    }
}
