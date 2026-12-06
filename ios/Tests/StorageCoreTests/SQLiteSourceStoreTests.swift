import XCTest
import Foundation
import SourceCore
import SigmaCore
import StorageCore

final class SQLiteSourceStoreTests: XCTestCase {
    /// Optional local private fixture. Never commit user-provided source code or tokens.
    func testPrivate464SourceFixture()async throws{
        guard let path=ProcessInfo.processInfo.environment["READER_PRIVATE_SOURCE_FIXTURE"],!path.isEmpty else{throw XCTSkip("Private fixture not supplied")}
        let file=URL(fileURLWithPath:path)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let db=folder.appendingPathComponent("db.sqlite")
        let repository=SourceRepository(store:SQLiteSourceStore(file:db))
        guard case .documents(let incoming)=try await repository.readSourcePayload(file) else{return XCTFail("Expected source documents")}
        XCTAssertEqual(incoming.count,464)
        XCTAssertEqual(Set(incoming.map(\.id)).count,464)
        let preview=try OriginalSourceImport(incoming:incoming,current:[],kind:.book)
        XCTAssertEqual(preview.initiallySelected.count,464)
        let docs=try preview.selected(preview.initiallySelected,keepName:false,keepGroup:false,keepEnable:false)
        let imported=try await repository.importPreview(docs,mode:.replaceExisting)
        XCTAssertEqual(imported.inserted,464)
        XCTAssertEqual(try SQLiteSourceStore(file:db).load(),incoming)
        let again=try await repository.importPreview(docs,mode:.keepExisting)
        XCTAssertEqual(again.skipped,464)
        XCTAssertEqual(try SQLiteSourceStore(file:db).load(),incoming)
    }

