// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Optional on legacy and single-book jobs. A batch records the approved
/// source revision, never a permission, cookie, or executable definition.
public struct OfflineBatchMember: Codable, Equatable, Sendable {
    public let id: UUID
    public let order: Int
    public let sourceDigest: String

    public init(id: UUID, order: Int, sourceDigest: String) {
        self.id = id
        self.order = order
        self.sourceDigest = sourceDigest
    }
    public var isValid: Bool {
        order >= 0 && sourceDigest.utf8.count == 64 &&
        sourceDigest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

public struct OfflineJob:Codable,Equatable,Sendable{
    public static let maximumChapters=10_000
    public let id:UUID
    public let bookID:String
    public let origin:String
    public let urls:[String]
    public let batch: OfflineBatchMember?
    public init(bookID:String,origin:String,urls:[String],batch:OfflineBatchMember?=nil){
        id=UUID();self.bookID=bookID;self.origin=origin;self.urls=urls;self.batch=batch
    }
}
public struct OfflineChapter:Codable,Equatable,Sendable{
    public let title:String
    public let text:String
    public init(title:String,text:String){self.title=title;self.text=text}
}
public enum ShelfSort:String,CaseIterable,Sendable{case title,author,recent}
extension LibraryRecord{
    public var shelfGroups:[String]{
        if case .array(let items)=fields["readerShelfGroups"]{
            return (try? ShelfQuery.validatedGroups(items.compactMap(\.string))) ?? []
        }
        let old=fields["readerShelfGroup"]?.string ?? ""
        return old.isEmpty ? []:[old]
    }
    public var shelfGroup:String{shelfGroups.first ?? ""}
    public var validShelfGroups:Bool{
        guard let raw=fields["readerShelfGroups"] else{return true}
        guard case .array(let items)=raw,items.allSatisfy({$0.string != nil}),
              let groups=try? ShelfQuery.validatedGroups(items.compactMap(\.string)) else{return false}
        return groups==items.compactMap(\.string)
    }
    public var shelfRecent:Int{fields["durChapterTime"]?.int ?? 0}
}
public enum ShelfGroupChange:Sendable{case replace,add,remove}
public enum ShelfGroupError:Error{case invalid}
public enum ShelfQuery{
    public static func validatedGroups(_ raw:[String])throws->[String]{
        guard raw.count<=32 else{throw ShelfGroupError.invalid}
        var seen=Set<String>(),result:[String]=[]
        for value in raw{
            let name=value.trimmingCharacters(in:.whitespacesAndNewlines)
            guard name.utf8.count<=256,!name.contains("\0"),!name.contains("\n"),!name.contains("\r") else{throw ShelfGroupError.invalid}
            if !name.isEmpty,seen.insert(name).inserted{result.append(name)}
        }
        return result
    }
    public static func updatingGroups(_ book:LibraryRecord,groups:[String],change:ShelfGroupChange)throws->LibraryRecord{
        guard book.validShelfGroups else{throw ShelfGroupError.invalid}
        let names=try validatedGroups(groups)
        let result:[String]
        switch change{
        case .replace:result=names
        case .add:result=try validatedGroups(book.shelfGroups+names.filter{!book.shelfGroups.contains($0)})
        case .remove:result=book.shelfGroups.filter{!names.contains($0)}
        }
        var fields=book.fields
        fields["readerShelfGroups"] = .array(result.map{.string($0)})
        fields["readerShelfGroup"] = .string(result.first ?? "")
        return LibraryRecord(fields:fields)
    }
    public static func filter(_ books:[LibraryRecord],keyword:String="",group:String?=nil,sort:ShelfSort = .title)->[LibraryRecord]{
        let term=keyword.trimmingCharacters(in:.whitespacesAndNewlines)
        return books.filter{book in
            (group==nil || (group=="" ? book.shelfGroups.isEmpty:book.shelfGroups.contains(group!))) && (term.isEmpty || ([book.title,book.author]+book.shelfGroups).contains{$0.localizedCaseInsensitiveContains(term)})
        }.sorted{a,b in
            if sort == .recent,a.shelfRecent != b.shelfRecent{return a.shelfRecent>b.shelfRecent}
            let x=sort == .author ? a.author:a.title,y=sort == .author ? b.author:b.title
            let c=x.localizedStandardCompare(y)
            return c == .orderedSame ? a.id<b.id:c == .orderedAscending
        }
    }
}

/// The foreground schedule uses a persisted per-book attempt time, not a timer
/// that fires while iOS has suspended the application.
public enum ShelfRefreshPolicy{
    public static func due(_ books:[LibraryRecord],now:Date,intervalHours:Int=12,limit:Int=10)->[LibraryRecord]{
        guard [6,12,24].contains(intervalHours),(1...20).contains(limit),now.timeIntervalSince1970.isFinite else{return []}
        let cutoff=now.timeIntervalSince1970-Double(intervalHours*3600)
        return Array(books.filter{
            !$0.isLocalBook && $0.fields["canUpdate"] != .bool(false) &&
            Double($0.fields["readerLastAutoRefreshAttempt"]?.int ?? 0)<=cutoff
        }.sorted{
            let a=$0.fields["readerLastAutoRefreshAttempt"]?.int ?? 0,b=$1.fields["readerLastAutoRefreshAttempt"]?.int ?? 0
            return a==b ? $0.id<$1.id:a<b
        }.prefix(limit))
    }
}

/// Explicit reading history for books still on the shelf. Last known position
/// is authoritative; books never opened do not appear in the history.
public enum ShelfReadingHistory{
    public static func entries(_ books:[LibraryRecord],limit:Int=500)->[LibraryRecord]{
        guard (1...500).contains(limit) else{return []}
        return Array(books.filter{$0.shelfRecent>0 && $0.readingPosition != nil}.sorted{
            $0.shelfRecent==$1.shelfRecent ? $0.id<$1.id:$0.shelfRecent>$1.shelfRecent
        }.prefix(limit))
    }
}
