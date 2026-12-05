// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum OriginalJSONTemplate{
    enum Part{case literal(String),path(String)}
    static func parts(_ expression:String)throws->[Part]{
        guard expression.utf8.count<=8192 else{throw RuleError.limitExceeded}
        var parts:[Part]=[],start=expression.startIndex,count=0
        while let opening=expression.range(of:"{$",range:start..<expression.endIndex){
            if opening.lowerBound>start{parts.append(.literal(String(expression[start..<opening.lowerBound])))}
            let pathStart=expression.index(after:opening.lowerBound)
            var i=pathStart,stack:[Character]=[],quote:Character?,escaped=false,closed=false
            while i<expression.endIndex{
                let c=expression[i]
                if escaped{escaped=false}
                else if let q=quote{if c=="\\"{escaped=true}else if c==q{quote=nil}}
                else if c=="'" || c=="\""{quote=c}
                else if c=="[" || c=="(" || c=="{"{stack.append(c=="[" ? "]":c=="(" ? ")":"}");guard stack.count<=16 else{throw RuleError.limitExceeded}}
                else if c=="}",stack.isEmpty{closed=true;break}
                else if c=="]" || c==")" || c=="}"{guard stack.last==c else{throw RuleError.malformed("JSON 内嵌规则")};stack.removeLast()}
                i=expression.index(after:i)
            }
            guard closed,quote==nil,stack.isEmpty else{throw RuleError.malformed("JSON 内嵌规则")}
            count+=1;guard count<=16 else{throw RuleError.limitExceeded}
            let path=String(expression[pathStart..<i])
            guard path.hasPrefix("$.") || path.hasPrefix("$[") else{throw RuleError.malformed("JSON 内嵌路径")}
            try JSONPathSubset.validateOnline(path)
            parts.append(.path(path));start=expression.index(after:i)
        }
        if start<expression.endIndex{parts.append(.literal(String(expression[start...])))}
        guard count>0 else{throw RuleError.malformed("JSON 内嵌规则")}
        return parts
    }
    static func evaluate(_ expression:String,input:String)throws->String{
        let root=try JSONPathSubset.decode(input)
        var result="",budget=200000
        for part in try parts(expression){
            try Task.checkCancellation()
            switch part{
            case .literal(let text):result+=text
            case .path(let path):result+=try JSONPathSubset.evaluate(path,root:root,budget:&budget).joined(separator:"\n")
            }
            guard result.utf8.count<=512*1024 else{throw RuleError.limitExceeded}
        }
        return result
    }
}
