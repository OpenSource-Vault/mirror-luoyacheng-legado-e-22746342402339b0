import XCTest
import Foundation
import SigmaCore
import StorageCore

final class ReadingStateTests:XCTestCase{
    func testSaveResumeAndBookmarkConflict()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"customTag":.string("keep")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("one"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let position=ReadingPosition(chapterURL:"one",chapterIndex:0,chapterTitle:"一",offset:42)
        let bookmark=ReadingBookmark(position:position,note:"记录")
        let updated=try store.updateReading(expected:book,position:position,bookmark:.add(bookmark))
        XCTAssertEqual(updated.readingPosition,position)
        XCTAssertEqual(updated.readingBookmarks,[bookmark])
        XCTAssertEqual(updated.fields["customTag"],.string("keep"))
        XCTAssertEqual(try SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite")).book(id:"book"),updated)
        XCTAssertThrowsError(try store.updateReading(expected:book,position:position,bookmark:nil))
        let removed=try store.updateReading(expected:updated,position:nil,bookmark:.remove(bookmark.id))
        XCTAssertTrue(removed.readingBookmarks.isEmpty)
        XCTAssertEqual(removed.readingPosition,position)
    }
    func testInvalidChapterAndDeletedBook()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book")])
        try store.addBookWithChapters(book,chapters:[ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("one"),"index":.integer(0)])])
        let wrong=ReadingPosition(chapterURL:"wrong",chapterIndex:0,chapterTitle:"一",offset:42)
        XCTAssertThrowsError(try store.updateReading(expected:book,position:wrong,bookmark:nil))
        XCTAssertEqual(try store.book(id:"book"),book)
        try store.removeBook(id:"book")
        XCTAssertThrowsError(try store.updateReading(expected:book,position:wrong,bookmark:nil))
        XCTAssertNil(try store.book(id:"book"))
    }
}
