import XCTest
import Foundation
import SigmaCore
import StorageCore

final class ReaderAnnotationTests:XCTestCase{
    func testUniqueQuoteMigration()throws{
        let position=ReadingPosition(chapterURL:"old",chapterIndex:0,chapterTitle:"一",offset:0,contentDigest:String(repeating:"a",count:64))
        let old=ReadingAnnotation(position:position,length:2,quote:"正文",note:"笔记")
        let raw=try JSONDecoder().decode(JSONValue.self,from:JSONEncoder().encode([old]))
        let book=LibraryRecord(fields:["bookUrl":.string("new"),"readerArchivedAnnotations":.array([.object(["origin":.string("old"),"annotations":raw])])])
        let item=try XCTUnwrap(book.archivedReadingNotes.first)
        let chapter=ChapterRecord(fields:["bookUrl":.string("new"),"url":.string("next"),"index":.integer(2),"title":.string("新章")])
        let digest=String(repeating:"b",count:64)
        let result=try XCTUnwrap(AnnotationMigration.candidate(item,text:"😀正文结尾",chapter:chapter,digest:digest))
        XCTAssertEqual(result.position.offset,2)
        XCTAssertEqual(result.note,"笔记")
        XCTAssertNil(try AnnotationMigration.candidate(item,text:"正文正文",chapter:chapter,digest:digest))
        XCTAssertNil(try AnnotationMigration.candidate(item,text:"无匹配",chapter:chapter,digest:digest))
    }
    func testExactBookmarkMigration()throws{
        let digest=String(repeating:"a",count:64)
        let old=ReadingBookmark(position:ReadingPosition(chapterURL:"old",chapterIndex:0,chapterTitle:"一",offset:2,contentDigest:digest),note:"备注")
        let raw=try JSONDecoder().decode(JSONValue.self,from:JSONEncoder().encode([old]))
        let book=LibraryRecord(fields:["bookUrl":.string("new"),"readerArchivedBookmarks":.array([.object(["origin":.string("old"),"bookmarks":raw])])])
        let item=try XCTUnwrap(book.archivedReadingNotes.first)
        let chapter=ChapterRecord(fields:["bookUrl":.string("new"),"url":.string("new-chapter"),"index":.integer(1),"title":.string("一")])
        let match=try XCTUnwrap(AnnotationMigration.bookmark(item,text:"😀文字",chapter:chapter,digest:digest))
        XCTAssertEqual(match.position.offset,2)
        XCTAssertEqual(match.note,"备注")
        XCTAssertNil(AnnotationMigration.bookmark(item,text:"😀文字",chapter:chapter,digest:String(repeating:"b",count:64)))
    }
    func testAnnotationPersistenceAndValidation()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let book=LibraryRecord(fields:["bookUrl":.string("book")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("one"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let position=ReadingPosition(chapterURL:"one",chapterIndex:0,chapterTitle:"一",offset:2,contentDigest:String(repeating:"a",count:64))
        let item=ReadingAnnotation(position:position,length:3,quote:"😀字",note:"初稿")
        XCTAssertTrue(item.valid)
        let updated=try store.updateReading(expected:book,position:nil,bookmark:.addAnnotation(item))
        XCTAssertEqual(updated.readingAnnotations,[item])
        XCTAssertTrue(updated.readingBookmarks.isEmpty)
        XCTAssertEqual(try store.book(id:book.id),updated)
        XCTAssertThrowsError(try store.updateReading(expected:updated,position:nil,bookmark:.addAnnotation(item)))
        let invalid=ReadingAnnotation(position:position,length:1,quote:"😀字")
        XCTAssertThrowsError(try store.updateReading(expected:updated,position:nil,bookmark:.addAnnotation(invalid)))
        let edited=try store.updateReading(expected:updated,position:nil,bookmark:.editAnnotation(item.id,"新备注"))
        XCTAssertEqual(edited.readingAnnotations.first?.note,"新备注")
        XCTAssertEqual(edited.readingAnnotations.first?.position,position)
        XCTAssertEqual(edited.readingAnnotations.first?.created,item.created)
        let removed=try store.updateReading(expected:edited,position:nil,bookmark:.removeAnnotation(item.id))
        XCTAssertTrue(removed.readingAnnotations.isEmpty)
    }
}
