import XCTest
import Foundation
import DiagnosticsCore
import StorageCore
import SigmaCore
final class DiagnosticsTests:XCTestCase{
    func testBoundedJournal()async throws{
        let journal=DiagnosticsJournal(capacity:2)
        await journal.record(.startupOK)
        await journal.record(.backupFailed)
        await journal.record(.cacheClearOK)
        let values=await journal.snapshot()
        XCTAssertEqual(values.map(\.event),[.backupFailed,.cacheClearOK])
        let report=await journal.report()
        XCTAssertFalse(report.contains("startupOK"))
        XCTAssertTrue(report.contains("backupFailed"))
        await journal.clear()
        let empty=await journal.snapshot();XCTAssertTrue(empty.isEmpty)
    }
    func testCacheInspection()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        try Data(repeating:1,count:42).write(to:folder.appendingPathComponent(String(repeating:"a",count:64)+".json"))
        try Data(repeating:2,count:100).write(to:folder.appendingPathComponent("other.json"))
        XCTAssertEqual(try CacheInspection.usage(folder:folder,suffix:"json"),42)
        XCTAssertEqual(try CacheInspection.usage(folder:folder,suffix:"jpg"),0)
    }
    func testPermanentUsage()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let book=LibraryRecord(fields:["bookUrl":.string("reader-local://txt/hash"),"origin":.string("reader-local-txt"),"readerLocalFormat":.string("txt"),"name":.string("书")])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("chapter"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter],localBodies:["chapter":"正文"])
        let usage=try store.storageUsage()
        XCTAssertEqual(usage.books,1);XCTAssertEqual(usage.localBodies,1)
        XCTAssertGreaterThan(usage.localBytes,0);XCTAssertEqual(usage.offlineBytes,0)
        XCTAssertGreaterThan(usage.databaseBytes,0)
    }
}
