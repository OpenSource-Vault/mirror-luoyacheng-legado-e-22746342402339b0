// SPDX-License-Identifier: GPL-3.0-only
import Foundation

extension JavaUtilities{
    /// Upstream toNumChapter returns the first 第…章 match, not its suffix.
    /// Int32 overflow returns -1 instead of wrapping.
    public static func toNumChapter(_ input:String)throws->String{
        guard input.utf8.count<=maxInput else{throw JavaUtilityError.limitExceeded}
        let pattern=try NSRegularExpression(pattern:"第(.+?)章")
        guard let found=pattern.firstMatch(in:input,range:NSRange(input.startIndex...,in:input)),
              let range=Range(found.range(at:1),in:input) else{return input}
        let scalars=input[range].unicodeScalars.compactMap{scalar -> UnicodeScalar? in
            if CharacterSet.whitespacesAndNewlines.contains(scalar){return nil}
            if (65281...65374).contains(scalar.value){return UnicodeScalar(scalar.value-65248)}
            return scalar
        }
        let normalized=String(String.UnicodeScalarView(scalars))
        if let n=Int32(normalized){return "第\(n)章"}
        let digits=Array("零一二三四五六七八九十"),formal=Array("〇壹贰叁肆伍陆柒捌玖拾")
        var map:[Character:Int64]=["两":2,"百":100,"佰":100,"千":1000,"仟":1000,"万":10000,"亿":100000000]
        for i in 0...10{map[digits[i]]=Int64(i);map[formal[i]]=Int64(i)}
        let chars=Array(normalized)
        guard !chars.isEmpty,chars.count<=64 else{return "第-1章"}
        var result:Int64=0,tmp:Int64=0,billion:Int64=0
        for (i,ch) in chars.enumerated(){
            guard let n=map[ch] else{return "第-1章"}
            if n==100000000{billion=billion*100000000+(result+tmp)*n;result=0;tmp=0}
            else if n==10000{result=(result+tmp)*n;tmp=0}
            else if n>=10{result+=n*(tmp==0 ? 1:tmp);tmp=0}
            else if i>=2,i==chars.count-1,let previous=map[chars[i-1]],previous>10{tmp=n*previous/10}
            else{tmp=tmp*10+n}
            guard result<=Int64(Int32.max),tmp<=Int64(Int32.max),billion<=Int64(Int32.max) else{return "第-1章"}
        }
        let total=result+tmp+billion
        return "第\(Int32(exactly:total) ?? -1)章"
    }
}
