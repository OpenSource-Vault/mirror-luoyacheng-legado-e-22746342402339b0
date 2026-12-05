import XCTest
import Foundation
import SigmaCore
import StorageCore

final class BookShelfTests:XCTestCase {
    func testBatchGroupMoveRollsBackAndPreservesFields()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        for id in ["a","b"]{
            let book=LibraryRecord(fields:["bookUrl":.string(id),"name":.string(id),"unknown":.string("keep"),"durChapterPos":.integer(10)])
            let chapter=ChapterRecord(fields:["bookUrl":.string(id),"url":.string("chapter-"+id),"index":.integer(0)])
            try store.addBookWithChapters(book,chapters:[chapter])
        }
        XCTAssertThrowsError(try store.moveShelf(ids:["a","z"],group:"新组"))
        XCTAssertEqual(try store.book(id:"a")?.shelfGroup,"")
        try store.moveShelf(ids:["a","b"],group:" 新组 ")
        for id in ["a","b"]{
            let book=try XCTUnwrap(store.book(id:id))
            XCTAssertEqual(book.shelfGroup,"新组");XCTAssertEqual(book.fields["unknown"],.string("keep"));XCTAssertEqual(book.characterOffset,10)
            XCTAssertEqual(try store.chapters(bookID:id).count,1)
        }
        try store.moveShelf(ids:["a"],group:"")
        XCTAssertEqual(try store.book(id:"a")?.shelfGroup,"")
    }
    func testMultipleGroupsAndLegacyCompatibility()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("a"),"name":.string("书"),"readerShelfGroup":.string("旧组")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("a"),"url":.string("one"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        XCTAssertEqual(book.shelfGroups,["旧组"])
        try store.changeShelfGroups(ids:["a"],groups:["新组","旧组"],change:.add)
        let updated=try XCTUnwrap(store.book(id:"a"))
        XCTAssertEqual(updated.shelfGroups,["旧组","新组"])
        XCTAssertEqual(ShelfQuery.filter([updated],group:"新组"),[updated])
        XCTAssertEqual(ShelfQuery.filter([updated],keyword:"新组"),[updated])
        XCTAssertThrowsError(try store.changeShelfGroups(ids:["a","missing"],groups:["第三组"],change:.add))
        XCTAssertEqual(try store.book(id:"a"),updated)
        try store.changeShelfGroups(ids:["a"],groups:["旧组"],change:.remove)
        XCTAssertEqual(try store.book(id:"a")?.shelfGroups,["新组"])
    }
    func testAtomicInsertAndNoOverwrite()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("original"),"durChapterIndex":.integer(3)])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("chapter"),"title":.string("one"),"index":.integer(0)])
        XCTAssertThrowsError(try store.addBookWithChapters(book,chapters:[]))
        XCTAssertTrue(try store.books().isEmpty)
        try store.addBookWithChapters(book,chapters:[chapter])
        XCTAssertThrowsError(try store.addBookWithChapters(LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("replacement")]),chapters:[chapter]))
        XCTAssertEqual(try store.books(),[book])
        XCTAssertEqual(try store.chapters(bookID:"book"),[chapter])
    }
}
