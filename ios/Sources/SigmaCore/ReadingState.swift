// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Displacement of the viewport from the text line containing the UTF-16
/// anchor, in ten-thousandths of the line height. Signed for paragraph gaps.
public enum ScrollLineOffset {
    public static let bounds = -160_000...160_000

    public static func capture(y: Double, lineY: Double, height: Double) -> Int? {
        guard y.isFinite, lineY.isFinite, height.isFinite, height > 0 else { return nil }
        let scaled = ((y-lineY)/height*10_000).rounded()
        guard scaled.isFinite, let value = Int(exactly:scaled), bounds.contains(value) else { return nil }
        return value
    }

    public static func restored(_ offset:Int?, lineY:Double, height:Double, maximum:Double) -> Double {
        guard lineY.isFinite, maximum.isFinite, maximum > 0 else { return 0 }
        var y = lineY
        if let offset, bounds.contains(offset), height.isFinite, height > 0 {
            y += Double(offset)/10_000 * height
        }
        return min(maximum,max(0,y))
    }
}

public struct ReadingPosition: Codable, Equatable, Sendable {
    public let chapterURL:String
    public let chapterIndex:Int
    public let chapterTitle:String
    public let offset:Int
    public let contentDigest:String?
    // Optional for records and bookmarks saved by earlier versions.
    public let paragraphAnchor:String?
    public let scrollLineOffset:Int?
    public init(chapterURL:String,chapterIndex:Int,chapterTitle:String,offset:Int,contentDigest:String?=nil,paragraphAnchor:String?=nil,scrollLineOffset:Int?=nil) {
        self.chapterURL=chapterURL;self.chapterIndex=chapterIndex;self.chapterTitle=chapterTitle
        self.offset=offset;self.contentDigest=contentDigest;self.paragraphAnchor=paragraphAnchor;self.scrollLineOffset=scrollLineOffset
    }
    public var valid:Bool {
        !chapterURL.isEmpty && chapterURL.utf8.count<=8192 && !chapterURL.contains("\0") &&
        chapterIndex>=0 && (0...524288).contains(offset) && chapterTitle.utf8.count<=8192 &&
        (scrollLineOffset.map{ScrollLineOffset.bounds.contains($0)} ?? true) &&
        (paragraphAnchor.map{$0.utf8.count<=80} ?? true) &&
        (contentDigest.map{$0.utf8.count==64 && $0.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}} ?? true)
    }
}
/// The last few scroll locations of one book. Only adjacent chapter buttons
/// consult this list. Explicit TOC jumps, bookmarks and boundary pulls win.
public struct ScrollChapterHistory:Equatable,Sendable {
    private static let limit=12
    private var positions:[ReadingPosition]=[]
    public init() {}

    fileprivate init(_ field:JSONValue?) {
        guard case .array(let list)=field,list.count<=Self.limit else { return }
        let decoder=JSONDecoder()
        for entry in list.reversed() {
            guard let data=try? JSONEncoder().encode(entry),data.count<=32*1024,
                  let position=try? decoder.decode(ReadingPosition.self,from:data) else { continue }
            remember(position)
        }
    }

    public mutating func remember(_ value:ReadingPosition) {
        positions.removeAll { $0.chapterURL==value.chapterURL }
        guard value.valid,value.contentDigest != nil,let shift=value.scrollLineOffset,
              value.offset>0 || shift != 0 else { return }
        positions.insert(value,at:0)
        if positions.count>Self.limit { positions.removeLast() }
    }

    public func position(for chapter:ChapterRecord) -> ReadingPosition? {
        guard chapter.fields["isVolume"] != .bool(true),
              let value=positions.first(where:{ $0.chapterURL==chapter.url }) else { return nil }
        // Rebuild the metadata from the current directory after a reorder.
        return ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,
                               offset:value.offset,contentDigest:value.contentDigest,
                               paragraphAnchor:value.paragraphAnchor,scrollLineOffset:value.scrollLineOffset)
    }

    fileprivate var encoded:JSONValue? {
        guard !positions.isEmpty,let data=try? JSONEncoder().encode(positions) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self,from:data)
    }
}

