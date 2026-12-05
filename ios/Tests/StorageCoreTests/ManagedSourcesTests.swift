import XCTest
import Foundation
import SourceCore
import StorageCore
import SigmaCore

final class ManagedSourcesTests:XCTestCase {
    private func withStore(_ body:(SQLiteSourceStore)throws->Void)throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        try body(SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite")))
    }
    private func decode(_ value:String)throws->[SourceDocument]{try SourceCodec.decode(Data(value.utf8))}
    func testLargeCollectionRoundTrip()throws{
        try withStore{store in
            let records=(0..<464).map{index in
                SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://fixture.test/source/\(index)"),"bookSourceName":.string("合成书源 \(index)"),"bookSourceType":.integer(Int64(index%5)),"future":.object(["data":.string(String(repeating:"x",count:index<5 ? 250*1024:12*1024))])])
            }
            let data=try SourceCodec.encode(records)
            XCTAssertGreaterThan(data.count,6*1024*1024)
            let imported=try store.importManaged(SourceCodec.decode(data),mode:.keepExisting)
            XCTAssertEqual(imported.inserted,464)
            XCTAssertEqual(try store.load(),records)
            XCTAssertEqual(try SourceCodec.decode(SourceCodec.encode(store.load())),records)
        }
    }
    func testFilePreviewSelectionPersistence()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        let url=folder.appendingPathComponent("sources.json")
        let db=folder.appendingPathComponent("db.sqlite")
        let docs=(0..<464).map{index in
            SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://fixture.test/\(index)"),"bookSourceName":.string("书源\(index)"),"jsLib":.string(String(repeating:"x",count:14500))])
        }
        try SourceCodec.encode(docs).write(to:url)
        let repository=SourceRepository(store:SQLiteSourceStore(file:db))
        let preview=try await repository.previewSourceFile(url,kind:.book)
        XCTAssertEqual(preview.initiallySelected.count,464)
        let before=try await repository.load()
        XCTAssertTrue(before.isEmpty)
        let selected=try preview.selected(preview.initiallySelected,keepName:false,keepGroup:false,keepEnable:false)
        let result=try await repository.importPreview(selected,mode:.replaceExisting)
        XCTAssertEqual(result.inserted,464)
        let reopened=SourceRepository(store:SQLiteSourceStore(file:db))
        let persisted=try await reopened.load()
        XCTAssertEqual(persisted,docs)
        let again=try await reopened.previewSourceFile(url,kind:.book)
        XCTAssertTrue(again.initiallySelected.isEmpty)
    }
    func testOriginalGroupAndOrderingActions()throws{
        try withStore{store in
            let docs=try decode(#"[{"bookSourceUrl":"a","bookSourceGroup":"x,y","customOrder":1},{"bookSourceUrl":"b","bookSourceGroup":"x","customOrder":2},{"bookSourceUrl":"c","customOrder":3}]"#)
            _=try store.merge(docs)
            let added=try store.changeSourceGroups(ids:[docs[0].id],groups:"z,x",change:.add)
            XCTAssertEqual(added[0].groups,["x","y","z"])
            let renamed=try store.changeSourceGroups(ids:[docs[0].id,docs[1].id],groups:"x",change:.rename("w"))
            XCTAssertEqual(renamed[0].groups,["w","y","z"])
            XCTAssertEqual(renamed[1].groups,["w"])
            let removed=try store.changeSourceGroups(ids:[docs[0].id],groups:"y",change:.remove)
            XCTAssertEqual(removed[0].groups,["w","z"])
            let top=try store.moveSources(ids:[docs[2].id],toTop:true)
            XCTAssertEqual(SourceQuery(kind:.book,sort:.priority).apply(to:top).map(\.url),["c","a","b"])
            let bottom=try store.moveSources(ids:[docs[2].id],toTop:false)
            XCTAssertEqual(SourceQuery(kind:.book,sort:.priority).apply(to:bottom).map(\.url),["a","b","c"])
            XCTAssertEqual(try store.load(),bottom)
        }
    }
    func testImportConflictModes()throws{
        try withStore{store in
            let old=try decode(#"{"bookSourceUrl":"a","bookSourceName":"old"}"#)
            _=try store.merge(old)
            let incoming=try decode(#"[{"bookSourceUrl":"a","bookSourceName":"new"},{"sourceUrl":"b"},{"sourceUrl":"b","sourceName":"last"}]"#)
            let kept=try store.importManaged(incoming,mode:.keepExisting)
            XCTAssertEqual(kept.inserted,1);XCTAssertEqual(kept.skipped,1);XCTAssertEqual(kept.duplicates,1)
            XCTAssertEqual(kept.records.map(\.name),["old","last"])
            let replaced=try store.importManaged(incoming,mode:.replaceExisting)
            XCTAssertEqual(replaced.replaced,1);XCTAssertEqual(replaced.skipped,1)
            XCTAssertEqual(replaced.records.map(\.name),["new","last"])
        }
    }
    func testSubscriptionPreviewCAS()throws{
        try withStore{store in
            let old=try decode(#"{"bookSourceUrl":"a","bookSourceName":"old"}"#)
            _=try store.merge(old)
            let incoming=try decode(#"[{"bookSourceUrl":"a","bookSourceName":"new"},{"sourceUrl":"b"}]"#)
            let preview=try SourceUpdatePreview(incoming:incoming,current:store.load())
            XCTAssertEqual(preview.added,1);XCTAssertEqual(preview.changed,1)
            _=try store.patchSources(ids:[old[0].id],patch:SourceMetadataPatch(name:"local"))
            XCTAssertThrowsError(try store.importManaged(incoming,mode:.replaceExisting,expected:preview))
            XCTAssertEqual(try store.load().map(\.name),["local"])
            let fresh=try SourceUpdatePreview(incoming:incoming,current:store.load())
            let result=try store.importManaged(incoming,mode:.replaceExisting,expected:fresh)
            XCTAssertEqual(result.records.map(\.name),["new","b"])
            XCTAssertThrowsError(try store.importManaged(incoming,mode:.replaceExisting,expected:fresh))
        }
    }
    func testSubscriptionRollbackPreservesNewSources()throws{
        try withStore{store in
            let old=try decode(#"{"bookSourceUrl":"a","bookSourceName":"old"}"#)
            _=try store.merge(old)
            let incoming=try decode(#"[{"bookSourceUrl":"a","bookSourceName":"new"},{"sourceUrl":"b"}]"#)
            let preview=try SourceUpdatePreview(incoming:incoming,current:store.load())
            let applied=try store.importManaged(incoming,mode:.replaceExisting,expected:preview)
            let rollback=try XCTUnwrap(preview.rollbackPreview(after:applied.records))
            let restored=try store.importManaged(rollback.incoming,mode:.replaceExisting,expected:rollback)
            XCTAssertEqual(restored.records.map(\.name),["old","b"])
            XCTAssertThrowsError(try preview.rollbackPreview(after:restored.records))
        }
    }
    func testPersistentSubscriptionRollback()throws{
        try withStore{store in
            let old=try decode(#"{"bookSourceUrl":"a","bookSourceName":"old"}"#)
            _=try store.merge(old)
            let incoming=try decode(#"[{"bookSourceUrl":"a","bookSourceName":"new"},{"sourceUrl":"b"}]"#)
            let preview=try SourceUpdatePreview(incoming:incoming,current:store.load())
            _=try store.importManaged(incoming,mode:.replaceExisting,expected:preview)
            XCTAssertTrue(try store.hasSubscriptionRollback())
            let restored=try store.restoreSubscriptionRollback()
            XCTAssertEqual(restored.map(\.name),["old","b"])
            XCTAssertFalse(try store.hasSubscriptionRollback())
            let again=try SourceUpdatePreview(incoming:incoming,current:store.load())
            _=try store.importManaged(incoming,mode:.replaceExisting,expected:again)
            _=try store.patchSources(ids:[old[0].id],patch:SourceMetadataPatch(name:"local"))
            XCTAssertThrowsError(try store.restoreSubscriptionRollback())
            XCTAssertEqual(try store.load().first?.name,"local")
        }
    }
    func testPatchAndStaleEdit()throws{
        try withStore{store in
            let records=try decode(#"[{"bookSourceUrl":"a","custom":{"a":true}},{"bookSourceUrl":"b"},{"sourceUrl":"a"}]"#)
            _=try store.merge(records)
            let patched=try store.patchSources(ids:[records[0].id,records[1].id],patch:SourceMetadataPatch(groups:"X",enabled:false))
            XCTAssertEqual(patched.map(\.enabled),[false,false,true])
            XCTAssertEqual(patched[0].fields["custom"],records[0].fields["custom"])
            XCTAssertThrowsError(try store.saveSource(records[0],expected:records[0]))
            XCTAssertThrowsError(try store.patchSources(ids:[records[0].id,"missing"],patch:SourceMetadataPatch(enabled:true)))
            XCTAssertEqual(try store.load(),patched)
        }
    }
    func testDeletePreservesOtherSourcesAndBooks()throws{
        try withStore{store in
            let docs=try decode(#"[{"bookSourceUrl":"a"},{"bookSourceUrl":"b"},{"sourceUrl":"a"}]"#)
            _=try store.merge(docs)
            _=try store.saveScriptState(sourceID:docs[0].id,payload:Data("a".utf8),expectedRevision:0)
            let book=LibraryRecord(fields:["bookUrl":.string("book")])
            try store.saveBook(book)
            let remaining=try store.deleteSources(ids:[docs[0].id])
            XCTAssertEqual(remaining,[docs[1],docs[2]])
            XCTAssertNil(try store.scriptState(sourceID:docs[0].id))
            XCTAssertEqual(try store.books(),[book])
            let next=try decode(#"{"bookSourceUrl":"c"}"#)[0]
            XCTAssertEqual(try store.saveSource(next,expected:nil).map(\.url),["b","a","c"])
            XCTAssertEqual(try store.load().map(\.url),["b","a","c"])
        }
    }
    func testSaveAndDuplicate()throws{
        try withStore{store in
            let doc=try decode(#"{"bookSourceUrl":"a"}"#)[0]
            _=try store.saveSource(doc,expected:nil)
            XCTAssertThrowsError(try store.saveSource(doc,expected:nil))
            let updated=try doc.updating(SourceMetadataPatch(name:"new"))
            XCTAssertEqual(try store.saveSource(updated,expected:doc),[updated])
        }
    }
}
