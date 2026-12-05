// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A shared, deliberately small grammar for attribute-bearing CSS selectors.
/// Compile only literal names and values to XPath; never interpolate arbitrary
/// XPath expressions. Kanna's CSS translation does not reliably evaluate all
/// accepted attribute combinations, so use libxml's XPath evaluator directly.
enum BoundedCSSAttributePath {
    static func compile(_ selector:String, relative:Bool=false,requireAttribute:Bool=true,includeSelf:Bool=false)throws->String {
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
                } else if let token=consume(#"^\[[A-Za-z_][A-Za-z0-9_-]{0,63}(?:=(?:'[A-Za-z0-9_ .:/-]{0,64}'|"[A-Za-z0-9_ .:/-]{0,64}"|[A-Za-z0-9_-]{1,64}))?\]"#) {
                    attributes+=1;predicates+=1;hasPredicate=true
                    guard attributes<=4 else{throw RuleError.limitExceeded}
                    let inner=String(token.dropFirst().dropLast())
                    let fields=inner.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
                    let name=String(fields[0])
                    if fields.count==1{node+="[@"+name+"]"}
                    else{
                        var value=String(fields[1])
                        if value.hasPrefix("'") || value.hasPrefix("\""){value=String(value.dropFirst().dropLast())}
                        node+="[@"+name+"="+literal(value)+"]"
                    }
                }else{break}
                guard predicates<=16 else{throw RuleError.limitExceeded}
            }
            guard tag != nil || hasPredicate else{throw RuleError.unsupported("online CSS attribute selector")}
            result+=node
            let separated=spaces()
            if rest.isEmpty{break}
            if rest.first==">"{
                rest=rest.dropFirst();_=spaces()
                guard !rest.isEmpty else{throw RuleError.malformed("CSS child selector")}
                result+="/"
            }else if separated{result+="//"}
            else{throw RuleError.unsupported("online CSS attribute selector")}
        }
        guard steps>0,(!requireAttribute || attributes>0) else{throw RuleError.unsupported("online CSS attribute selector")}
        return result
    }
}
