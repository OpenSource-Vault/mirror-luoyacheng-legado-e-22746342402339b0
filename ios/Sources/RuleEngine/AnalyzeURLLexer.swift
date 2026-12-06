// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Bounded lexical scanning only; QuickJS remains responsible for JS syntax.
public enum AnalyzeURLLexer {
    private enum End { case inline, embedded, interpolation }
    public enum Failure: Error { case malformed, limit }
    public static func inlineEnd(_ chars:[Character],from start:Int)throws->Int {
        guard start>=0,start<=chars.count else{throw Failure.malformed}
        var i=start
        try code(chars,&i,end:.inline,depth:0)
        return i
    }
    public static func embeddedEnd(_ text:String)throws->String.Index {
        let chars=Array(text)
        var i=0
        try code(chars,&i,end:.embedded,depth:0)
        return text.index(text.startIndex,offsetBy:i)
    }
    private static func at(_ chars:[Character],_ i:Int,_ marker:String)->Bool {
        let m=Array(marker)
        return i+m.count<=chars.count && String(chars[i..<i+m.count]).lowercased()==marker
    }
    private static func quoted(_ a:[Character],_ i:inout Int)throws {
        let quote=a[i];i+=1
        while i<a.count {
            let c=a[i];i+=1
            if c==quote{return}
            if c=="\\"{guard i<a.count else{throw Failure.malformed};i+=1}
            else if c.isNewline{throw Failure.malformed}
        }
        throw Failure.malformed
    }
    private static func regex(_ a:[Character],_ i:inout Int)throws {
        i+=1;var inClass=false
        while i<a.count {
            let c=a[i];i+=1
            if c.isNewline{throw Failure.malformed}
            if c=="\\"{guard i<a.count,!a[i].isNewline else{throw Failure.malformed};i+=1;continue}
            if c=="["{inClass=true}
            else if c=="]"{inClass=false}
            else if c=="/",!inClass{while i<a.count,a[i].isLetter{i+=1};return}
        }
        throw Failure.malformed
    }
    private static func template(_ a:[Character],_ i:inout Int,depth:Int)throws {
        guard depth<=32 else{throw Failure.limit}
        i+=1
        while i<a.count {
            let c=a[i];i+=1
            if c=="`"{return}
            if c=="\\"{guard i<a.count else{throw Failure.malformed};i+=1;continue}
            if c=="$",i<a.count,a[i]=="{"{i+=1;try code(a,&i,end:.interpolation,depth:depth+1);i+=1}
        }
        throw Failure.malformed
    }
    private static func code(_ a:[Character],_ i:inout Int,end:End,depth:Int)throws {
        guard depth<=32,a.count<=8192 else{throw Failure.limit}
        var stack:[Character]=[],canDivide=false
        while i<a.count {
            let c=a[i]
            if stack.isEmpty {
                if end == .inline,at(a,i,"}}") {return}
                if end == .embedded,at(a,i,"</js>"){return}
                if end == .interpolation,c=="}"{return}
                if end == .embedded,at(a,i,"<js>"){throw Failure.malformed}
            }
            if c.isWhitespace{i+=1;continue}
            if c=="\"" || c=="'"{try quoted(a,&i);canDivide=true;continue}
            if c=="`"{try template(a,&i,depth:depth+1);canDivide=true;continue}
            if c=="/" {
                if at(a,i,"//"){i+=2;while i<a.count,!a[i].isNewline{i+=1};continue}
                if at(a,i,"/*"){
                    i+=2;while i<a.count,!at(a,i,"*/"){i+=1}
                    guard i<a.count else{throw Failure.malformed};i+=2;continue
                }
                if !canDivide{try regex(a,&i);canDivide=true;continue}
                i+=1;canDivide=false;continue
            }
            if c=="(" || c=="[" || c=="{" {
                stack.append(c=="(" ? ")":c=="[" ? "]":"}")
                guard stack.count+depth<=32 else{throw Failure.limit}
                canDivide=false;i+=1;continue
            }
            if c==")" || c=="]" || c=="}" {
                guard stack.last==c else{throw Failure.malformed};stack.removeLast();canDivide=true;i+=1;continue
            }
            if c.isLetter || c=="_" || c=="$" || c.isNumber {
                let start=i;i+=1
                while i<a.count,a[i].isLetter || a[i].isNumber || a[i]=="_" || a[i]=="$"{i+=1}
                let word=String(a[start..<i])
                canDivide = !["return","throw","case","delete","void","typeof","new","yield","await","in","instanceof","of","else","do"].contains(word)
                continue
            }
            if (c=="+" || c=="-"),i+1<a.count,a[i+1]==c {i+=2;continue}
            canDivide=false;i+=1
        }
        throw Failure.malformed
    }
}
