import XCTest
import Foundation
import SourceCore
import StorageCore

final class SQLiteSourceStoreTests: XCTestCase {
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
