import XCTest
import Foundation
import SigmaCore
import StorageCore
import SourceCore
final class SwitchBookTests:XCTestCase {
    func testStaleSourceRejectsShelfInsertAndSwitch()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","bookSourceName":"before"}"#.utf8))[0]
        _=try store.merge([source])
        let old=LibraryRecord(fields:["bookUrl":.string("old"),"origin":.string("old-origin")])
        let new=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"durChapterIndex":.integer(0)])
        func chapter(_ id:String)->ChapterRecord{ChapterRecord(fields:["bookUrl":.string(id),"url":.string("chapter"),"index":.integer(0)])}
        try store.addBookWithChapters(old,chapters:[chapter(old.id)])
        var fields=source.fields;fields["bookSourceName"] = .string("after")
        let edited=SourceDocument(kind:.book,fields:fields)
        _=try store.merge([edited])
        XCTAssertThrowsError(try store.addBookWithChapters(new,chapters:[chapter(new.id)],expectedSource:source))
        XCTAssertThrowsError(try store.switchBook(expected:old,replacement:new,chapters:[chapter(new.id)],expectedSource:source))
        XCTAssertEqual(try store.books(),[old])
        try store.switchBook(expected:old,replacement:new,chapters:[chapter(new.id)],expectedSource:edited)
        XCTAssertEqual(try store.books(),[new])
    }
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