public struct ReadingBookmark:Codable,Equatable,Sendable,Identifiable {
    public let id:UUID
    public let position:ReadingPosition
    public let note:String
    public let created:Date
    public init(id:UUID=UUID(),position:ReadingPosition,note:String="",created:Date=Date()){
        self.id=id;self.position=position;self.note=note;self.created=created
    }
}
public struct ReadingAnnotation:Codable,Equatable,Sendable,Identifiable {
    public let id:UUID
    public let position:ReadingPosition
    public let length:Int
    public let quote:String
    public let note:String
    public let created:Date
    public init(id:UUID=UUID(),position:ReadingPosition,length:Int,quote:String,note:String="",created:Date=Date()){
        self.id=id;self.position=position;self.length=length;self.quote=quote;self.note=note;self.created=created
    }
    public var valid:Bool{
        position.valid && position.contentDigest != nil && length>0 && length<=524288-position.offset &&
        quote.utf16.count==length && quote.utf8.count<=4096 && note.utf8.count<=2048
    }
}
public enum BookmarkChange:Sendable {
    case add(ReadingBookmark),remove(UUID),editNote(UUID,String)
    case addAnnotation(ReadingAnnotation),removeAnnotation(UUID),editAnnotation(UUID,String)
}
public enum ReadingStateError:Error {case invalid,limit,conflict}
extension LibraryRecord {
    public var readerPageAnimation:String?{fields["readerPageAnimation"]?.string}
    public func updatingReaderPageAnimation(_ value:String?)throws->LibraryRecord{
        if let value,!["simulation","cover","slide","scroll","none","circularRipple","linearRipple","shatter","fade"].contains(value){throw ReadingStateError.invalid}
        var next=fields;next["readerPageAnimation"]=value.map{.string($0)}
        return LibraryRecord(fields:next)
    }
    public var scrollChapterHistory:ScrollChapterHistory { ScrollChapterHistory(fields["readerScrollReturns"]) }
    public var readingPosition:ReadingPosition? {
        guard let url=fields["readerChapterURL"]?.string,!url.isEmpty else{return nil}
        let value=ReadingPosition(chapterURL:url,chapterIndex:chapterIndex,chapterTitle:fields["durChapterTitle"]?.string ?? "",offset:characterOffset,contentDigest:fields["readerContentDigest"]?.string,paragraphAnchor:fields["readerParagraphAnchor"]?.string,scrollLineOffset:fields["readerScrollLineOffset"]?.int.flatMap{ScrollLineOffset.bounds.contains($0) ? $0:nil})
        return value.valid ? value:nil
    }
    public var readingBookmarks:[ReadingBookmark] {
        guard let raw=fields["readerBookmarks"],let data=try? JSONEncoder().encode(raw),
              let values=try? JSONDecoder().decode([ReadingBookmark].self,from:data) else{return []}
        return values
    }
    public var readingAnnotations:[ReadingAnnotation] {
        guard let raw=fields["readerAnnotations"],let data=try? JSONEncoder().encode(raw),
              let values=try? JSONDecoder().decode([ReadingAnnotation].self,from:data) else{return []}
        return values
    }
    public var validAnnotations:Bool{
        guard let raw=fields["readerAnnotations"] else{return true}
        guard let data=try? JSONEncoder().encode(raw),data.count<=2*1024*1024,
              let values=try? JSONDecoder().decode([ReadingAnnotation].self,from:data),values.count<=200,
              Set(values.map(\.id)).count==values.count else{return false}
        return values.allSatisfy(\.valid)
    }
    public var completedChapterURLs:Set<String>{
        guard case .array(let values)=fields["readerCompletedChapters"],values.count<=OfflineJob.maximumChapters else{return []}
        return Set(values.compactMap(\.string))
    }
    public func updatingReading(position:ReadingPosition?=nil,bookmark:BookmarkChange?=nil,completedChapter:ReadingPosition?=nil)throws->LibraryRecord{
        var next=fields
        if let completedChapter{
            guard completedChapter.valid else{throw ReadingStateError.invalid}
            var completed=completedChapterURLs;completed.insert(completedChapter.chapterURL)
            guard completed.count<=OfflineJob.maximumChapters else{throw ReadingStateError.limit}
            next["readerCompletedChapters"] = .array(completed.sorted().map{.string($0)})
        }
        if let position {
            guard position.valid else{throw ReadingStateError.invalid}
            if fields["readerChapterURL"]?.string != position.chapterURL,let previous=readingPosition,
               previous.scrollLineOffset != nil || fields["readerScrollReturns"] != nil {
                var history=scrollChapterHistory
                history.remember(previous)
                next["readerScrollReturns"]=history.encoded
            }
            next["readerChapterURL"] = .string(position.chapterURL)
            next["durChapterIndex"] = .integer(Int64(position.chapterIndex))
            next["durChapterTitle"] = .string(position.chapterTitle)
            next["durChapterPos"] = .integer(Int64(position.offset))
            next["readerContentDigest"] = position.contentDigest.map{.string($0)}
            next["readerParagraphAnchor"] = position.paragraphAnchor.map{.string($0)}
            next["readerScrollLineOffset"] = position.scrollLineOffset.map{.integer(Int64($0))}
            next["durChapterTime"] = .integer(Int64(Date().timeIntervalSince1970*1000))
        }
        if let bookmark{
            var items=readingBookmarks
            var annotations=readingAnnotations
            var annotationChanged=false
            switch bookmark {
            case .add(let value):
                guard value.position.valid,value.note.utf8.count<=2048 else{throw ReadingStateError.invalid}
                if !items.contains(where:{$0.id==value.id}){items.append(value)}
            case .remove(let id):items.removeAll{$0.id==id}
            case .editNote(let id,let note):
                guard note.utf8.count<=2048 else{throw ReadingStateError.invalid}
                guard let index=items.firstIndex(where:{$0.id==id}) else{throw ReadingStateError.conflict}
                let previous=items[index]
                items[index]=ReadingBookmark(id:previous.id,position:previous.position,note:note,created:previous.created)
            case .addAnnotation(let value):
                guard validAnnotations,value.valid else{throw ReadingStateError.invalid}
                guard !annotations.contains(where:{$0.id==value.id}) else{throw ReadingStateError.conflict}
                annotations.append(value);annotationChanged=true
            case .removeAnnotation(let id):
                guard validAnnotations else{throw ReadingStateError.invalid}
                annotations.removeAll{$0.id==id};annotationChanged=true
            case .editAnnotation(let id,let note):
                guard validAnnotations,note.utf8.count<=2048 else{throw ReadingStateError.invalid}
                guard let index=annotations.firstIndex(where:{$0.id==id}) else{throw ReadingStateError.conflict}
                let old=annotations[index]
                annotations[index]=ReadingAnnotation(id:old.id,position:old.position,length:old.length,quote:old.quote,note:note,created:old.created)
                annotationChanged=true
            }
            if annotationChanged{
                guard annotations.count<=200 else{throw ReadingStateError.limit}
                next["readerAnnotations"]=try JSONDecoder().decode(JSONValue.self,from:JSONEncoder().encode(annotations))
                guard LibraryRecord(fields:next).validAnnotations else{throw ReadingStateError.limit}
            }else{
                guard items.count<=500 else{throw ReadingStateError.limit}
                next["readerBookmarks"]=try JSONDecoder().decode(JSONValue.self,from:JSONEncoder().encode(items))
            }
        }
        return LibraryRecord(fields:next)
    }
}

