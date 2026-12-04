import XCTest
import Foundation
import SigmaCore
import StorageCore

final class BookShelfTests:XCTestCase {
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
