// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import SourceCore
import NetworkCore

public enum SearchResultSort:String,CaseIterable,Sendable {case relevance,sourceCount,title}
public struct SearchGroup:Identifiable,Sendable {
    public let id:String
    public let editions:[SearchHit]
    public var primary:SearchHit {editions[0]}
}
public enum SearchGrouping {
    /// Conservative identity: normalized title AND nonempty author. No fuzzy title-only merge.
    public static func normalized(_ text:String)->String {
        text.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .split(whereSeparator:\.isWhitespace).joined(separator:" ")
    }
    public static func sameBook(title:String,author:String,otherTitle:String,otherAuthor:String)->Bool {
        let title=normalized(title),author=normalized(author)
        return !title.isEmpty && !author.isEmpty && title==normalized(otherTitle) && author==normalized(otherAuthor)
    }
    public static func readableEditions(_ group:SearchGroup,sources:[SourceDocument],
        permissions:[String:SearchPermission],issuer:SourceAuthorizationStore,limit:Int=3)->[SearchHit]{
        let byID=Dictionary(sources.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        guard let first=group.editions.first,let media=byID[first.sourceID]?.bookType else{return []}
        var seen=Set<String>()
        let candidates=group.editions.filter{hit in
            guard hit.id==first.id || sameBook(title:first.name,author:first.author,otherTitle:hit.name,otherAuthor:hit.author),
                  let source=byID[hit.sourceID],source.bookType==media,
                  let permission=permissions[hit.sourceID],permission.isReusable(for:source,issuer:issuer),
                  permission.origin.allows(hit.bookURL) else{return false}
            return seen.insert(hit.sourceID).inserted
        }
        return Array(candidates.prefix(max(0,min(limit,3))))
    }
    public static func groups(_ hits:[SearchHit],keyword:String="",sort:SearchResultSort = .relevance,priorities:[String:Int]=[:])->[SearchGroup] {
        var bucket:[String:[SearchHit]]=[:],seen=Set<String>()
        for hit in hits where seen.insert(hit.id).inserted {
            let title=normalized(hit.name),author=normalized(hit.author)
            let key=title.isEmpty || author.isEmpty ? "unique:"+hit.id : "match:\(title.utf8.count):\(title)\(author)"
            bucket[key,default:[]].append(hit)
        }
        let groups=bucket.map{key,hits in
            SearchGroup(id:key,editions:hits.sorted{
                let a=priorities[$0.sourceID] ?? 0,b=priorities[$1.sourceID] ?? 0
                return a==b ? $0.id<$1.id : a<b
            })
        }
        let term=normalized(keyword)
        func score(_ hit:SearchHit)->Int {
            if term.isEmpty{return 0}
            let title=normalized(hit.name),author=normalized(hit.author)
            if title==term{return 4};if author==term{return 3}
            if title.contains(term){return 2};if author.contains(term){return 1};return 0
        }
        return groups.sorted{
            switch sort {
            case .relevance: if score($0.primary) != score($1.primary){return score($0.primary)>score($1.primary)}
            case .sourceCount:
                let a=Set($0.editions.map(\.sourceID)).count,b=Set($1.editions.map(\.sourceID)).count
                if a != b{return a>b}
            case .title:break
            }
            let order=$0.primary.name.localizedStandardCompare($1.primary.name)
            return order == .orderedSame ? $0.id<$1.id : order == .orderedAscending
        }
    }
}
public enum SourceSwitch {
    // Match identity conservatively: ignore typographic decoration, not substantive title suffixes.
    private static func identity(_ raw:String)->String{
        raw.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .unicodeScalars.filter{CharacterSet.alphanumerics.contains($0)}.map(String.init).joined()
    }
    private static func authorIdentity(_ raw:String)->String{
        var value=identity(raw)
        for prefix in ["作者","author"] where value.hasPrefix(prefix) && value.count>prefix.count{value=String(value.dropFirst(prefix.count));break}
        for suffix in ["编著","著"] where value.hasSuffix(suffix) && value.count>suffix.count{value=String(value.dropLast(suffix.count));break}
        return value
    }
    public static func matchesBook(title:String,author:String,otherTitle:String,otherAuthor:String)->Bool{
        let name=identity(title),writer=authorIdentity(author)
        let unknown:Set<String>=["","未知","未知作者","佚名","不详","unknown","anonymous"]
        let candidate=authorIdentity(otherAuthor)
        return !name.isEmpty && name==identity(otherTitle) && !unknown.contains(writer) && writer==candidate
    }
    public static func requiresAuthorConfirmation(title:String, author:String, otherTitle:String, otherAuthor:String) -> Bool {
        let unknown:Set<String> = ["","未知","未知作者","佚名","不详","unknown","anonymous"]
        return !identity(title).isEmpty && identity(title) == identity(otherTitle)
            && (unknown.contains(authorIdentity(author)) || unknown.contains(authorIdentity(otherAuthor)))
    }
    public static func isReadable(_ chapter:ChapterRecord)->Bool{
        chapter.fields["isVolume"] != .bool(true) && chapter.fields["isVip"] != .bool(true) && chapter.fields["isPay"] != .bool(true)
    }
    public static func catalogCoverage(old:[ChapterRecord],new:[ChapterRecord])->Bool{
        let oldCount=old.filter{$0.fields["isVolume"] != .bool(true)}.count
        let newCount=new.filter{$0.fields["isVolume"] != .bool(true)}.count
        return newCount>0 && (oldCount==0 || newCount*5>=oldCount*4)
    }
    private static func chapterIdentity(_ raw:String)->String{
        let value=raw.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))
        let pattern = #"^\s*(?:第\s*([0-9]{1,6}|[零〇一二两三四五六七八九十百千]{1,8})\s*[章回节話话]|chapter\s*([0-9]{1,6}))[\s:：、.．\-—]*"#
        guard let regex=try? NSRegularExpression(pattern:pattern),let match=regex.firstMatch(in:value,range:NSRange(value.startIndex...,in:value)),let span=Range(match.range,in:value) else{return identity(value)}
        let token=(1...2).compactMap{Range(match.range(at:$0),in:value).map{String(value[$0])}}.first ?? ""
        let digits:[Character:Int]=["零":0,"〇":0,"一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9]
        let units:[Character:Int]=["十":10,"百":100,"千":1000]
        var sum=0,part=0,valid=true
        if token.allSatisfy({digits[$0] != nil}){
            for c in token{part=part*10+(digits[c] ?? 0)}
        }else{
            for c in token{
                if let d=digits[c]{part=d}else if let u=units[c]{sum+=max(1,part)*u;part=0}else{valid=false}
            }
        }
        guard let number=Int(token) ?? (valid && !token.isEmpty ? sum+part:nil) else{return identity(value)}
        return "chapter:\(number):"+identity(String(value[span.upperBound...]))
    }
    private static func location(_ raw: String) -> (volume:String?, chapter:String) {
        let value = raw.folding(options: .widthInsensitive, locale: Locale(identifier: "zh_CN"))
        let pattern = #"^\s*第\s*([0-9]{1,6}|[零〇一二两三四五六七八九十百千]{1,8})\s*卷(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let number = Range(match.range(at: 1), in: value), let rest = Range(match.range(at: 2), in: value)
        else { return (nil, chapterIdentity(value)) }
        let suffix = String(value[rest])
        let start = suffix.range(of: #"第\s*[0-9零〇一二两三四五六七八九十百千]+\s*[章回节話话]"#, options: .regularExpression)?.lowerBound ?? suffix.endIndex
        let volume = chapterIdentity("第" + value[number] + "章") + identity(String(suffix[..<start]))
        return (volume, chapterIdentity(String(suffix[start...])))
    }
    /// Do not guess by relative chapter index. Duplicate matches require user selection.
    public static func suggestedChapter(previous:LibraryRecord,oldChapters:[ChapterRecord],newChapters:[ChapterRecord])->Int? {
        let title=previous.readingPosition?.chapterTitle ?? previous.fields["durChapterTitle"]?.string ?? oldChapters.first(where:{$0.index==previous.chapterIndex})?.title ?? ""
        let previousLocation = location(title)
        guard !previousLocation.chapter.isEmpty else { return nil }
        let heading = oldChapters.last { $0.index < previous.chapterIndex && $0.fields["isVolume"] == .bool(true) }
        let currentVolume = previousLocation.volume ?? heading.map { location($0.title).volume ?? identity($0.title) }
        var volume: String?
        var match: Int?
        for chapter in newChapters {
            let candidate = location(chapter.title)
            if chapter.fields["isVolume"] == .bool(true) {
                volume = candidate.volume ?? identity(chapter.title)
                continue
            }
            guard isReadable(chapter), candidate.chapter == previousLocation.chapter else { continue }
            if let currentVolume, let target = candidate.volume ?? volume, currentVolume != target { continue }
            guard match == nil else { return nil }
            match = chapter.index
        }
        return match
    }
    public static func replacement(previous:LibraryRecord,detail:BookDetail,selectedIndex:Int,confirmUnknownAuthor:Bool=false)throws->LibraryRecord {
        guard previous.isTextBook,detail.book.isTextBook,previous.id != detail.book.id,previous.origin != detail.book.origin,
              matchesBook(title:previous.title,author:previous.author,otherTitle:detail.book.title,otherAuthor:detail.book.author)
                || (confirmUnknownAuthor && requiresAuthorConfirmation(title:previous.title,author:previous.author,otherTitle:detail.book.title,otherAuthor:detail.book.author)),
              let chapter=detail.chapters.first(where:{$0.index==selectedIndex && isReadable($0)}) else {throw SearchFailure.invalidResponse}
        var fields=detail.book.fields
        for key in ["group","readerShelfGroup","readerShelfGroups","customTag","customCoverUrl","readerCoverOverride","customIntro","order","readConfig","canUpdate"] {
            if let value=previous.fields[key]{fields[key]=value}
        }
        // Character offsets are not transferable across editions; preserve the old
        // location as an explicit snapshot and start the selected chapter at zero.
        fields["readerPreviousPosition"] = .object(["bookUrl":.string(previous.id),"origin":.string(previous.origin ?? ""),
            "chapterIndex":.integer(Int64(previous.chapterIndex)),"characterOffset":.integer(Int64(previous.characterOffset)),
            "chapterTitle":previous.fields["durChapterTitle"] ?? .null])
        // Preserve old bookmarks as an inert source-specific archive; do not map them to unrelated text.
        if let archive=previous.fields["readerArchivedBookmarks"]{fields["readerArchivedBookmarks"]=archive}
        if !previous.readingBookmarks.isEmpty {
            var entries:[JSONValue]=[]
            if case .array(let old)=fields["readerArchivedBookmarks"]{entries=old}
            entries.append(.object(["bookUrl":.string(previous.id),"origin":.string(previous.origin ?? ""),"bookmarks":previous.fields["readerBookmarks"] ?? .array([])]))
            guard entries.count<=32 else{throw SearchFailure.limit}
            fields["readerArchivedBookmarks"] = .array(entries)
        }
        // Annotations are edition-specific. Preserve the original text and
        // digest in an inert archive rather than assigning it to another source.
        guard previous.validAnnotations else{throw SearchFailure.invalidResponse}
        if let archive=previous.fields["readerArchivedAnnotations"]{fields["readerArchivedAnnotations"]=archive}
        if !previous.readingAnnotations.isEmpty{
            var entries:[JSONValue]=[]
            if case .array(let old)=fields["readerArchivedAnnotations"]{entries=old}
            entries.append(.object(["bookUrl":.string(previous.id),"origin":.string(previous.origin ?? ""),"annotations":previous.fields["readerAnnotations"] ?? .array([])]))
            guard entries.count<=32,try JSONEncoder().encode(JSONValue.array(entries)).count<=2*1024*1024 else{throw SearchFailure.limit}
            fields["readerArchivedAnnotations"] = .array(entries)
        }
        for key in ["readerAnnotations","readerBookmarks","readerContentDigest","readerParagraphAnchor","readerScrollLineOffset","readerScrollReturns","readerCompletedChapters"]{
            fields.removeValue(forKey:key)
        }
        fields["readerChapterURL"] = .string(chapter.url)
        fields["durChapterIndex"] = .integer(Int64(chapter.index))
        fields["durChapterTitle"] = .string(chapter.title)
        fields["durChapterPos"] = .integer(0)
        if let time=previous.fields["durChapterTime"]{fields["durChapterTime"]=time}
        return LibraryRecord(fields:fields)
    }
}
