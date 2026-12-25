// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import ImageIO
import SigmaCore
import SourceCore

enum BackupTable:String,CaseIterable,Codable,Sendable{
    case sources,library_books,library_chapters,local_chapter_text,local_book_assets,offline_jobs,offline_chapters,rss_articles,local_original_epub,local_original_txt,rss_saved_favorites,reader_history,reader_activity
    var query:String{
        switch self{
        case .sources:return "SELECT id,'',position,payload FROM sources ORDER BY position,id"
        case .library_books:return "SELECT id,'',0,payload FROM library_books ORDER BY id"
        case .reader_history,.reader_activity:return "SELECT id,'',0,payload FROM \(rawValue) ORDER BY id"
        case .library_chapters:return "SELECT book_id,url,ordinal,payload FROM library_chapters ORDER BY book_id,ordinal,url"
        case .local_chapter_text,.offline_chapters:return "SELECT book_id,url,0,payload FROM \(rawValue) ORDER BY book_id,url"
        case .local_book_assets:return "SELECT book_id,asset_id,0,payload FROM local_book_assets ORDER BY book_id,asset_id"
        case .offline_jobs:return "SELECT book_id,'',0,payload FROM offline_jobs ORDER BY book_id"
        case .rss_articles,.rss_saved_favorites:return "SELECT source_id,'',0,payload FROM \(rawValue) ORDER BY source_id"
        case .local_original_epub,.local_original_txt:return "SELECT book_id,'',0,payload FROM \(rawValue) ORDER BY book_id"
        }
    }
    var insert:String{
        switch self{
        case .sources:return "INSERT INTO sources(id,position,payload) VALUES(?,?,?)"
        case .library_books:return "INSERT INTO library_books(id,payload) VALUES(?,?)"
        case .reader_history,.reader_activity:return "INSERT INTO \(rawValue)(id,payload) VALUES(?,?)"
        case .library_chapters:return "INSERT INTO library_chapters(book_id,url,ordinal,payload) VALUES(?,?,?,?)"
        case .local_chapter_text,.offline_chapters:return "INSERT INTO \(rawValue)(book_id,url,payload) VALUES(?,?,?)"
        case .local_book_assets:return "INSERT INTO local_book_assets(book_id,asset_id,payload) VALUES(?,?,?)"
        case .offline_jobs:return "INSERT INTO offline_jobs(book_id,payload) VALUES(?,?)"
        case .rss_articles,.rss_saved_favorites:return "INSERT INTO \(rawValue)(source_id,payload) VALUES(?,?)"
        case .local_original_epub,.local_original_txt:return "INSERT INTO \(rawValue)(book_id,payload) VALUES(?,?)"
        }
    }
}
struct BackupRow:Codable,Sendable{
    let table:BackupTable
    let key:String
    let subkey:String
    let ordinal:Int
    let payload:Data
}
public struct BackupSummary:Sendable{
    public let sources:Int
    public let books:Int
    public let chapters:Int
    public let savedBodies:Int
    public let images:Int
    public let articles:Int
    public let bytes:Int
}
public struct BackupPreview:Sendable{
    public let summary:BackupSummary
    public let currentDigest:String
    public let incomingDigest:String
}
public enum BackupError:Error,LocalizedError{
    case invalid,limit,conflict,missing
    public var errorDescription:String?{
        switch self{case .invalid:return "备份损坏、版本不支持或数据关系无效";case .limit:return "备份超出容量或条目限制";case .conflict:return "预览后数据发生变化，请重新预览";case .missing:return "没有恢复前安全副本"}
    }
}
public enum BackupFormat{
    public static let maxBytes=96*1024*1024
    static let maxPayload=64*1024*1024
    static let maxRows=100000
    private static let magic=Data("READER-BACKUP-2\n".utf8)
    private static let legacyMagic=Data("READER-BACKUP-1\n".utf8)
    static func includesActivity(_ data:Data)->Bool{data.starts(with:magic)}
    public static func digest(_ data:Data)->String{SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    static func encode(_ rows:[BackupRow])throws->Data{
        guard rows.count<=maxRows,rows.reduce(0,{$0+$1.payload.count})<=maxPayload else{throw BackupError.limit}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        let payload=try encoder.encode(rows)
        guard payload.count<=maxBytes-magic.count-32 else{throw BackupError.limit}
        return magic+Data(SHA256.hash(data:payload))+payload
    }
    static func decode(_ data:Data)throws->[BackupRow]{
        guard data.count<=maxBytes,data.count>magic.count+32,data.starts(with:magic) || data.starts(with:legacyMagic) else{throw BackupError.invalid}
        let digest=data.dropFirst(magic.count).prefix(32),payload=Data(data.dropFirst(magic.count+32))
        guard Data(digest)==Data(SHA256.hash(data:payload)) else{throw BackupError.invalid}
        let rows=try JSONDecoder().decode([BackupRow].self,from:payload)
        if data.starts(with:legacyMagic),rows.contains(where:{$0.table == .reader_history || $0.table == .reader_activity}){throw BackupError.invalid}
        try validate(rows)
        return rows
    }
    public static func inspect(_ data:Data)throws->BackupSummary{
        let rows=try decode(data)
        return try summary(rows,bytes:data.count)
    }
    static func summary(_ rows:[BackupRow],bytes:Int)throws->BackupSummary{
        var counts:[BackupTable:Int]=[:],articles=0
        for row in rows{counts[row.table,default:0]+=1;if row.table == .rss_articles || row.table == .rss_saved_favorites{articles+=try JSONDecoder().decode([FeedArticle].self,from:row.payload).count}}
        return BackupSummary(sources:counts[.sources,default:0],books:counts[.library_books,default:0],chapters:counts[.library_chapters,default:0],savedBodies:counts[.local_chapter_text,default:0]+counts[.offline_chapters,default:0],images:counts[.local_book_assets,default:0],articles:articles,bytes:bytes)
    }
    private static func validActivityDay(_ value:String)->Bool{
        guard value.range(of:"^[0-9]{4}-[0-9]{2}-[0-9]{2}$",options:.regularExpression) != nil else{return false}
        let parts=value.split(separator:"-")
        guard parts.count==3,let year=Int(parts[0]),let month=Int(parts[1]),let day=Int(parts[2]),
              (1...9999).contains(year),(1...12).contains(month),(1...31).contains(day) else{return false}
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=TimeZone(secondsFromGMT:0)!
        guard let date=calendar.date(from:DateComponents(year:year,month:month,day:day)) else{return false}
        let components=calendar.dateComponents([.year,.month,.day],from:date)
        return components.year==year && components.month==month && components.day==day
    }
    static func validate(_ rows:[BackupRow])throws{
        guard rows.count<=maxRows,rows.reduce(0,{$0+$1.payload.count})<=maxPayload else{throw BackupError.limit}
        func key(_ s:String)->Bool{!s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && s.utf8.count<=16384 && !s.contains("\0")}
        struct Identity:Hashable{let table:BackupTable;let key:String;let sub:String}
        let decoder=JSONDecoder()
        var unique=Set<Identity>(),sources:[String:SourceDocument]=[:],books:[String:LibraryRecord]=[:],chapters:[String:[String:ChapterRecord]]=[:]
        var indices:[String:Set<Int>]=[:],positions=Set<Int>(),bodies:[String:Set<String>]=[:],assets:[String:Set<String>]=[:],bodySize:[String:Int]=[:],assetSize:[String:Int]=[:],rssSize=0,offlineSize=0,feedSources=Set<String>()
        let grouped=Dictionary(grouping:rows,by:\.table)
        for table in BackupTable.allCases{
            for row in grouped[table] ?? []{
                try Task.checkCancellation()
                guard key(row.key),row.ordinal>=0,row.payload.count<=32*1024*1024,
                      unique.insert(Identity(table:table,key:row.key,sub:row.subkey)).inserted else{throw BackupError.invalid}
                let hasSub=[BackupTable.library_chapters,.local_chapter_text,.local_book_assets,.offline_chapters].contains(table)
                guard hasSub ? key(row.subkey):row.subkey.isEmpty else{throw BackupError.invalid}
                if table != .sources && table != .library_chapters && row.ordinal != 0{throw BackupError.invalid}
                switch table{
                case .sources:
                    let docs=try SourceCodec.decode(row.payload)
                    guard docs.count==1,let source=docs.first,source.id==row.key,positions.insert(row.ordinal).inserted else{throw BackupError.invalid}
                    sources[row.key]=source
                case .library_books:
                    let book=try decoder.decode(LibraryRecord.self,from:row.payload)
                    guard book.id==row.key,book.validAnnotations,book.validShelfGroups,book.readingBookmarks.count<=500,book.readingBookmarks.allSatisfy({$0.position.valid && $0.note.utf8.count<=2048}) else{throw BackupError.invalid}
                    books[row.key]=book
                case .reader_history:
                    let entry=try decoder.decode(ReaderHistoryEntry.self,from:row.payload)
                    guard entry.id==row.key,(0...1_000_000_000).contains(entry.seconds),entry.lastRead.timeIntervalSince1970.isFinite,
                          entry.title.utf8.count<=8192,entry.author.utf8.count<=8192,entry.chapter.utf8.count<=8192 else{throw BackupError.invalid}
                case .reader_activity:
                    let entry=try decoder.decode(ReaderActivityEntry.self,from:row.payload)
                    guard entry.id==row.key,key(entry.bookID),(1...1_000_000_000).contains(entry.seconds),entry.lastRead.timeIntervalSince1970.isFinite,
                          entry.title.utf8.count<=8192,entry.author.utf8.count<=8192,
                          validActivityDay(entry.day) else{throw BackupError.invalid}
                case .library_chapters:
                    let chapter=try decoder.decode(ChapterRecord.self,from:row.payload)
                    guard books[row.key] != nil,chapter.bookURL==row.key,chapter.url==row.subkey,chapter.index==row.ordinal,indices[row.key,default:[]].insert(row.ordinal).inserted else{throw BackupError.invalid}
                    chapters[row.key,default:[:]][row.subkey]=chapter
                case .local_chapter_text:
                    let body=try decoder.decode(String.self,from:row.payload)
                    guard books[row.key]?.isLocalBook==true,chapters[row.key]?[row.subkey] != nil,!body.isEmpty,body.utf8.count<=128*1024 else{throw BackupError.invalid}
                    bodies[row.key,default:[]].insert(row.subkey);bodySize[row.key,default:0]+=body.utf8.count
                case .local_book_assets:
                    let data=try decoder.decode(Data.self,from:row.payload)
                    guard books[row.key]?.isLocalEPUB==true,row.subkey.utf8.count<=128,!data.isEmpty,data.count<=1024*1024,
                          let image=CGImageSourceCreateWithData(data as CFData,nil),let type=CGImageSourceGetType(image),type as String=="public.jpeg",
                          let props=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
                          let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
                          w>0,h>0,w<=1400,h<=1400 else{throw BackupError.invalid}
                    assets[row.key,default:[]].insert(row.subkey);assetSize[row.key,default:0]+=data.count
                case .offline_jobs:
                    let job=try decoder.decode(OfflineJob.self,from:row.payload)
                    guard let book=books[row.key],!book.isLocalBook,book.isTextBook,job.bookID==row.key,job.origin==book.origin,job.batch?.isValid != false,!job.urls.isEmpty,job.urls.count<=OfflineJob.maximumChapters,Set(job.urls).count==job.urls.count,job.urls.allSatisfy({url in
                        guard let chapter=chapters[row.key]?[url] else{return false}
                        return chapter.fields["isVip"] != .bool(true) && chapter.fields["isPay"] != .bool(true) && chapter.fields["isVolume"] != .bool(true)
                    }) else{throw BackupError.invalid}
                case .offline_chapters:
                    let item=try decoder.decode(OfflineChapter.self,from:row.payload)
                    guard let book=books[row.key],!book.isLocalBook,book.isTextBook,chapters[row.key]?[row.subkey] != nil,!item.text.isEmpty,item.text.utf8.count<=512*1024,item.title.utf8.count<=8192 else{throw BackupError.invalid}
                    offlineSize+=row.payload.count
                case .local_original_epub:
                    guard books[row.key]?.isLocalEPUB==true,!row.payload.isEmpty,row.payload.count<=32*1024*1024,
                          row.key=="reader-local://epub/"+digest(row.payload) else{throw BackupError.invalid}
                case .local_original_txt:
                    guard books[row.key]?.isLocalText==true,!row.payload.isEmpty,row.payload.count<=16*1024*1024,
                          row.key=="reader-local://txt/"+digest(row.payload) else{throw BackupError.invalid}
                case .rss_articles,.rss_saved_favorites:
                    let articles=try decoder.decode([FeedArticle].self,from:row.payload)
                    guard feedSources.insert(row.key).inserted,
                          (table == .rss_articles ? sources[row.key]?.kind == .rss:articles.allSatisfy(\.favorite)),
                          articles.count<=400,articles.filter(\.favorite).count<=200,Set(articles.map(\.id)).count==articles.count,articles.allSatisfy({$0.valid && $0.sourceID==row.key}),row.payload.count<=8*1024*1024 else{throw BackupError.invalid}
                    rssSize+=row.payload.count
                }
            }
        }
        for (id,book) in books{
            let list=chapters[id] ?? [:]
            if book.isLocalBook{
                guard !list.isEmpty,list.count<=4096,bodies[id]==Set(list.keys),bodySize[id,default:0]<=32*1024*1024 else{throw BackupError.invalid}
            }
            let refs=Set(list.values.flatMap(\.localImageAssets)+(book.localCoverAsset.map{[$0]} ?? []))
            guard refs==assets[id,default:[]],refs.count<=128,assetSize[id,default:0]<=16*1024*1024 else{throw BackupError.invalid}
        }
        guard rssSize<=32*1024*1024,offlineSize<=256*1024*1024 else{throw BackupError.limit}
    }
}
