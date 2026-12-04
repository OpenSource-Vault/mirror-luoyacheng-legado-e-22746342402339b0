import XCTest
import Foundation
import SigmaCore
import StorageCore

final class ReaderAnnotationTests:XCTestCase{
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
