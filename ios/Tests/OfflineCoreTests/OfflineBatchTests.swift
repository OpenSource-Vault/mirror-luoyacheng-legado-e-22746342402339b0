// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
import SigmaCore
import SourceCore
@testable import StorageCore
import NetworkCore
import BookSearchCore
import ContentCore
import OfflineCore

private final class BatchClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = Date()
    func now() -> Date { lock.lock(); defer { lock.unlock() }; return instant }
    func advance() { lock.lock(); defer { lock.unlock() }; instant.addTimeInterval(1801) }
}

private actor BatchFixture: BookPageTransport {
    private var calls: [String] = []
    private var connected = true
    func history() -> [String] { calls }
    func disconnect() { connected = false }

    func fetchPage(_ request:SourceRequest, source:SourceDocument, permission:SearchPermission) async throws -> SourceResponse {
        guard let lease = permission.authorization, permission.allows(request),
              lease.sourceKey == source.id, !permission.allowPOST, !permission.allowScript,
              !permission.allowLogin else { throw SearchFailure.permission }
        let reservation = try lease.reserveRequest(request,capability:.page)
        defer { reservation.release() }
        calls.append(request.url.path)
        guard connected else { throw URLError(.notConnectedToInternet) }
        return SourceResponse(data:Data(#"{"body":"船靠岸了。"}"#.utf8),url:request.url,status:200,
                              contentType:"application/json",charset:nil)
    }
}

private actor PagedDirectoryFixture: BookPageTransport {
    private var pages: [Int] = []
    func history() -> [Int] { pages }

    func fetchPage(_ request:SourceRequest, source:SourceDocument, permission:SearchPermission) async throws -> SourceResponse {
        guard permission.allows(request) else { throw SearchFailure.permission }
        let data: Data
        if request.url.path == "/book" {
            data = Data(#"{"toc":"/toc/0"}"#.utf8)
        } else {
            guard let page = Int(request.url.lastPathComponent), (0..<10).contains(page) else {
                throw SearchFailure.invalidResponse
            }
            pages.append(page)
            let rows = (page*1000..<(page+1)*1000).map { ["t":"第\($0+1)章","u":"/c/\($0)"] }
            let next = page == 9 ? "" : "/toc/\(page+1)"
            data = try JSONSerialization.data(withJSONObject:["items":rows,"next":next] as [String:Any])
        }
        return SourceResponse(data:data,url:request.url,status:200,contentType:"application/json",charset:nil)
    }
}

final class OfflineBatchTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: SQLiteSourceStore { SQLiteSourceStore(file:root.appendingPathComponent("reader.sqlite")) }
    private var cache: ChapterCache { ChapterCache(folder:root.appendingPathComponent("cache")) }
    private func source(_ slug:String = "primary") -> SourceDocument {
        SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://\(slug).example.test"),
            "bookSourceName":.string(slug),"ruleContent":.object(["content":.string("$.body")])])
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at:root)
        super.tearDown()
    }

    private func add(_ name:String, _ count:Int, from source:SourceDocument, start:Int = 0,
                     restricted:Bool = false) throws -> LibraryRecord {
        let book = LibraryRecord(fields:["bookUrl":.string(source.url+"/"+name),"origin":.string(source.url),
                                         "name":.string(name),"durChapterIndex":.integer(Int64(start))])
        let chapters = (0..<count).map { index -> ChapterRecord in
            var fields: [String:JSONValue] = ["url":.string(book.id+"/\(index)"),"bookUrl":.string(book.id),
                                              "index":.integer(Int64(index)),"title":.string("章\(index)")]
            if restricted && index < 3 { fields[["isVip","isPay","isVolume"][index]] = .bool(true) }
            return ChapterRecord(fields:fields)
        }
        try store.addBookWithChapters(book,chapters:chapters,expectedSource:source)
        return book
    }

    func testQuotaPausesOnlySameSourceAndResumeFetchesOnlyGaps() async throws {
        let primary = source(), other = source("second")
        let sources = [primary,other]
        _ = try store.merge(sources)
        let z = try add("z",3,from:primary), a = try add("a",1,from:primary), b = try add("b",1,from:other)
        let jobs = try store.enqueueOfflineBatch(books:[z,a,b],sources:sources,entire:true)
        XCTAssertEqual(jobs.map(\.bookID),[z.id,a.id,b.id])
        let transport = BatchFixture(), clock = BatchClock()
        let grants = SourceAuthorizationStore(now:{ clock.now() },maxRequests:2)
        func runner() -> OfflineBatchRunner {
            OfflineBatchRunner(repository:SourceRepository(store:store),transport:transport,cache:cache,
                               grants:grants,now:{ clock.now() })
        }
        let first = try await runner().run(jobs:jobs,approved:sources,resuming:false) { _, value in
            XCTAssertEqual(value.failed,0)
        }
        XCTAssertEqual(first.finished,1)
        XCTAssertEqual(first.pending,2)
        XCTAssertEqual(first.pauses[z.id],.quota(.requests(until:clock.now().addingTimeInterval(1800))))
        XCTAssertEqual(first.pauses[z.id],first.pauses[a.id])
        XCTAssertEqual(try store.offlineCounts().saved,[z.id:2,a.id:0,b.id:1])
        XCTAssertNil(try store.offlineJob(bookID:b.id))
        try await cache.clear()
        let pending = OfflineBatchRunner.pending(try store.offlineJobs())
        XCTAssertEqual(pending,Array(jobs.prefix(2)))
        let early = try await runner().run(jobs:pending,approved:sources,resuming:true) { _,_ in }
        XCTAssertEqual(early.pauses,first.pauses)
        let before = await transport.history()
        XCTAssertEqual(before,["/z/0","/z/1","/b/0"])
        clock.advance()
        let done = try await runner().run(jobs:pending,approved:sources,resuming:true) { _,_ in }
        XCTAssertEqual(done.finished,2)
        XCTAssertEqual(done.pending,0)
        XCTAssertTrue(try store.offlineJobs().isEmpty)
        let after = await transport.history()
        XCTAssertEqual(after,before + ["/z/2","/a/0"])
        try await cache.clear()
        XCTAssertEqual(try store.offlineChapter(bookID:z.id,url:z.id+"/2")?.text,"船靠岸了。")
    }

    func testInterruptBackupReopenAndAtomicCancelConflict() async throws {
        let s = source()
        _ = try store.merge([s])
        let first = try add("first",5,from:s,restricted:true)
        let later = try add("later",4,from:s,start:2)
        let single = try add("single",1,from:s)
        let existing = OfflineJob(bookID:single.id,origin:s.url,urls:[single.id+"/0"])
        try store.setOfflineJob(existing)
        let jobs = try store.enqueueOfflineBatch(books:[first,later,single],sources:[s],entire:false)
        XCTAssertEqual(jobs.map(\.urls),[[first.id+"/3",first.id+"/4"],[later.id+"/2",later.id+"/3"]])
        let transport = BatchFixture()
        let runner = OfflineBatchRunner(repository:SourceRepository(store:store),transport:transport,cache:cache,
                                        grants:SourceAuthorizationStore())
        let work = Task {
            try await runner.run(jobs:jobs,approved:[s],resuming:false) { _, value in
                if value.completed == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { _ = try await work.value; XCTFail("Cancellation must propagate") } catch is CancellationError {}
        let history = await transport.history()
        XCTAssertEqual(history,["/first/3"])
        XCTAssertEqual(try store.offlineURLs(bookID:first.id),[first.id+"/3"])
        let backup = try store.exportBackup()
        let reopened = SQLiteSourceStore(file:root.appendingPathComponent("restored.sqlite"))
        _ = try reopened.restoreBackup(backup,preview:reopened.previewBackup(backup))
        XCTAssertEqual(OfflineBatchRunner.pending(try reopened.offlineJobs()),jobs)
        let old = try XCTUnwrap(jobs.first), next = try XCTUnwrap(jobs.last)
        XCTAssertFalse(try reopened.finishOfflineJob(old))
        let value = try XCTUnwrap(reopened.offlineChapter(bookID:first.id,url:first.id+"/3"))
        let bytes = Int64(try JSONEncoder().encode(value).count)
        XCTAssertEqual(try reopened.offlinePayloadBytes(),bytes)
        let replacement = OfflineJob(bookID:later.id,origin:s.url,urls:[later.id+"/3"])
        try reopened.replaceOfflineJob(replacement,expected:next)
        XCTAssertThrowsError(try reopened.cancelOfflineBatch(jobs))
        XCTAssertEqual(try reopened.offlineJob(bookID:first.id),old)
        XCTAssertThrowsError(try reopened.cancelOfflineBatch([existing]))
        try reopened.cancelOfflineBatch([old])
        XCTAssertEqual(try reopened.offlineJob(bookID:single.id),existing)
        XCTAssertEqual(try reopened.offlineJob(bookID:later.id),replacement)
        XCTAssertEqual(try reopened.offlinePayloadBytes(),bytes)
        try reopened.clearOffline(bookID:first.id,removeContent:true)
        XCTAssertEqual(try reopened.offlinePayloadBytes(),0)
        _ = try reopened.restoreBackup(backup,preview:reopened.previewBackup(backup))
        XCTAssertEqual(try reopened.offlinePayloadBytes(),bytes)
        try reopened.removeBook(id:first.id)
        XCTAssertEqual(try reopened.offlinePayloadBytes(),0)
    }

    func testDisconnectPreservesAllRangesAndChangedSourceCannotResume() async throws {
        let s = source(), other = source("second")
        _ = try store.merge([s,other])
        let a = try add("a",1,from:s), b = try add("b",1,from:other)
        let jobs = try store.enqueueOfflineBatch(books:[a,b],sources:[s,other],entire:true)
        let transport = BatchFixture()
        await transport.disconnect()
        let runner = OfflineBatchRunner(repository:SourceRepository(store:store),transport:transport,cache:cache,
                                        grants:SourceAuthorizationStore())
        let offline = try await runner.run(jobs:jobs,approved:[s,other],resuming:false) { _,value in
            XCTAssertEqual(value.failed,0)
        }
        XCTAssertEqual(offline.pauses,[a.id:.offline])
        XCTAssertEqual(offline.pending,2)
        var fields = s.fields
        fields["ruleContent"] = .object(["content":.string("$.different")])
        let edited = SourceDocument(kind:.book,fields:fields)
        _ = try store.merge([edited])
        let editedResult = try await runner.run(jobs:jobs,approved:[edited],resuming:true) { _,_ in }
        XCTAssertEqual(editedResult.pauses,[a.id:.access,b.id:.access])
        let calls = await transport.history()
        XCTAssertEqual(calls,["/a/0"])
        XCTAssertEqual(OfflineBatchRunner.pending(try store.offlineJobs()),jobs)
    }

    func testTenThousandChaptersThroughPagingRestoreAndFinalDownloadWindows() async throws {
        var fields = source().fields
        fields["ruleBookInfo"] = .object(["tocUrl":.string("$.toc")])
        fields["ruleToc"] = .object(["chapterList":.string("$.items[*]"),"chapterName":.string("$.t"),
                                    "chapterUrl":.string("$.u"),"nextTocUrl":.string("$.next")])
        let s = SourceDocument(kind:.book,fields:fields)
        _ = try store.merge([s])
        let seed = LibraryRecord(fields:["bookUrl":.string(s.url+"/book"),"name":.string("长篇"),"origin":.string(s.url)])
        let origin = try XCTUnwrap(HTTPSOrigin(XCTUnwrap(URL(string:s.url))))
        let plan = try BookDetailPlan(source:s,book:seed,permission:SearchPermission(sourceID:s.id,origin:origin))
        let pages = PagedDirectoryFixture()
        let detail = try await plan.load(using:pages)
        let history = await pages.history()
        XCTAssertEqual(history,Array(0..<10))
        XCTAssertEqual(detail.chapters.map(\.index),Array(0..<10_000))
        let expected = (0..<10_000).map { s.url+"/c/\($0)" }
        XCTAssertEqual(detail.chapters.map(\.url),expected)
        let book = detail.book
        try store.addBookWithChapters(book,chapters:detail.chapters,expectedSource:s)
        let job = try XCTUnwrap(store.enqueueOfflineBatch(books:[book],sources:[s],entire:true).first)
        XCTAssertEqual(job.urls,expected)
        for index in [0,4999,5000,9999] {
            let chapter = detail.chapters[index]
            try store.saveOffline(OfflineChapter(title:chapter.title,text:"已保存"),chapter:chapter,job:job)
        }
        let data = try store.exportBackup()
        let db = SQLiteSourceStore(file:root.appendingPathComponent("long.sqlite"))
        _ = try db.restoreBackup(data,preview:db.previewBackup(data))
        XCTAssertEqual(try db.offlineJob(bookID:book.id),job)
        XCTAssertEqual(try db.offlineCounts().total[book.id],10_000)
        XCTAssertEqual(try db.offlineCounts().saved[book.id],4)
        let tail = OfflineJob(bookID:book.id,origin:s.url,urls:Array(job.urls.suffix(66)))
        try db.replaceOfflineJob(tail,expected:job)
        let transport = BatchFixture()
        let runner = OfflineDownloader(repository:SourceRepository(store:db),transport:transport,cache:cache)
        let lease = try SourceAuthorizationStore().grant(sourceKey:s.id,origin:origin,expiresAt:Date().addingTimeInterval(1800))
        try await runner.run(job:tail,book:book,chapters:db.chapters(bookID:book.id),source:s,authorization:lease) { value in
            XCTAssertEqual(value.failed,0)
        }
        let calls = await transport.history()
        XCTAssertEqual(calls,(9934..<9999).map { "/c/\($0)" })
        XCTAssertTrue(try db.finishOfflineJob(tail))
        XCTAssertEqual(try db.offlineCounts().saved[book.id],69)
        try await cache.clear()
        XCTAssertEqual(try db.offlineChapter(bookID:book.id,url:s.url+"/c/9999")?.text,"已保存")
        XCTAssertEqual(try db.offlineChapter(bookID:book.id,url:s.url+"/c/9998")?.text,"船靠岸了。")
    }

    func testLegacyJobAndStaleQueueNeverReplaceAnotherTask() async throws {
        let s = source()
        _ = try store.merge([s])
        let book = try add("a",2,from:s)
        let jobs = try store.enqueueOfflineBatch(books:[book],sources:[s],entire:true)
        let data = try JSONSerialization.data(withJSONObject:["id":UUID().uuidString,"bookID":book.id,
                                                              "origin":s.url,"urls":[book.id+"/1"]] as [String:Any])
        let legacy = try JSONDecoder().decode(OfflineJob.self,from:data)
        XCTAssertNil(legacy.batch)
        try store.replaceOfflineJob(legacy,expected:XCTUnwrap(jobs.first))
        let transport = BatchFixture()
        let runner = OfflineBatchRunner(repository:SourceRepository(store:store),transport:transport,cache:cache,
                                        grants:SourceAuthorizationStore())
        let result = try await runner.run(jobs:jobs,approved:[s],resuming:true) { _,_ in XCTFail("Stale task ran") }
        XCTAssertEqual(result.finished,0)
        XCTAssertEqual(result.pending,0)
        let calls = await transport.history()
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(try store.offlineJob(bookID:book.id),legacy)
    }

    func testOverLimitRollsBackEarlierBooksWithoutTruncation() throws {
        let s = source()
        _ = try store.merge([s])
        let short = try add("short",1,from:s)
        let long = try add("long",10_001,from:s)
        XCTAssertThrowsError(try store.enqueueOfflineBatch(books:[short,long],sources:[s],entire:true)) { error in
            guard case ReadingStateError.limit = error else { return XCTFail("Expected chapter bound, got \(error)") }
        }
        XCTAssertTrue(try store.offlineJobs().isEmpty)
    }
}
