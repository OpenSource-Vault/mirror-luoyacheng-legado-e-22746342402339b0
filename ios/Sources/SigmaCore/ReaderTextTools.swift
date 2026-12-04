// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct ReaderTextMatch: Equatable, Sendable, Identifiable {
    public let offset:Int
    public let length:Int
    public let snippet:String
    public var id:Int{offset}
}
public enum ReaderTextError:Error {case invalidQuery,limit,missingChapter}
public enum ReaderTextTools {
    public static let maxChapterBytes=512*1024
    public static let maxBookBytes=32*1024*1024
    public static let maxMatches=500
    /// Literal, Unicode-safe search. Coordinates are UTF-16, as in ReadingPosition.
    public static func matches(_ text:String,query:String,limit:Int=maxMatches)throws->[ReaderTextMatch]{
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty,term.utf8.count<=512,(1...maxMatches).contains(limit) else{throw ReaderTextError.invalidQuery}
        guard text.utf8.count<=maxChapterBytes else{throw ReaderTextError.limit}
        let ns=text as NSString
        var cursor=0,out:[ReaderTextMatch]=[]
        while cursor<ns.length,out.count<limit{
            try Task.checkCancellation()
            let range=ns.range(of:term,options:[.caseInsensitive,.literal],range:NSRange(location:cursor,length:ns.length-cursor))
            guard range.location != NSNotFound,range.length>0 else{break}
            let match=ns.rangeOfComposedCharacterSequences(for:range)
            let start=max(0,match.location-32),end=min(ns.length,NSMaxRange(match)+32)
            let context=ns.rangeOfComposedCharacterSequences(for:NSRange(location:start,length:end-start))
            out.append(ReaderTextMatch(offset:match.location,length:match.length,snippet:ns.substring(with:context)))
            cursor=NSMaxRange(match)
        }
        return out
    }
    /// Build UTF-8 export only from explicitly provided complete text. Missing
    /// chapters must not silently create a misleading full-book export.
    public static func appendChapter(title:String,text:String,to data:inout Data)throws{
        try Task.checkCancellation()
        guard !text.isEmpty else{throw ReaderTextError.missingChapter}
        guard text.utf8.count<=maxChapterBytes,title.utf8.count<=8192 else{throw ReaderTextError.limit}
        let chunk=Data(("\n\n"+title+"\n\n"+text).utf8)
        guard data.count<=maxBookBytes,chunk.count<=maxBookBytes-data.count else{throw ReaderTextError.limit}
        data.append(chunk)
    }
}
