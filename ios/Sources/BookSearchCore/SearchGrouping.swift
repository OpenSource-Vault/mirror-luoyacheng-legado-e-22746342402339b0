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
    /// A unique normalized chapter title is a suggestion only, not proof of equivalent content.
    public static func suggestedChapter(previous:LibraryRecord,oldChapters:[ChapterRecord],newChapters:[ChapterRecord])->Int? {
        let title=previous.fields["durChapterTitle"]?.string ?? oldChapters.first(where:{$0.index==previous.chapterIndex})?.title ?? ""
        let normalized=SearchGrouping.normalized(title)
        guard !normalized.isEmpty else{return nil}
        let matches=newChapters.filter{SearchGrouping.normalized($0.title)==normalized}
        return matches.count==1 ? matches[0].index:nil
    }
    public static func replacement(previous:LibraryRecord,detail:BookDetail,selectedIndex:Int)throws->LibraryRecord {
        guard previous.isTextBook,detail.book.isTextBook,previous.id != detail.book.id,previous.origin != detail.book.origin,
              SearchGrouping.sameBook(title:previous.title,author:previous.author,otherTitle:detail.book.title,otherAuthor:detail.book.author),
              let chapter=detail.chapters.first(where:{$0.index==selectedIndex}) else {throw SearchFailure.invalidResponse}
        var fields=detail.book.fields
        for key in ["group","readerShelfGroup","readerShelfGroups","customTag","customCoverUrl","customIntro","order","readConfig","canUpdate"] {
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
        fields.removeValue(forKey:"readerAnnotations")
        fields["readerChapterURL"] = .string(chapter.url)
        fields["durChapterIndex"] = .integer(Int64(chapter.index))
        fields["durChapterTitle"] = .string(chapter.title)
        fields["durChapterPos"] = .integer(0)
        if let time=previous.fields["durChapterTime"]{fields["durChapterTime"]=time}
        return LibraryRecord(fields:fields)
    }
}
