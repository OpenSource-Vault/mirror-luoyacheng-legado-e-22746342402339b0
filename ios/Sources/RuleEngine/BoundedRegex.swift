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
                // Only ASCII alphanumeric literal/range classes with optional negation.
                if i<chars.count,chars[i]=="^"{i+=1}
                let start=i
                while i<chars.count,chars[i] != "]"{
                    let ch=chars[i]
                    guard ch.isASCII,(ch.isLetter || ch.isNumber || ch=="-" || ch=="_" || ch==" ") else{throw RuleError.unsupported("regex class")}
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
}
