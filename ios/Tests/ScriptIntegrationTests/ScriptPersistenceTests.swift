import XCTest
import Foundation
import SigmaCore
import ScriptContextCore
import StorageCore

final class ScriptPersistenceTests:XCTestCase {
    func testReopenAndSourceIsolation() async throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let context=SourceScriptContext()
        let first=SourceScriptSession(sourceID:"a",storage:store)
        _=try await first.evaluate("java.put('x','persisted')",context:context)
        let reopened=SourceScriptSession(sourceID:"a",storage:store)
        let second=SourceScriptSession(sourceID:"b",storage:store)
        let saved=try await reopened.evaluate("java.get('x')",context:context)
        let other=try await second.evaluate("java.get('x')",context:context)
        XCTAssertEqual(saved,.string("persisted"))
        XCTAssertEqual(other,.string(""))
        do { _=try await reopened.evaluate("java.put('x','bad');throw Error('stop')",context:context);XCTFail("expected error") } catch {}
        let after=try await SourceScriptSession(sourceID:"a",storage:store).evaluate("java.get('x')",context:context)
        XCTAssertEqual(after,.string("persisted"))
        XCTAssertEqual(try store.scriptState(sourceID:"a")?.revision,1)
    }
    func testRevisionConflict() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        XCTAssertEqual(try store.saveScriptState(sourceID:"a",payload:Data("first".utf8),expectedRevision:0),1)
        XCTAssertThrowsError(try store.saveScriptState(sourceID:"a",payload:Data("stale".utf8),expectedRevision:0))
        XCTAssertEqual(try store.scriptState(sourceID:"a")?.payload,Data("first".utf8))
    }
}
