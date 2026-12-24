import XCTest
import Foundation
import SigmaCore
import SourceCore
import StorageCore

final class LibraryTests: XCTestCase {
    func testBookAndChapterTransactions() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SQLiteSourceStore(file: folder.appendingPathComponent("db.sqlite"))
        let book = LibraryRecord(fields: ["bookUrl": .string("b"), "name": .string("书"), "durChapterPos": .integer(42)])
        try store.saveBook(book)
        XCTAssertEqual(try store.books(), [book])
        let a = ChapterRecord(fields: ["bookUrl": .string("b"), "url": .string("a"), "index": .integer(0)])
        let b = ChapterRecord(fields: ["bookUrl": .string("b"), "url": .string("b"), "index": .integer(1)])
        try store.replaceChapters(bookID: "b", chapters: [b,a])
        XCTAssertEqual(try store.chapters(bookID: "b"), [a,b])
        XCTAssertThrowsError(try store.replaceChapters(bookID: "b", chapters: [a,a]))
        XCTAssertEqual(try store.chapters(bookID: "b"), [a,b])
        XCTAssertThrowsError(try store.replaceChapters(bookID: "missing", chapters: []))
        try store.saveBook(book)
        XCTAssertEqual(try store.chapters(bookID: "b"), [a,b])
        try store.removeBook(id: "b")
        XCTAssertEqual(try store.chapters(bookID: "b"), [])
    }
    func testRefreshBookKeepsUserStateAndRejectsStaleSnapshot()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("b"),"name":.string("用户书名"),"origin":.string("s"),"readerShelfGroup":.string("收藏")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("b"),"url":.string("a"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let saved=try store.updateReading(expected:book,position:ReadingPosition(chapterURL:"a",chapterIndex:0,chapterTitle:"一",offset:5),bookmark:nil)
        let updated=LibraryRecord(fields:["bookUrl":.string("b"),"origin":.string("s"),"name":.string("网站书名"),"latestChapterTitle":.string("最新")])
        let moved=ChapterRecord(fields:["bookUrl":.string("b"),"url":.string("a"),"index":.integer(1)])
        XCTAssertThrowsError(try store.replaceChapters(bookID:"b",chapters:[moved],expected:book,refreshed:updated))
        XCTAssertEqual(try store.chapters(bookID:"b"),[chapter])
        let missing = ChapterRecord(fields:["bookUrl":.string("b"),"url":.string("other"),"index":.integer(0)])
        XCTAssertThrowsError(try store.replaceChapters(bookID:"b",chapters:[missing],expected:saved,refreshed:updated))
        XCTAssertEqual(try store.book(id:"b"),saved)
        XCTAssertEqual(try store.chapters(bookID:"b"),[chapter])
        try store.replaceChapters(bookID:"b",chapters:[moved],expected:saved,refreshed:updated)
        let result=try XCTUnwrap(store.book(id:"b"))
        XCTAssertEqual(result.title,"用户书名");XCTAssertEqual(result.shelfGroup,"收藏")
        XCTAssertEqual(result.characterOffset,5);XCTAssertEqual(result.chapterIndex,1)
        XCTAssertEqual(result.fields["latestChapterTitle"],.string("最新"))
    }
    func testIncrementalSourceUpdate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SQLiteSourceStore(file: folder.appendingPathComponent("db.sqlite"))
        let initial = try SourceCodec.decode(Data(#"[{"bookSourceUrl":"a"},{"sourceUrl":"b"}]"#.utf8))
        _ = try store.merge(initial)
        let newer = try SourceCodec.decode(Data(#"[{"bookSourceUrl":"a","bookSourceName":"new"},{"sourceUrl":"c"}]"#.utf8))
        XCTAssertEqual(try store.merge(newer).map(\.url), ["a","b","c"])
        XCTAssertEqual(try store.load().first?.name, "new")
        XCTAssertThrowsError(try SourceCodec.decode(Data(#"{"sourceUrl":"a\u0000b"}"#.utf8)))
    }
}
