import XCTest
import Foundation
import SigmaCore
import ScriptContextCore
import StorageCore
import SourceCore
import NetworkCore

private final class CommitCheckFixture:@unchecked Sendable{
    private let lock=NSLock()
    private var calls=0
    func allowed()->Bool{lock.lock();defer{lock.unlock()};calls+=1;return calls==1}
}
final class ScriptPersistenceTests:XCTestCase {
    func testDeniedCommitDoesNotPersistVariables()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let check=CommitCheckFixture()
        let session=SourceScriptSession(sourceID:"a",storage:store,authorizationCheck:{check.allowed()})
        do{_=try await session.evaluate("java.put('secret','new')",context:SourceScriptContext());XCTFail("denied commit")}catch is CancellationError{}
        let snapshot=await session.snapshot()
        XCTAssertTrue(snapshot.source.isEmpty)
        XCTAssertNil(try store.scriptState(sourceID:"a"))
    }
    func testRevokedBetweenPrecheckAndCommitCannotWrite()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let storage=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let auth=SourceAuthorizationStore(),url=URL(string:"https://example.test")!
        let lease=try auth.grant(sourceKey:"a",origin:XCTUnwrap(HTTPSOrigin(url)),expiresAt:Date().addingTimeInterval(60))
        let check=CommitCheckFixture()
        let session=SourceScriptSession(sourceID:"a",storage:storage,authorizationCheck:{
            if !check.allowed(){try? auth.revoke(sourceKey:"a")}
            return true
        },commitLease:lease)
        do{_=try await session.evaluate("java.put('x','stale')",context:SourceScriptContext());XCTFail("revoked commit")}catch SourceAuthorizationError.denied{}
        XCTAssertNil(try storage.scriptState(sourceID:"a"))
        let snapshot=await session.snapshot()
        XCTAssertTrue(snapshot.source.isEmpty)
    }
    func testRevokedReadOnlyResultCannotBeDelivered()async throws{
        let auth=SourceAuthorizationStore(),origin=try XCTUnwrap(HTTPSOrigin(URL(string:"https://example.test")!))
        let lease=try auth.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let check=CommitCheckFixture()
        let session=SourceScriptSession(sourceID:"a",authorizationCheck:{
            if !check.allowed(){try? auth.revoke(sourceKey:"a")}
            return true
        },commitLease:lease)
        do{_=try await session.evaluate("'stale'",context:SourceScriptContext());XCTFail("revoked result")}
        catch SourceAuthorizationError.denied{}
    }
    func testAuthorizedShelfCommitAndSourceConflict()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let db=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test"),"bookSourceName":.string("source")])
        _=try db.saveSource(source,expected:nil)
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"name":.string("书")])
        let old=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/1"),"index":.integer(0)])
        let next=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/2"),"index":.integer(0)])
        try db.addBookWithChapters(book,chapters:[old])
        let repository=SourceRepository(store:db),auth=SourceAuthorizationStore()
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!))
        let lease=try auth.grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(60))
        try auth.revoke(sourceKey:source.id)
        do{try await repository.refreshAuthorizedBook(expected:book,refreshed:book,chapters:[next],source:source,lease:lease,issuer:auth);XCTFail("revoked TOC")}
        catch NetworkError.authorizationDenied{}
        XCTAssertEqual(try db.chapters(bookID:book.id),[old])
        let fresh=try auth.grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(60))
        let edited=try source.updating(SourceMetadataPatch(name:"edited"))
        _=try db.saveSource(edited,expected:source)
        do{try await repository.refreshAuthorizedBook(expected:book,refreshed:book,chapters:[next],source:source,lease:fresh,issuer:auth);XCTFail("edited source")}
        catch SourceEditError.conflict{}
        XCTAssertEqual(try db.chapters(bookID:book.id),[old])
        try await repository.refreshAuthorizedBook(expected:book,refreshed:book,chapters:[next],source:edited,lease:fresh,issuer:auth)
        XCTAssertEqual(try db.chapters(bookID:book.id),[next])
    }
    func testTaskImportRechecksAtTransactionEnd()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let db=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test"),"bookSourceName":.string("source")])
        let repository=SourceRepository(store:db),auth=SourceAuthorizationStore()
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!))
        let id="rule-task:test",lease=try auth.grant(sourceKey:id,origin:origin,expiresAt:Date().addingTimeInterval(60))
        let context=try AuthorizedRequestContext(sourceID:id,origin:origin,lease:lease,issuer:auth,capability:.page)
        let check=CommitCheckFixture()
        do{_=try await repository.importAuthorizedTask([source],context:context,commitCheck:{check.allowed()});XCTFail("late task denial")}
        catch NetworkError.authorizationDenied{}
        XCTAssertTrue(try db.load().isEmpty)
        let result=try await repository.importAuthorizedTask([source],context:context,commitCheck:{true})
        XCTAssertEqual(result.inserted,1)
    }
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
    func testBoundSourceStateRejectsEditedOrDeletedSource()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test"),"bookSourceName":.string("source")])
        _=try store.saveSource(source,expected:nil)
        let first=SourceScriptSession(sourceID:source.id,storage:store,expectedSource:source)
        _=try await first.evaluate("java.put('key','saved')",context:SourceScriptContext())
        let next=SourceScriptSession(sourceID:source.id,storage:store,expectedSource:source)
        let value=try await next.evaluate("java.get('key')",context:SourceScriptContext())
        XCTAssertEqual(value,.string("saved"))
        let edited=try source.updating(SourceMetadataPatch(name:"edited"))
        _=try store.saveSource(edited,expected:source)
        XCTAssertThrowsError(try store.scriptState(sourceID:source.id,expectedSource:source))
        XCTAssertThrowsError(try store.saveScriptState(sourceID:source.id,payload:Data("stale".utf8),expectedRevision:1,expectedSource:source))
        _=try store.deleteSources(ids:[source.id])
        XCTAssertThrowsError(try store.saveScriptState(sourceID:source.id,payload:Data("stale".utf8),expectedRevision:0,expectedSource:source))
        XCTAssertNil(try store.scriptState(sourceID:source.id))
    }
    func testCachePersistenceTTLIsolationAndRollback()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let context=SourceScriptContext()
        let first=SourceScriptSession(sourceID:"a",storage:store,now:{Date(timeIntervalSince1970:1000)})
        _=try await first.evaluate("cache.put('short','value',10);cache.put('lasting','keep');java.put('short','variable')",context:context)
        let second=SourceScriptSession(sourceID:"a",storage:store,now:{Date(timeIntervalSince1970:1005)})
        let saved=try await second.evaluate("[cache.get('short'),cache.get('lasting'),java.get('short')]",context:context)
        XCTAssertEqual(saved,.array([.string("value"),.string("keep"),.string("variable")]))
        let other=try await SourceScriptSession(sourceID:"b",storage:store).evaluate("cache.get('lasting')",context:context)
        XCTAssertEqual(other,.null)
        do{_ = try await second.evaluate("cache.delete('lasting');throw Error('stop')",context:context);XCTFail("expected failure")}catch{}
        let late=SourceScriptSession(sourceID:"a",storage:store,now:{Date(timeIntervalSince1970:1010)})
        let expired=try await late.evaluate("[cache.get('short'),cache.get('lasting')]",context:context)
        XCTAssertEqual(expired,.array([.null,.string("keep")]))
        _=try await late.evaluate("cache.delete('lasting')",context:context)
        let deleted=try await late.evaluate("cache.get('lasting')",context:context)
        XCTAssertEqual(deleted,.null)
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
