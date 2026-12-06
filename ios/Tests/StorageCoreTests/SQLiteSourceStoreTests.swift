import XCTest
import Foundation
import SourceCore
import SigmaCore
import StorageCore

final class SQLiteSourceStoreTests: XCTestCase {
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
