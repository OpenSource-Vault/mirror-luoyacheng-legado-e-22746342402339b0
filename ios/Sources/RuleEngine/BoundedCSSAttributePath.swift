// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A shared, deliberately small grammar for attribute-bearing CSS selectors.
/// Compile only literal names and values to XPath; never interpolate arbitrary
/// XPath expressions. Kanna's CSS translation does not reliably evaluate all
/// accepted attribute combinations, so use libxml's XPath evaluator directly.
enum BoundedCSSAttributePath {
    static func advancedPath(_ selector:String,relative:Bool=false)throws->String{
        let parts=try RuleSyntax.split(selector,tokens:[","]).parts
        guard (1...8).contains(parts.count) else{throw RuleError.limitExceeded}
        return try parts.map{try compile($0.trimmingCharacters(in:.whitespacesAndNewlines),relative:relative,requireAttribute:false,advanced:true)}.joined(separator:" | ")
    }
    static func needsAdvanced(_ selector:String)->Bool{
        selector.contains(":") || selector.contains("+") || selector.contains("~") || selector.contains(",")
    }
    static func compile(_ selector:String, relative:Bool=false,requireAttribute:Bool=true,includeSelf:Bool=false,advanced:Bool=false)throws->String {
        guard !selector.isEmpty,selector.utf8.count<=256 else{throw RuleError.limitExceeded}
        var rest=selector[...],steps=0,attributes=0,predicates=0
        var result=relative ? (includeSelf ? "descendant-or-self::":".//"):"//"
        func consume(_ pattern:String)->String? {
            guard let range=rest.range(of:pattern,options:[.regularExpression,.anchored]) else{return nil}
            let value=String(rest[range]);rest=rest[range.upperBound...];return value
        }
        func spaces()->Bool {
            let previous=rest.count
            while rest.first==" "{rest=rest.dropFirst()}
            return rest.count != previous
        }
        func literal(_ value:String)->String {
            // Accepted values contain neither quotes nor backslashes.
            return "'"+value+"'"
        }
        var adjacent=false
        _=spaces()
        while !rest.isEmpty {
            steps+=1;guard steps<=8 else{throw RuleError.limitExceeded}
            let tag=consume(#"^(?:[A-Za-z_][A-Za-z0-9_-]*|\*)"#)
            var node=tag ?? "*",hasPredicate=false
            while !rest.isEmpty {
                if let token=consume(#"^[.#][A-Za-z0-9_-]+"#) {
                    let value=String(token.dropFirst());hasPredicate=true;predicates+=1
                    if token.hasPrefix("#"){node+="[@id="+literal(value)+"]"}
                    else{node+="[contains(concat(' ',normalize-space(@class),' '),"+literal(" "+value+" ")+")]"}
                } else if let token=consume(#"^\[[A-Za-z_][A-Za-z0-9_-]{0,63}(?:[\^$*]?=(?:'[A-Za-z0-9_ .:/-]{0,64}'|"[A-Za-z0-9_ .:/-]{0,64}"|[A-Za-z0-9_-]{1,64}))?\]"#) {
                    attributes+=1;predicates+=1;hasPredicate=true
                    guard attributes<=4 else{throw RuleError.limitExceeded}
                    let inner=String(token.dropFirst().dropLast())
                    let fields=inner.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
                    var name=String(fields[0])
                    if fields.count==1{node+="[@"+name+"]"}
                    else{
                        let op=name.last.map{["^","$","*"].contains($0)} == true ? name.removeLast():nil
                        var value=String(fields[1])
                        if value.hasPrefix("'") || value.hasPrefix("\""){value=String(value.dropFirst().dropLast())}
                        if let op{
                            guard !value.isEmpty else{throw RuleError.unsupported("empty CSS attribute match")}
                            let upper="ABCDEFGHIJKLMNOPQRSTUVWXYZ",lower="abcdefghijklmnopqrstuvwxyz"
                            let attr="translate(string(@"+name+"),'"+upper+"','"+lower+"')"
                            let needle=literal(value.lowercased())
                            let condition:String
                            switch op{
                            case "^":condition="starts-with("+attr+","+needle+")"
                            case "$":condition="substring("+attr+",string-length("+attr+")-string-length("+needle+")+1)="+needle
                            case "*":condition="contains("+attr+","+needle+")"
                            default:throw RuleError.unsupported("CSS attribute operator")
                            }
                            node+="[@"+name+" and "+condition+"]"
                        }else{node+="[@"+name+"="+literal(value)+"]"}
                    }
                }else if advanced,let token=consume(#"^:(?:first-child|last-child|only-child)(?![A-Za-z0-9_-])"#){
                    hasPredicate=true;predicates+=1
                    if token==":first-child" || token==":only-child"{node+="[not(preceding-sibling::*)]"}
                    if token==":last-child" || token==":only-child"{node+="[not(following-sibling::*)]"}
                }else if advanced,let token=consume(#"^:(?:nth-child|eq)\((?:[0-9]{1,4}|odd|even)\)"#){
                    hasPredicate=true;predicates+=1
                    let raw=String(token.dropLast().split(separator:"(").last ?? "")
                    if token.hasPrefix(":eq("){
                        guard let n=Int(raw) else{throw RuleError.unsupported("CSS eq")}
                        node+="[count(preceding-sibling::*)="+String(n)+"]"
                    }else if raw=="odd" || raw=="even"{
                        node+="[(count(preceding-sibling::*)+1) mod 2="+(raw=="odd" ? "1":"0")+"]"
                    }else{
                        guard let n=Int(raw),n>0 else{throw RuleError.unsupported("CSS nth-child")}
                        node+="[count(preceding-sibling::*)="+String(n-1)+"]"
                    }
                }else if advanced,let token=consume(#"^:(?:lt|gt)\([0-9]{1,4}\)"#){
                    hasPredicate=true;predicates+=1
                    let raw=String(token.dropLast().split(separator:"(").last ?? "")
                    guard let n=Int(raw) else{throw RuleError.unsupported("CSS sibling index")}
                    node+="[count(preceding-sibling::*)"+(token.hasPrefix(":lt(") ? "<":">")+String(n)+"]"
                }else if advanced,let token=consume(#"^:(?:first-of-type|last-of-type|only-of-type|empty)(?![A-Za-z0-9_-])"#){
                    hasPredicate=true;predicates+=1
                    if token==":empty"{node+="[not(*) and not(text())]"}
                    else{
                        guard let tag,tag != "*" else{throw RuleError.unsupported("CSS type selector requires a tag")}
                        if token==":first-of-type" || token==":only-of-type"{node+="[not(preceding-sibling::"+tag+")]"}
                        if token==":last-of-type" || token==":only-of-type"{node+="[not(following-sibling::"+tag+")]"}
                    }
                }else if advanced,let token=consume(#"^:(?:nth-of-type|nth-last-of-type|nth-last-child)\((?:[0-9]{1,4}|odd|even)\)"#){
                    hasPredicate=true;predicates+=1
                    let raw=String(token.dropLast().split(separator:"(").last ?? "")
                    let axis=token.hasPrefix(":nth-of-type(") ? "preceding-sibling::":"following-sibling::"
                    let kind:String
                    if token.hasPrefix(":nth-last-child("){kind="*"}
                    else{guard let tag,tag != "*" else{throw RuleError.unsupported("CSS type selector requires a tag")};kind=tag}
                    let count="count("+axis+kind+")"
                    if raw=="odd" || raw=="even"{node+="[("+count+"+1) mod 2="+(raw=="odd" ? "1":"0")+"]"}
                    else{guard let n=Int(raw),n>0 else{throw RuleError.unsupported("CSS type index")};node+="["+count+"="+String(n-1)+"]"}
                }else if advanced,let token=consume(#"^:not\((?:[.#][A-Za-z0-9_-]+|[A-Za-z_][A-Za-z0-9_-]*)\)"#){
                    hasPredicate=true;predicates+=1
                    let value=String(token.dropFirst(5).dropLast())
                    if value.hasPrefix("."){node+="[not(contains(concat(' ',normalize-space(@class),' '),"+literal(" "+String(value.dropFirst())+" ")+"))]"}
                    else if value.hasPrefix("#"){node+="[not(@id="+literal(String(value.dropFirst()))+")]"}
                    else{node+="[not(self::"+value+")]"}
                }else if advanced,let token=consume(#"^:has\([A-Za-z0-9_.#* >-]{1,64}\)"#){
                    hasPredicate=true;predicates+=1
                    let raw=String(token.dropFirst(5).dropLast())
                    let path=try compile(raw,relative:true,requireAttribute:false)
                    node+="["+path+"]"
                }else if advanced,let token=consume(#"^:contains\((?:'[^'\x00-\x1f]{1,64}'|"[^"\x00-\x1f]{1,64}"|[\p{L}\p{N}_ .-]{1,64})\)"#){
                    hasPredicate=true;predicates+=1
                    var value=String(token.dropFirst(10).dropLast())
                    if value.hasPrefix("'") || value.hasPrefix("\""){value=String(value.dropFirst().dropLast())}
                    guard !value.contains("'") else{throw RuleError.unsupported("CSS contains literal")}
                    let upper="ABCDEFGHIJKLMNOPQRSTUVWXYZ",lower="abcdefghijklmnopqrstuvwxyz"
                    node+="[contains(translate(normalize-space(string(.)),'"+upper+"','"+lower+"'),"+literal(value.lowercased())+")]"
                }else{break}
                guard predicates<=16 else{throw RuleError.limitExceeded}
            }
            guard tag != nil || hasPredicate else{throw RuleError.unsupported("online CSS attribute selector")}
            if adjacent{result+="*[1][self::"+node+"]";adjacent=false}else{result+=node}
            let separated=spaces()
            if rest.isEmpty{break}
            if rest.first==">"{
                rest=rest.dropFirst();_=spaces()
                guard !rest.isEmpty else{throw RuleError.malformed("CSS child selector")}
                result+="/"
            }else if advanced && (rest.first=="+" || rest.first=="~"){
                let next=rest.first
                rest=rest.dropFirst();_=spaces()
                guard !rest.isEmpty else{throw RuleError.malformed("CSS sibling selector")}
                result+="/following-sibling::";adjacent=next=="+"
            }else if separated{result+="//"}
            else{throw RuleError.unsupported("online CSS attribute selector")}
        }
        guard steps>0,(!requireAttribute || attributes>0) else{throw RuleError.unsupported("online CSS attribute selector")}
        return result
    }
}
