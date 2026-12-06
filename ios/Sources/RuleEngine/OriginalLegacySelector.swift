// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE AnalyzeByJSoup.ElementsSingle: dot/exclusion and inclusive range syntax.
import Foundation

struct OriginalLegacySelector{
    enum Index{case single(Int),range(Int?,Int?,Int)}
    let selector:String
    let children:Bool
    let exclude:Bool
    let indices:[Index]
    static func parse(_ raw:String)throws->Self{
        var base=raw.trimmingCharacters(in:.whitespacesAndNewlines),exclude=false,indices:[Index]=[]
        guard base.utf8.count<=256 else{throw RuleError.limitExceeded}
        func number(_ value:String)throws->Int{
            guard let n=Int(value.trimmingCharacters(in:.whitespaces)),(-100000...100000).contains(n) else{throw RuleError.malformed("索引")};return n
        }
        if base.hasSuffix("]"),let start=base.lastIndex(of:"["){
            var token=String(base[base.index(after:start)..<base.index(before:base.endIndex)])
            if token.range(of:#"^[!0-9, :\-]+$"#,options:.regularExpression) != nil{
                if token.hasPrefix("!"){exclude=true;token.removeFirst()}
                let parts=token.components(separatedBy:",")
                guard parts.count<=64 else{throw RuleError.limitExceeded}
                for part in parts{
                    let pieces=part.components(separatedBy:":").map{$0.trimmingCharacters(in:.whitespaces)}
                    if pieces.count==1{indices.append(.single(try number(pieces[0])))}
                    else{
                        guard (2...3).contains(pieces.count) else{throw RuleError.malformed("索引区间")}
                        let start=pieces[0].isEmpty ? nil:try number(pieces[0]),end=pieces[1].isEmpty ? nil:try number(pieces[1])
                        let step=pieces.count==3 && !pieces[2].isEmpty ? try number(pieces[2]):1
                        guard step != 0 else{throw RuleError.malformed("索引步长")}
                        indices.append(.range(start,end,step))
                    }
                }
                base=String(base[..<start])
            }
        }
        if indices.isEmpty,let range=base.range(of:#"[.!]-?[0-9]+(?::-?[0-9]+)*$"#,options:.regularExpression){
            let token=String(base[range]);exclude=token.hasPrefix("!")
            let parts=token.dropFirst().split(separator:":");guard parts.count<=64 else{throw RuleError.limitExceeded}
            indices=try parts.map{.single(try number(String($0)))};base=String(base[..<range.lowerBound])
        }
        let children=base.isEmpty || base=="children"
        let selector:String
        if children{selector="*"}
        else if base.hasPrefix("class."){
            // Android getElementsByClass matches all whitespace-separated
            // classes on the SAME element, not a descendant selector.
            let names=base.dropFirst(6).split(whereSeparator:\.isWhitespace)
            guard !names.isEmpty,names.count<=16,names.allSatisfy({$0.range(of:#"^[A-Za-z0-9_-]+$"#,options:.regularExpression) != nil}) else{throw RuleError.unsupported("class selector")}
            selector=names.map{"."+String($0)}.joined()
        }
        else if base.hasPrefix("id."){selector="#"+base.dropFirst(3)}
        else if base.hasPrefix("tag."){selector=String(base.dropFirst(4))}
        else{selector=base}
        guard !selector.isEmpty,!selector.hasPrefix(".") || selector.count>1,!selector.hasPrefix("#") || selector.count>1 else{throw RuleError.malformed("选择器")}
        return Self(selector:selector,children:children,exclude:exclude,indices:indices)
    }
    func apply<T>(_ values:[T])->[T]{
        guard !indices.isEmpty,!values.isEmpty else{return values}
        let count=values.count;var result:[Int]=[],seen=Set<Int>()
        func insert(_ n:Int){if values.indices.contains(n),seen.insert(n).inserted{result.append(n)}}
        func normal(_ n:Int)->Int{n<0 ? count+n:n}
        for index in indices{
            switch index{
            case .single(let n):insert(normal(n))
            case .range(let from,let to,let rawStep):
                var a=normal(from ?? 0),b=normal(to ?? -1)
                if (a<0 && b<0) || (a>=count && b>=count){continue}
                a=max(0,min(count-1,a));b=max(0,min(count-1,b))
                let step=rawStep>0 ? rawStep:max(1,count+rawStep)
                if a<=b{var i=a;while i<=b{insert(i);i+=step}}
                else{var i=a;while i>=b{insert(i);i-=step}}
            }
        }
        return exclude ? values.enumerated().filter{!seen.contains($0.offset)}.map(\.element):result.map{values[$0]}
    }
    static func needsLegacy(_ rule:String)->Bool{
        rule.split(separator:"@").contains{part in
            part.hasPrefix("class.") && part.contains(where:\.isWhitespace) ||
            part=="children" || part.hasPrefix("children[") || part.hasPrefix("children.") || part.hasPrefix("children!") ||
            part.range(of:#"[.!]-?[0-9]+(?::-?[0-9]+)*$"#,options:.regularExpression) != nil ||
            part.range(of:#"\[[!0-9, :\-]+\]$"#,options:.regularExpression) != nil
        }
    }
}
