// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE BookshelfViewModel.exportBookshelf: name, author, intro only.
import Foundation

public struct OriginalShelfEntry:Codable,Equatable,Sendable,Identifiable{
    public let name:String
    public let author:String?
    public let intro:String?
    public var id:String{name+"\u{0}"+(author ?? "")}
    public init(name:String,author:String?,intro:String?){self.name=name;self.author=author;self.intro=intro}
    public init(book:LibraryRecord){
        name=book.title;author=book.author;intro=book.fields["customIntro"]?.string ?? book.fields["intro"]?.string
    }
    public static func decode(_ data:Data)throws->[Self]{
        guard data.count<=4*1024*1024 else{throw CocoaError(.fileReadTooLarge)}
        let values=try JSONDecoder().decode([Self].self,from:data)
        guard values.count<=4096,values.allSatisfy({!$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.name.utf8.count<=1024 && ($0.author?.utf8.count ?? 0)<=1024 && ($0.intro?.utf8.count ?? 0)<=65536}) else{throw CocoaError(.fileReadCorruptFile)}
        var ids=Set<String>()
        return values.filter{ids.insert($0.id).inserted}
    }
    public static func encode(_ books:[LibraryRecord])throws->Data{
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        let data=try encoder.encode(books.map{Self(book:$0)})
        _=try decode(data);return data
    }
}


/// Android BooksFragment sort codes: 0=reading, 1=update, 2=name,
/// 3=order, 4=max(reading, update), 5=author. Group -1 inherits global.
/// Stable ties retain input order; use iOS Chinese collation for names.
public enum OriginalShelfSort:String,CaseIterable,Codable,Sendable{
    case recent,latest,title,manual,combined,author
    public var displayTitle:String{
        switch self{
        case .recent:return "最近阅读"
        case .latest:return "最近更新"
        case .title:return "书名"
        case .manual:return "手动顺序"
        case .combined:return "综合排序"
        case .author:return "作者"
        }
    }
    public var androidCode:Int{switch self{
        case .recent:return 0
        case .latest:return 1
        case .title:return 2
        case .manual:return 3
        case .combined:return 4
        case .author:return 5
    }}
    public init?(androidCode:Int){
        guard let value=Self.allCases.first(where:{$0.androidCode==androidCode}) else{return nil}
        self=value
    }
    public func apply(_ books:[LibraryRecord])->[LibraryRecord]{
        func time(_ book:LibraryRecord,_ key:String)->Int{book.fields[key]?.int ?? 0}
        func textCompare(_ left:String,_ right:String)->ComparisonResult{
            left.compare(right,options:[.caseInsensitive,.diacriticInsensitive,.numeric],range:nil,locale:Locale(identifier:"zh_Hans_CN"))
        }
        return books.enumerated().sorted{lhs,rhs in
            let a=lhs.element,b=rhs.element
            switch self{
            case .title,.author:
                let result=textCompare(self == .title ? a.title:a.author,self == .title ? b.title:b.author)
                if result != .orderedSame{return result == .orderedAscending}
            case .recent,.latest,.manual,.combined:
                func value(_ book:LibraryRecord)->Int{
                    switch self{
                    case .recent:return time(book,"durChapterTime")
                    case .latest:return time(book,"latestChapterTime")
                    case .manual:return time(book,"order")
                    case .combined:return max(time(book,"durChapterTime"),time(book,"latestChapterTime"))
                    default:return 0
                    }
                }
                let x=value(a),y=value(b)
                if x != y{return self == .manual ? x<y:x>y}
            }
            return lhs.offset<rhs.offset
        }.map(\.element)
    }
}


/// The original onlyUpdateRead condition excludes books with unread chapters.
/// Use the actual stored chapter count on iOS.
public enum OriginalShelfReadStatus{
    public static func unread(_ book:LibraryRecord)->Int{
        let total=max(0,book.fields["totalChapterNum"]?.int ?? 0)
        let index=max(0,book.chapterIndex)
        guard total>index else{return 0}
        return total-index-1
    }
}


/// A bounded bridge for the original Android bookGroup.json and bookshelf.json.
/// It maps signed 64-bit membership masks, not URL-based book search or restore.
public struct OriginalShelfGroupDefinition:Sendable,Equatable{
    public let name:String
    public let id:Int64
    public let order:Int
    public let show:Bool
    public let refresh:Bool
    public let onlyRead:Bool
    public let sort:OriginalShelfSort?
}
public struct OriginalShelfGroupImportPlan:Sendable{
    private struct RawGroup:Decodable{
        let groupId:Int64
        let groupName:String
        let order:Int?
        let show:Bool?
        let enableRefresh:Bool?
        let onlyUpdateRead:Bool?
        let bookSort:Int?
    }
    private struct RawBook:Decodable{
        let bookUrl:String
        let group:Int64?
    }
    public let groups:[OriginalShelfGroupDefinition]
    public let memberships:[String:[String]]
    public let unknownMaskBooks:Int
    public static func decode(groupData:Data,bookData:Data)throws->Self{
        guard groupData.count<=2*1024*1024,bookData.count<=16*1024*1024 else{throw CocoaError(.fileReadTooLarge)}
        let decoder=JSONDecoder()
        let raw=try decoder.decode([RawGroup].self,from:groupData)
        let books=try decoder.decode([RawBook].self,from:bookData)
        guard raw.count<=128,books.count<=4096 else{throw CocoaError(.fileReadTooLarge)}
        var known:UInt64=0
        var names=Set<String>()
        var groups:[OriginalShelfGroupDefinition]=[]
        for entry in raw{
            // Negative built-in IDs (-1, -2, …) are filters, not memberships.
            // Int64.min is the one explicit signed high-bit custom ID.
            guard entry.groupId>0 || entry.groupId==Int64.min else{continue}
            let bit=UInt64(bitPattern:entry.groupId)
            let name=entry.groupName.trimmingCharacters(in:.whitespacesAndNewlines)
            guard bit.nonzeroBitCount==1,known & bit==0,!name.isEmpty,
                  name.utf8.count<=256,!name.contains(","),!name.contains("，"),
                  names.insert(name).inserted else{throw CocoaError(.fileReadCorruptFile)}
            known |= bit
            groups.append(OriginalShelfGroupDefinition(name:name,id:entry.groupId,order:entry.order ?? 0,
                show:entry.show ?? true,refresh:entry.enableRefresh ?? true,onlyRead:entry.onlyUpdateRead ?? false,
                sort:OriginalShelfSort(androidCode:entry.bookSort ?? -1)))
        }
        groups.sort{a,b in a.order==b.order ? UInt64(bitPattern:a.id)<UInt64(bitPattern:b.id):a.order<b.order}
        var memberships:[String:[String]]=[:]
        var unknown=0
        for book in books{
            guard !book.bookUrl.isEmpty,book.bookUrl.utf8.count<=8192,memberships[book.bookUrl]==nil else{throw CocoaError(.fileReadCorruptFile)}
            let mask=UInt64(bitPattern:book.group ?? 0)
            if mask & ~known != 0{unknown+=1}
            memberships[book.bookUrl]=groups.filter{mask & UInt64(bitPattern:$0.id) != 0}.map(\.name)
        }
        return Self(groups:groups,memberships:memberships,unknownMaskBooks:unknown)
    }
}
