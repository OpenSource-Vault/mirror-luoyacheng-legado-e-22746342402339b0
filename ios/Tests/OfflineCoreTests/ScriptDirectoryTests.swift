// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
import SourceCore
import SigmaCore
import NetworkCore
import ContentCore
import StorageCore
import BookSearchCore
import OfflineCore

private actor DirectoryTransport: BookPageTransport {
    private var calls: [String] = []
    func requests() -> [String] { calls }
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission) async throws -> SourceResponse {
        guard permission.allows(request),request.url.path == "/once" else { throw SearchFailure.permission }
        calls.append(request.url.path)
        return SourceResponse(data:Data("ok".utf8),url:request.url,status:200,contentType:"text/plain",charset:"utf-8")
    }
}

final class ScriptDirectoryTests: XCTestCase {
    private func make(_ body:String, network:Bool = false) async throws -> (SourceDocument, SearchPermission, BookDetailPlan) {
        let program = """
        const config = {bookSourceUrl:'https://long.example.test',bookSourceName:'目录回放',maxBatchSize:10};
        function search() { return []; }
        function getBookInfo() { return {tocUrl:'/index/toc'}; }
        function getChapters(book) { \(body) }
        function getContent(chapter, book) {
          if (typeof java.__readerTOCWindow !== 'undefined') throw Error('Unexpected capability');
          return '单章' + chapter.index;
        }
        function getContentBatch(chapters,book) {
          for (let row of chapters) {
            if (row.index !== 9998) java.cacheContent(row,'批量' + row.index);
          }
        }
        """
        let imported = try await MainSourceEngine.inspect(program)
        let source = try imported.updating(SourceMetadataPatch(enabled:true))
        let book = LibraryRecord(fields:["bookUrl":.string(source.url+"/b"),"origin":.string(source.url),"name":.string("长篇")])
        let origin = try XCTUnwrap(HTTPSOrigin(XCTUnwrap(URL(string:source.url))))
        let permission = SearchPermission(sourceID:source.id,origin:origin,allowScript:true,allowScriptNetwork:network)
        return (source,permission,try BookDetailPlan(source:source,book:book,permission:permission))
    }

    func testTenThousandScriptChaptersRunOnceAndResumeAtTail() async throws {
        let (source,permission,plan) = try await make("""
        if (java.ajax('/once') !== 'ok') throw Error('Network');
        const list = [];
        for (let i=0; i<10000; i++) list.push({title:'第'+(i+1)+'章 远行者的长信',url:'chapter/'+i});
        return list;
        """, network:true)
        let transport = DirectoryTransport()
        let detail = try await plan.load(using:transport)
        let rows = detail.chapters
        XCTAssertEqual(rows.count,10_000)
        XCTAssertEqual(rows.map(\.index),Array(0..<10_000))
        XCTAssertEqual(rows.last?.url,source.url+"/index/chapter/9999")
        XCTAssertEqual(rows.first?.title,"第1章 远行者的长信")
        XCTAssertEqual(detail.book.fields["totalChapterNum"]?.int,10_000)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let file = folder.appendingPathComponent("library.sqlite")
        let store = SQLiteSourceStore(file:file)
        _ = try store.merge([source])
        let book = detail.book
        try store.addBookWithChapters(book,chapters:rows,expectedSource:source)
        let job = OfflineJob(bookID:book.id,origin:source.url,urls:rows.suffix(23).map(\.url))
        try store.setOfflineJob(job)
        let first = try XCTUnwrap(rows.suffix(23).first)
        try store.saveOffline(OfflineChapter(title:first.title,text:"原有正文"),chapter:first,job:job)
        let reopened = SQLiteSourceStore(file:file)
        let cache = ChapterCache(folder:folder.appendingPathComponent("cache"))
        let runner = OfflineDownloader(repository:SourceRepository(store:reopened),transport:transport,cache:cache)
        let grants = SourceAuthorizationStore()
        let lease = try grants.grant(sourceKey:source.id,origin:permission.origin,expiresAt:Date().addingTimeInterval(600),
                                     allowScriptNetwork:true,purpose:.detail)
        let progress = ScriptProgress()
        try await runner.run(job:job,book:book,chapters:reopened.chapters(bookID:book.id),source:source,
                             allowBatchScript:true,authorization:lease) { value in
            await progress.add(value.completed)
            XCTAssertEqual(value.failed,0)
        }
        let counts = await progress.values()
        XCTAssertEqual(counts,[1,11,21,22,23])
        XCTAssertTrue(try reopened.finishOfflineJob(job))
        try await cache.clear()
        XCTAssertEqual(try reopened.offlineChapter(bookID:book.id,url:first.url)?.text,"原有正文")
        XCTAssertEqual(try reopened.offlineChapter(bookID:book.id,url:source.url+"/index/chapter/9998")?.text,"单章9998")
        XCTAssertEqual(try reopened.offlineChapter(bookID:book.id,url:source.url+"/index/chapter/9999")?.text,"批量9999")
        let calls = await transport.requests()
        XCTAssertEqual(calls,["/once"])
    }

    func testEncodedListDeduplicationVolumeAndPaidFlagsAcrossWindows() async throws {
        let (source,_,plan) = try await make("""
        let list = [{title:'第一卷',isVolume:true}];
        for (let i=1;i<128;i++) list.push({title:'章'+i,url:'/c/'+i});
        list.push(list[127],{title:'不同章',url:'/c/127',isVip:'1'},
                  {title:'付费',url:'/premium',isPay:1},{title:'越界',url:'https://other.example.test/c'});
        return JSON.stringify(list);
        """)
        let result = try await plan.load(using:DirectoryTransport())
        XCTAssertEqual(result.chapters.count,130)
        XCTAssertEqual(result.chapters.first?.volumeHeadingText,"第一卷")
        let shared = result.chapters.filter { $0.requestURL == source.url+"/c/127" }
        XCTAssertEqual(Set(shared.map(\.url)).count,2)
        XCTAssertEqual(result.chapters.filter(SourceSwitch.isReadable).count,127)
        XCTAssertEqual(result.chapters.last?.fields["isPay"],.bool(true))
    }

    func testInvalidOrOversizeScriptOutputCannotInstallAPartialDirectory() async throws {
        for body in [
            "return new Array(10001).fill({title:'x',url:'/x'});",
            "return new Array(5000).fill({title:'a'.repeat(900),url:'/x'});",
            "java.__readerTOCWindow(1,2,1,'[]');return [{title:'x',url:'/x'}];"
        ] {
            let (_,_,plan) = try await make(body,network:true)
            do { _ = try await plan.load(using:DirectoryTransport()); XCTFail("Rejected directory succeeded") }
            catch SearchFailure.limit {}
        }
        let (_,_,invalid) = try await make("return 'bad-json';")
        do { _ = try await invalid.load(using:DirectoryTransport()); XCTFail("Malformed directory succeeded") }
        catch SearchFailure.invalidResponse {}
    }
}

private actor ScriptProgress {
    private var progress: [Int] = []
    func add(_ value:Int) { progress.append(value) }
    func values() -> [Int] { progress }
}
