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
