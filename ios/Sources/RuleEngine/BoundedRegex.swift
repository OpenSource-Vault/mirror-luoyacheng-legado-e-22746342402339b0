// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Restricted ICU regex subset for untrusted online input. One finite repeat
/// of a single atom, no alternation, backreferences, lookarounds or group repetition.
public enum BoundedRegex {
    public static func validate(_ pattern:String)throws->Int{
        guard !pattern.isEmpty,pattern.utf8.count<=128,pattern.unicodeScalars.count==pattern.count,!pattern.contains("\0") else{throw RuleError.limitExceeded}
        let chars=Array(pattern)
        var i=0,groups=0,inside=false,repeatUsed=false,atom=false
        while i<chars.count{
            let c=chars[i];i+=1
            switch c{
            case "\\":
                guard i<chars.count,"dDsSwWtnr\\.^$*+?()[]{}|-".contains(chars[i]) else{throw RuleError.unsupported("regex escape")}
                i+=1;atom=true
            case "[":
                // Single-scalar Unicode letters/numbers (including Chinese chapter digits),
                // literal/range classes with optional negation; no nested/escaped classes.
                if i<chars.count,chars[i]=="^"{i+=1}
                let start=i
                while i<chars.count,chars[i] != "]"{
                    let ch=chars[i]
                    guard ch.unicodeScalars.count==1,(ch.isLetter || ch.isNumber || ch=="-" || ch=="_" || ch==" ") else{throw RuleError.unsupported("regex class")}
                    i+=1
                }
                guard i<chars.count,i>start,i-start<=32 else{throw RuleError.unsupported("regex class")}
                i+=1;atom=true
            case "(":
                guard !inside,groups<9 else{throw RuleError.unsupported("regex group")}
                inside=true;groups+=1;atom=false
            case ")":
                guard inside,atom else{throw RuleError.unsupported("regex group")}
                inside=false;atom=false
            case "{":
                guard atom,!repeatUsed else{throw RuleError.unsupported("regex repeat")}
                let start=i
                while i<chars.count,chars[i] != "}"{i+=1}
                guard i<chars.count,i-start<=5 else{throw RuleError.unsupported("regex repeat")}
                let pieces=String(chars[start..<i]).split(separator:",",omittingEmptySubsequences:false)
                guard (1...2).contains(pieces.count),pieces.allSatisfy({!$0.isEmpty && $0.utf8.allSatisfy{(48...57).contains($0)}}),
                      let low=Int(pieces[0]),let high=Int(pieces.last!),low>=1,low<=high,high<=32 else{throw RuleError.unsupported("regex repeat")}
                i+=1;repeatUsed=true;atom=true
            case "^":guard i==1 else{throw RuleError.unsupported("regex anchor")};atom=false
            case "$":guard i==chars.count else{throw RuleError.unsupported("regex anchor")};atom=false
            case "*","+","?","|","]","}":throw RuleError.unsupported("regex operator")
            default:atom=true
            }
        }
        guard !inside else{throw RuleError.malformed("regex group")}
        _=try NSRegularExpression(pattern:pattern)
        return groups
    }
    public static func validateReplacement(_ replacement:String,groups:Int)throws{
        guard replacement.utf8.count<=128,replacement.unicodeScalars.count==replacement.count,!replacement.contains("\0"),!replacement.contains("\\") else{throw RuleError.unsupported("regex replacement")}
        let chars=Array(replacement)
        var i=0
        while i<chars.count{
            if chars[i]=="$"{
                i+=1
                guard i<chars.count,chars[i].isASCII,let number=Int(String(chars[i])),(0...groups).contains(number),
                      i+1==chars.count || !chars[i+1].isNumber else{throw RuleError.unsupported("regex replacement group")}
            }
            i+=1
        }
    }
    /// The pure replacement-only form of Legado's whole-content rule.
    /// No selector, JS, unbounded regex, or allocation beyond the output budget.
    public static func wholeContentRule(_ raw:String)throws->(pattern:String,replacement:String,firstOnly:Bool){
        let rule=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard rule.hasPrefix("##"),rule.utf8.count<=512 else{throw RuleError.unsupported("whole-content replacement")}
        let firstOnly=rule.hasSuffix("###")
        let body=firstOnly ? String(rule.dropLast(3)):rule
        let pieces=body.components(separatedBy:"##")
        guard (2...3).contains(pieces.count),pieces[0].isEmpty,!firstOnly || pieces.count==3 else{throw RuleError.unsupported("whole-content replacement")}
        let groups=try validate(pieces[1])
        let replacement=pieces.count==3 ? pieces[2]:""
        try validateReplacement(replacement,groups:groups)
        return (pieces[1],replacement,firstOnly)
    }
    public static func replaceWholeContent(_ input:String,rule:String)throws->String{
        let spec=try wholeContentRule(rule)
        guard input.utf8.count<=512*1024 else{throw RuleError.limitExceeded}
        let regex=try NSRegularExpression(pattern:spec.pattern),ns=input as NSString
        var output="",cursor=0,bytes=0,count=0
        func append(_ value:String)throws{
            let size=value.utf8.count
            guard size<=512*1024-bytes else{throw RuleError.limitExceeded}
            output+=value;bytes+=size
        }
        while cursor<ns.length{
            try Task.checkCancellation()
            guard let match=regex.firstMatch(in:input,options:[.withTransparentBounds,.withoutAnchoringBounds],range:NSRange(location:cursor,length:ns.length-cursor)) else{break}
            let range=match.range
            guard range.length>0,range.location>=cursor else{throw RuleError.unsupported("empty replacement match")}
            let replacement=regex.replacementString(for:match,in:input,offset:0,template:spec.replacement)
            if spec.firstOnly{return replacement}
            count+=1
            guard count<=32768 else{throw RuleError.limitExceeded}
            try append(ns.substring(with:NSRange(location:cursor,length:range.location-cursor)))
            try append(replacement)
            cursor=NSMaxRange(range)
        }
        if spec.firstOnly{return ""}
        try append(ns.substring(from:cursor))
        return output
    }

}