    func testMixedLocalFilePreviewAndAtomicReimport()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("混合来源.json")
        let db=folder.appendingPathComponent("sources.sqlite")
        let raw=Data(#"[{"bookSourceUrl":"a","bookSourceName":"book","unknown":{"keep":true}},{"sourceUrl":"a","sourceName":"rss"},{"bookSourceUrl":"a","bookSourceName":"latest","bookSourceGroup":"小说"}]"#.utf8)
        try (Data([0xef,0xbb,0xbf])+raw).write(to:file)
        let repository=SourceRepository(store:SQLiteSourceStore(file:db))
        guard case .documents(let docs)=try await repository.readSourcePayload(file) else{return XCTFail("local file")}
        let preview=try await repository.previewSourceDocuments(docs,kind:nil)
        XCTAssertEqual(preview.duplicateCount,1)
        XCTAssertEqual(preview.initiallySelected.count,2)
        let selected=try preview.selected(preview.initiallySelected,keepName:false,keepGroup:false,keepEnable:false)
        let result=try await repository.importPreview(selected,mode:.replaceExisting,previewRows:preview.rows)
        XCTAssertEqual(result.inserted,2)
        XCTAssertEqual(try SQLiteSourceStore(file:db).load(),selected)
        let again=try await repository.previewSourceDocuments(docs,kind:nil)
        XCTAssertTrue(again.initiallySelected.isEmpty)
        let repeated=try again.selected(Set(again.rows.map(\.id)),keepName:false,keepGroup:false,keepEnable:false)
        let saved=try await repository.importPreview(repeated,mode:.replaceExisting,previewRows:again.rows)
        XCTAssertEqual(saved.inserted,0)
        XCTAssertEqual(saved.replaced,0)
        XCTAssertEqual(saved.skipped,2)
        XCTAssertEqual(try SQLiteSourceStore(file:db).load(),selected)
    }
    func testPreviewConflictRollsBackWholeSelectionAndReadback()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let repository=SourceRepository(store:store)
        func source(_ id:String,_ name:String)->SourceDocument{
            SourceDocument(kind:.book,fields:["bookSourceUrl":.string(id),"bookSourceName":.string(name)])
        }
        let old=source("existing","旧"),changed=source("existing","后台更新"),incoming=source("existing","导入"),new=source("new","新增")
        _ = try store.merge([old])
        let preview=try OriginalSourceImport(incoming:[incoming,new],current:store.load(),kind:.book)
        _ = try store.merge([changed])
        do{
            _ = try await repository.importPreview([incoming,new],mode:.replaceExisting,previewRows:preview.rows)
            XCTFail("Stale preview must fail")
        }catch SourceEditError.conflict{}
        XCTAssertEqual(try store.load(),[changed])
        let refreshed=try OriginalSourceImport(incoming:[incoming,new],current:store.load(),kind:.book)
        let result=try await repository.importPreview([incoming,new],mode:.replaceExisting,previewRows:refreshed.rows)
        XCTAssertEqual(result.inserted,1)
        XCTAssertEqual(result.replaced,1)
        XCTAssertEqual(result.records,try store.load())
        XCTAssertEqual(result.records,[incoming,new])
    }

    func testLargeFilePreviewCommitAndReopen()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("书源大全7.5.json"),db=folder.appendingPathComponent("db.sqlite")
        let records=(0..<464).map{index in
            let url=index==0 ? "整理合集":"https://example.test/\(index)"
            return SourceDocument(kind:.book,fields:["bookSourceUrl":.string(url),"bookSourceName":.string("源\(index)"),"bookSourceType":.integer(Int64(index%5)),"jsLib":.string(String(repeating:"a",count:index<3 ? 272000:13000))])
        }
        try SourceCodec.encode(records).write(to:file)
        let repository=SourceRepository(store:SQLiteSourceStore(file:db))
        guard case .documents(let incoming)=try await repository.readSourcePayload(file) else{return XCTFail("file")}
        let preview=try OriginalSourceImport(incoming:incoming,current:[],kind:.book)
        XCTAssertEqual(preview.initiallySelected.count,464)
        let selected=try preview.selected(preview.initiallySelected,keepName:false,keepGroup:false,keepEnable:false)
        let imported=try await repository.importPreview(selected,mode:.replaceExisting)
        XCTAssertEqual(imported.inserted,464)
        XCTAssertEqual(try SQLiteSourceStore(file:db).load(),records)
    }
    func testShelfRefreshFailureOnlyChangesCurrentBookAndClearsOnSuccess() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let db=SQLiteSourceStore(file:folder.appendingPathComponent("shelf.sqlite"))
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test"),"bookSourceName":.string("示例")])
        _ = try db.merge([source])
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"name":.string("测试"),"type":.integer(8)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/c1"),"title":.string("第一章"),"index":.integer(0)])
        try db.addBookWithChapters(book,chapters:[chapter])
        try db.markShelfRefreshFailure(expected:book,source:source)
        let failed=try XCTUnwrap(db.book(id:book.id))
        XCTAssertEqual(failed.fields["readerUpdateFailed"],.bool(true))
        XCTAssertEqual(try db.chapters(bookID:book.id),[chapter])
        XCTAssertThrowsError(try db.markShelfRefreshFailure(expected:book,source:source))
        try db.replaceChapters(bookID:book.id,chapters:[chapter],expected:failed,refreshed:book,expectedSource:source)
        let recovered=try XCTUnwrap(db.book(id:book.id))
        XCTAssertNil(recovered.fields["readerUpdateFailed"])
        XCTAssertEqual(try db.chapters(bookID:book.id),[chapter])
    }
    func testMigrationAndMerge() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let legacy = folder.appendingPathComponent("sources.json")
        let first = try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","bookSourceName":"old","unknown":{"x":true}}"#.utf8))
        try SourceStore(file: legacy).save(first)
        let database = SQLiteSourceStore(file: folder.appendingPathComponent("sources.sqlite"), legacyFile: legacy)
        XCTAssertEqual(try database.load(), first)
        let next = try SourceCodec.decode(Data(#"[{"bookSourceUrl":"https://example.test","bookSourceName":"new"},{"sourceUrl":"https://example.test"}]"#.utf8))
        XCTAssertEqual(try database.merge(next), next)
        XCTAssertEqual(try database.load(), next)
        XCTAssertEqual(try SourceStore(file: legacy).load(), first)
    }
    func testInvalidLegacyDoesNotMarkMigration() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let legacy = folder.appendingPathComponent("sources.json")
        try Data("broken".utf8).write(to: legacy)
        let database = SQLiteSourceStore(file: folder.appendingPathComponent("sources.sqlite"), legacyFile: legacy)
        XCTAssertThrowsError(try database.load())
        try Data(#"{"sourceUrl":"https://example.test"}"#.utf8).write(to: legacy)
        XCTAssertEqual(try database.load().count, 1)
    }
}
