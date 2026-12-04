// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct OfflineJob:Codable,Equatable,Sendable{
    public let id:UUID
    public let bookID:String
    public let origin:String
    public let urls:[String]
    public init(bookID:String,origin:String,urls:[String]){
        id=UUID();self.bookID=bookID;self.origin=origin;self.urls=urls
    }
}
public struct OfflineChapter:Codable,Equatable,Sendable{
    public let title:String
    public let text:String
    public init(title:String,text:String){self.title=title;self.text=text}
}
public enum ShelfSort:String,CaseIterable,Sendable{case title,author,recent}
extension LibraryRecord{
    public var shelfGroup:String{fields["readerShelfGroup"]?.string ?? ""}
    public var shelfRecent:Int{fields["durChapterTime"]?.int ?? 0}
}
public enum ShelfQuery{
    public static func filter(_ books:[LibraryRecord],keyword:String="",group:String?=nil,sort:ShelfSort = .title)->[LibraryRecord]{
        let term=keyword.trimmingCharacters(in:.whitespacesAndNewlines)
        return books.filter{book in
            (group==nil || book.shelfGroup==group) && (term.isEmpty || [book.title,book.author,book.shelfGroup].contains{$0.localizedCaseInsensitiveContains(term)})
        }.sorted{a,b in
            if sort == .recent,a.shelfRecent != b.shelfRecent{return a.shelfRecent>b.shelfRecent}
            let x=sort == .author ? a.author:a.title,y=sort == .author ? b.author:b.title
            let c=x.localizedStandardCompare(y)
            return c == .orderedSame ? a.id<b.id:c == .orderedAscending
        }
    }
}
