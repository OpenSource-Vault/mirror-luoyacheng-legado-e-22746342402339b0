import XCTest
import Foundation
import SigmaCore
import StorageCore
final class SwitchBookTests:XCTestCase {
    func testAtomicSwitchAndConflict()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let old=LibraryRecord(fields:["bookUrl":.string("old"),"durChapterPos":.integer(10)])
        let new=LibraryRecord(fields:["bookUrl":.string("new"),"durChapterIndex":.integer(0)])
        func chapter(_ id:String)->ChapterRecord{ChapterRecord(fields:["bookUrl":.string(id),"url":.string("chapter"),"index":.integer(0)])}
        try store.addBookWithChapters(old,chapters:[chapter("old")])
        XCTAssertThrowsError(try store.switchBook(expected:LibraryRecord(fields:["bookUrl":.string("old")]),replacement:new,chapters:[chapter("new")]))
        XCTAssertEqual(try store.books(),[old])
        try store.addBookWithChapters(new,chapters:[chapter("new")])
        XCTAssertThrowsError(try store.switchBook(expected:old,replacement:new,chapters:[chapter("new")]))
        XCTAssertEqual(try store.books().count,2)
        try store.removeBook(id:"new")
        try store.switchBook(expected:old,replacement:new,chapters:[chapter("new")])
        XCTAssertEqual(try store.books(),[new])
        XCTAssertTrue(try store.chapters(bookID:"old").isEmpty)
        XCTAssertEqual(try store.chapters(bookID:"new"),[chapter("new")])
    }
}