public struct ArchivedReadingNote:Equatable,Sendable,Identifiable{
    public let id:String
    public let origin:String
    public let position:ReadingPosition
    public let quote:String
    public let note:String
}
extension LibraryRecord{
    /// Inert, read-only archive; never reanchor notes to unrelated editions.
    public var archivedReadingNotes:[ArchivedReadingNote]{
        var results:[ArchivedReadingNote]=[]
        for (field,key) in [("readerArchivedBookmarks","bookmarks"),("readerArchivedAnnotations","annotations")]{
            guard case .array(let entries)=fields[field],entries.count<=32 else{continue}
            for (index,entry) in entries.enumerated(){
                guard case .object(let object)=entry,let raw=object[key],
                      let data=try? JSONEncoder().encode(raw),data.count<=2*1024*1024 else{continue}
                let origin=object["origin"]?.string ?? ""
                if key=="bookmarks",let values=try? JSONDecoder().decode([ReadingBookmark].self,from:data),values.count<=500{
                    for (i,item) in values.enumerated() where item.position.valid && item.note.utf8.count<=2048{
                        results.append(ArchivedReadingNote(id:"\(key)-\(index)-\(i)",origin:origin,position:item.position,quote:"",note:item.note))
                    }
                }else if key=="annotations",let values=try? JSONDecoder().decode([ReadingAnnotation].self,from:data),values.count<=200{
                    for (i,item) in values.enumerated() where item.valid{
                        results.append(ArchivedReadingNote(id:"\(key)-\(index)-\(i)",origin:origin,position:item.position,quote:item.quote,note:item.note))
                    }
                }
            }
        }
        return results
    }
}

/// Reanchor only exact, unique quotations in an explicitly selected chapter.
/// Keep the original archived note intact; a title match alone is insufficient.
public enum AnnotationMigration{
    /// A bookmark without a quote can only preserve its exact offset when the
    /// entire current rendered chapter has the same digest and the same title.
    public static func bookmark(_ item:ArchivedReadingNote,text:String,chapter:ChapterRecord,digest:String)->ReadingBookmark?{
        guard item.quote.isEmpty,item.position.contentDigest==digest,!digest.isEmpty,
              item.position.chapterTitle==chapter.title,text.utf8.count<=512*1024 else{return nil}
        let ns=text as NSString,offset=item.position.offset
        guard offset>=0,offset<=ns.length else{return nil}
        if offset<ns.length,ns.rangeOfComposedCharacterSequence(at:offset).location != offset{return nil}
        let position=ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:offset,contentDigest:digest)
        guard position.valid,item.note.utf8.count<=2048 else{return nil}
        return ReadingBookmark(position:position,note:item.note)
    }
    public static func candidate(_ item:ArchivedReadingNote,text:String,chapter:ChapterRecord,digest:String)throws->ReadingAnnotation?{
        guard !item.quote.isEmpty,item.quote.utf8.count<=4096,text.utf8.count<=512*1024 else{return nil}
        let ns=text as NSString
        let first=ns.range(of:item.quote,options:.literal)
        guard first.location != NSNotFound,first.length>0,ns.rangeOfComposedCharacterSequences(for:first)==first else{return nil}
        // Start one code unit after the match starts to detect overlapping repeats.
        let start=first.location+1
        if start<ns.length,ns.range(of:item.quote,options:.literal,range:NSRange(location:start,length:ns.length-start)).location != NSNotFound{return nil}
        let position=ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:first.location,contentDigest:digest)
        let annotation=ReadingAnnotation(position:position,length:first.length,quote:item.quote,note:item.note)
        return annotation.valid ? annotation:nil
    }
}

/// Local reading history is independent of shelf ownership and contains only display metadata.
public struct ReaderHistoryEntry:Codable,Equatable,Sendable,Identifiable{
    public let id:String
    public let title:String
    public let author:String
    public let chapter:String
    public let lastRead:Date
    public let seconds:Int
    public init(id:String,title:String,author:String,chapter:String,lastRead:Date,seconds:Int){
        self.id=id;self.title=title;self.author=author;self.chapter=chapter;self.lastRead=lastRead;self.seconds=seconds
    }
}
