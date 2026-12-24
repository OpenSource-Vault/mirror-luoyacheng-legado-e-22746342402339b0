import XCTest
import Foundation
import SigmaCore
import SourceCore
import StorageCore
import NetworkCore
import ContentCore
import BookSearchCore
@testable import OfflineCore

private actor Fixture:BookPageTransport{
    var paths:[String]=[]
    var fail=true
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        paths.append(request.url.path)
        if fail && request.url.path=="/two"{throw SearchFailure.invalidResponse}
        return SourceResponse(data:Data(#"{"body":"正文"}"#.utf8),url:request.url,status:200,contentType:"application/json",charset:nil)
    }
    func allow(){fail=false}
    func history()->[String]{paths}
}
private actor RevokingOfflineFixture:BookPageTransport{
    let grants:SourceAuthorizationStore
    private var visits=0
    init(grants:SourceAuthorizationStore){self.grants=grants}
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        guard permission.authorization != nil,permission.allows(request) else{throw SearchFailure.permission}
        visits+=1
        try grants.revoke(sourceKey:source.id)
        return SourceResponse(data:Data(#"{"body":"正文"}"#.utf8),url:request.url,status:200,contentType:"application/json",charset:nil)
    }
    func count()->Int{visits}
}
final class OfflineTests:XCTestCase{
    @MainActor func testLocalIssueHintSurvivesReopenButCannotLeakAcrossJobs() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let job = UUID(), other = UUID()
        let issue = OfflineProgress(completed:2,total:3,failed:1,issue:"第 3 章 · 网络不可用",stopped:true)
        OfflineIssueHistory(defaults:defaults).update(issue,for:job)
        let reopened = OfflineIssueHistory(defaults:try XCTUnwrap(UserDefaults(suiteName:suite)))
        XCTAssertEqual(reopened.issue(for:job),issue.issue)
        XCTAssertNil(reopened.issue(for:other))
        reopened.update(OfflineProgress(completed:3,total:3,failed:0),for:job)
        XCTAssertNil(reopened.issue(for:job))
        let pause=OfflinePause.quota(.requests(until:Date().addingTimeInterval(7200)))
        reopened.update(OfflineProgress(completed:1,total:3,failed:0,issue:pause.message,stopped:true,pause:pause),for:other)
        XCTAssertEqual(reopened.issue(for:other),"书源额度曾达上限，进度已保留")
        reopened.update(issue,for:other)
        reopened.clear(other)
        XCTAssertNil(reopened.issue(for:other))
    }
    func testSinglePOSTScriptDownloadAndRevokedDurableCommit()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db")),repo=SourceRepository(store:store)
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body@js:result+'完成'"}}"#.utf8))[0]
        _=try store.merge([source])
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/one"),"index":.integer(0),"title":.string("one"),"readerChapterRequestRule":.string(#"https://example.test/one,{"method":"POST","body":"id=1"}"#)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let job=OfflineJob(bookID:book.id,origin:source.url,urls:[chapter.url])
        try store.setOfflineJob(job)
        let grants=SourceAuthorizationStore(),origin=try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!))
        let lease=try grants.grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(60),allowPOST:true)
        let fixture=Fixture(),cache=ChapterCache(folder:folder.appendingPathComponent("cache"))
        try await OfflineDownloader(repository:repo,transport:fixture,cache:cache).run(job:job,book:book,chapters:[chapter],source:source,allowScript:true,allowPOST:true,authorization:lease){_ in}
        XCTAssertEqual(try store.offlineChapter(bookID:book.id,url:chapter.url)?.text,"正文完成")
        try store.clearOffline(bookID:book.id,removeContent:true);try store.setOfflineJob(job)
        try grants.revoke(sourceKey:source.id)
        XCTAssertThrowsError(try store.saveAuthorizedOffline(OfflineChapter(title:"one",text:"stale"),chapter:chapter,job:job,source:source,lease:lease))
        XCTAssertTrue(try store.offlineURLs(bookID:book.id).isEmpty)
    }
    func testOfflineOperationRevocationStopsCommitAndFurtherRequests()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db")),repo=SourceRepository(store:store)
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body"}}"#.utf8))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"name":.string("fixture")])
        let chapters=["one","two"].enumerated().map{i,n in ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/"+n),"index":.integer(Int64(i)),"title":.string(n)])}
        try store.addBookWithChapters(book,chapters:chapters)
        let job=OfflineJob(bookID:book.id,origin:source.url,urls:chapters.map(\.url))
        try store.setOfflineJob(job)
        let grants=SourceAuthorizationStore()
        let lease=try grants.grant(sourceKey:source.id,origin:try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!)),expiresAt:Date().addingTimeInterval(60))
        let fixture=RevokingOfflineFixture(grants:grants),cache=ChapterCache(folder:folder.appendingPathComponent("cache"))
        try await OfflineDownloader(repository:repo,transport:fixture,cache:cache).run(job:job,book:book,chapters:chapters,source:source,authorization:lease){_ in}
        XCTAssertTrue(try store.offlineURLs(bookID:book.id).isEmpty)
        let count=await fixture.count()
        XCTAssertEqual(count,1)
        XCTAssertFalse(lease.isActive(capability:.page))
    }
    func testBatchCallbackAndMissingFallback()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db")),repo=SourceRepository(store:store)
        let source=try SourceCodec.decode(JSONSerialization.data(withJSONObject:[
            "bookSourceUrl":"https://example.test",
            "ruleContent":["content":"$.body","contentBatch":"@js:java.cacheContent(result[0], '正文广告'); true","maxBatchSize":2,"replaceRegex":"##广告##"]
        ]))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let chapters=["one","three"].enumerated().map{i,n in ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/"+n),"index":.integer(Int64(i)),"title":.string(n)])}
        try store.addBookWithChapters(book,chapters:chapters)
        let job=OfflineJob(bookID:book.id,origin:source.url,urls:chapters.map(\.url))
        try store.setOfflineJob(job)
        let fixture=Fixture(),cache=ChapterCache(folder:folder.appendingPathComponent("cache"))
        try await OfflineDownloader(repository:repo,transport:fixture,cache:cache).run(job:job,book:book,chapters:chapters,source:source,allowBatchScript:true){_ in}
        XCTAssertEqual(try store.offlineURLs(bookID:book.id),Set(job.urls))
        XCTAssertEqual(try store.offlineChapter(bookID:book.id,url:chapters[0].url)?.text,"正文")
        let requests=await fixture.history()
        XCTAssertEqual(requests,["/three"])
    }
    func testBatchImmediateCommitSurvivesFailure()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db")),repo=SourceRepository(store:store)
        let source=try SourceCodec.decode(JSONSerialization.data(withJSONObject:[
            "bookSourceUrl":"https://example.test",
            "ruleContent":["content":"$.body","contentBatch":"java.cacheContent(result[0],'first'); java.cacheContent(result[0],'duplicate'); throw Error('fixture');","maxBatchSize":2]
        ]))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let chapters=["one","three"].enumerated().map{i,n in ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/"+n),"index":.integer(Int64(i)),"title":.string(n)])}
        try store.addBookWithChapters(book,chapters:chapters)
        let job=OfflineJob(bookID:book.id,origin:source.url,urls:chapters.map(\.url))
        try store.setOfflineJob(job)
        let fixture=Fixture(),cache=ChapterCache(folder:folder.appendingPathComponent("cache"))
        try await OfflineDownloader(repository:repo,transport:fixture,cache:cache).run(job:job,book:book,chapters:chapters,source:source,allowBatchScript:true){_ in}
        XCTAssertEqual(try store.offlineURLs(bookID:book.id),Set([chapters[0].url]))
        XCTAssertEqual(try store.offlineChapter(bookID:book.id,url:chapters[0].url)?.text,"first")
        XCTAssertEqual(try store.offlineJob(bookID:book.id),job)
        let requests=await fixture.history();XCTAssertTrue(requests.isEmpty)
    }
    func testMainBatchImportAndSingleFallback()async throws{
        let program="""
        const config={bookSourceUrl:'https://example.test',bookSourceName:'fixture',maxBatchSize:2};
        function search(){return []}
        function getChapters(){return []}
        function getContent(chapter,book){return '单章:'+chapter.title}
        function getContentBatch(chapters,book){java.cacheContent(chapters[0],'批量:'+chapters[0].title)}
        """
        let preview=try await MainSourceEngine.inspect(program)
        XCTAssertEqual(BatchChapterLoader.size(for:preview),2)
        XCTAssertFalse(preview.enabled)
        var fields=preview.fields;fields["enabled"] = .bool(true);fields["bookSourceEnabled"] = .bool(true)
        let source=SourceDocument(kind:.book,fields:fields)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db")),repo=SourceRepository(store:store)
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let chapters=["one","two"].enumerated().map{i,n in ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/"+n),"index":.integer(Int64(i)),"title":.string(n)])}
        try store.addBookWithChapters(book,chapters:chapters)
        let job=OfflineJob(bookID:book.id,origin:source.url,urls:chapters.map(\.url))
        try store.setOfflineJob(job)
        let fixture=Fixture(),cache=ChapterCache(folder:folder.appendingPathComponent("cache"))
        try await OfflineDownloader(repository:repo,transport:fixture,cache:cache).run(job:job,book:book,chapters:chapters,source:source,allowBatchScript:true){_ in}
        XCTAssertEqual(try store.offlineChapter(bookID:book.id,url:chapters[0].url)?.text,"批量:one")
        XCTAssertEqual(try store.offlineChapter(bookID:book.id,url:chapters[1].url)?.text,"单章:two")
        let requests=await fixture.history();XCTAssertTrue(requests.isEmpty)
        for invalid in [
            program.replacingOccurrences(of:"maxBatchSize:2",with:"maxBatchSize:1"),
            program.replacingOccurrences(of:"maxBatchSize:2",with:"maxBatchSize:2.5"),
            program.replacingOccurrences(of:",maxBatchSize:2",with:""),
            program.replacingOccurrences(of:"function getContentBatch",with:"function otherBatch")
        ]{
            do{_ = try await MainSourceEngine.inspect(invalid);XCTFail("invalid pair")}catch{}
        }
    }
    func testBatchRejectsInvalidIdentityAndPaidChapter()async throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body","contentBatch":"java.cacheContent(result[0],'valid');java.cacheContent(0,'wrong')","maxBatchSize":3}}"#.utf8))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/one"),"index":.integer(0)])
        let grant=SearchPermission(sourceID:source.id,origin:try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!)),allowScript:true,allowScriptNetwork:true)
        let fixture=Fixture(),loader=BatchChapterLoader(transport:fixture)
        do{_ = try await loader.load(source:source,book:book,chapters:[chapter],permission:grant);XCTFail("numeric identity")}catch{}
        var fields=chapter.fields;fields["isPay"] = .bool(true)
        do{_ = try await loader.load(source:source,book:book,chapters:[ChapterRecord(fields:fields)],permission:grant);XCTFail("paid chapter")}catch{}
        let paths=await fixture.history();XCTAssertTrue(paths.isEmpty)
    }
    func testSkipBrokenChapterRetryOnlyGapAndProtectNewRun() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SQLiteSourceStore(file: folder.appendingPathComponent("db"))
        let source = try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body"}}"#.utf8))[0]
        let book = LibraryRecord(fields:["bookUrl":.string(source.url + "/book"), "origin":.string(source.url)])
        let chapters = ["one","two","three"].enumerated().map { i, name in
            ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(source.url+"/"+name),"index":.integer(Int64(i)),"title":.string(name)])
        }
        try store.addBookWithChapters(book, chapters: chapters)
        let job = OfflineJob(bookID: book.id, origin: source.url, urls: chapters.map(\.url))
        try store.replaceOfflineJob(job, expected: nil)
        let transport = Fixture()
        let runner = OfflineDownloader(repository: SourceRepository(store: store), transport: transport, cache: ChapterCache(folder: folder.appendingPathComponent("cache")))
        try await runner.run(job: job, book: book, chapters: chapters, source: source) { value in
            if value.stopped {
                XCTAssertEqual(value.failed, 1)
                XCTAssertEqual(value.completed, 2)
                XCTAssertTrue(value.summary.contains("第 2 章"))
            }
        }
        XCTAssertEqual(try store.offlineURLs(bookID: book.id), [chapters[0].url, chapters[2].url])
        let next = OfflineJob(bookID: book.id, origin: source.url, urls: job.urls)
        let snapshot = try store.offlineSnapshot(for: job)
        try store.verifyOfflineSnapshot(snapshot)
        try store.replaceOfflineJob(next, expected: job)
        XCTAssertThrowsError(try store.verifyOfflineSnapshot(snapshot))
        XCTAssertThrowsError(try store.saveOffline(OfflineChapter(title:"stale",text:"stale"),chapter:chapters[1],job:job,snapshot:snapshot))
        XCTAssertThrowsError(try store.cancelOfflineJob(job))
        XCTAssertThrowsError(try store.replaceOfflineJob(job, expected: nil))
        await transport.allow()
        try await runner.run(job: next, book: book, chapters: chapters, source: source) { _ in }
        let paths = await transport.history()
        XCTAssertEqual(paths, ["/one", "/two", "/three", "/two"])
        try store.cancelOfflineJob(next)
        XCTAssertEqual(try store.offlineURLs(bookID: book.id), Set(job.urls))
        XCTAssertNil(try store.offlineJob(bookID: book.id))
    }

    func testPauseAtFirstCommitResumeAfterReopeningAndRejectDestructiveRefresh() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let file = folder.appendingPathComponent("db")
        let store = SQLiteSourceStore(file:file)
        let source = try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body"}}"#.utf8))[0]
        let book = LibraryRecord(fields:["bookUrl":.string(source.url + "/book"),"origin":.string(source.url)])
        let chapters = (0..<66).map { i in
            ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(source.url + "/c\(i)"),"index":.integer(Int64(i)),"title":.string("章\(i)")])
        }
        try store.addBookWithChapters(book,chapters:chapters)
        let job = OfflineJob(bookID:book.id,origin:source.url,urls:chapters.map(\.url))
        try store.setOfflineJob(job)
        let transport = Fixture()
        let cache = ChapterCache(folder:folder.appendingPathComponent("temporary"))
        let work = Task {
            let runner = OfflineDownloader(repository:SourceRepository(store:store),transport:transport,cache:cache)
            try await runner.run(job:job,book:book,chapters:chapters,source:source) { value in
                if value.completed == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { try await work.value; XCTFail("expected pause") } catch is CancellationError {}
        let reopened = SQLiteSourceStore(file:file)
        XCTAssertEqual(try reopened.offlineURLs(bookID:book.id), [chapters[0].url])
        let saved = try XCTUnwrap(reopened.offlineJob(bookID:book.id))
        try await cache.clear()
        let runner = OfflineDownloader(repository:SourceRepository(store:reopened),transport:transport,cache:cache)
        try await runner.run(job:saved,book:book,chapters:chapters,source:source) { _ in }
        let requests = await transport.history()
        XCTAssertEqual(requests,(0..<66).map { "/c\($0)" })
        try reopened.cancelOfflineJob(saved)
        XCTAssertThrowsError(try reopened.replaceChapters(bookID:book.id,chapters:Array(chapters.dropFirst()),expected:book,refreshed:book))
        XCTAssertEqual(try reopened.offlineURLs(bookID:book.id),Set(job.urls))
        XCTAssertEqual(try reopened.chapters(bookID:book.id),chapters)
    }

    func testLargeSelectionSurvivesReopenAndSourceSwitch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("db")
        let store = SQLiteSourceStore(file: file)
        let old = LibraryRecord(fields:["bookUrl":.string("book"),"origin":.string("source")])
        let chapters = (0..<6001).map { i in
            ChapterRecord(fields:["bookUrl":.string(old.id),"url":.string("c\(i)"),"index":.integer(Int64(i))])
        }
        try store.addBookWithChapters(old, chapters: chapters)
        let job = OfflineJob(bookID: old.id, origin: "source", urls: chapters.map(\.url))
        try store.setOfflineJob(job)
        let last = try XCTUnwrap(chapters.last)
        try store.saveOffline(OfflineChapter(title:"末章", text:"结束"), chapter:last, job:job)
        let reopened = SQLiteSourceStore(file:file)
        XCTAssertEqual(try reopened.offlineJob(bookID:old.id), job)
        let new = LibraryRecord(fields:["bookUrl":.string("new"),"origin":.string("other"),"durChapterIndex":.integer(0)])
        let replacement = ChapterRecord(fields:["bookUrl":.string(new.id),"url":.string("ch"),"index":.integer(0)])
        try reopened.switchBook(expected:old, replacement:new, chapters:[replacement])
        XCTAssertEqual(try reopened.book(id:old.id),old)
        XCTAssertEqual(try reopened.book(id:new.id),new)
        XCTAssertEqual(try reopened.offlineChapter(bookID:old.id,url:last.url)?.text,"结束")
        XCTAssertEqual(try reopened.offlineJob(bookID:old.id),job)
    }

    func testResumeAndClear()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db")),repo=SourceRepository(store:store)
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body"}}"#.utf8))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"name":.string("书")])
        let chapters=["one","two"].enumerated().map{i,n in ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/"+n),"index":.integer(Int64(i)),"title":.string(n)])}
        try store.addBookWithChapters(book,chapters:chapters)
        let job=OfflineJob(bookID:book.id,origin:source.url,urls:chapters.map(\.url))
        try store.setOfflineJob(job)
        let fixture=Fixture(),cache=ChapterCache(folder:folder.appendingPathComponent("cache"))
        let runner=OfflineDownloader(repository:repo,transport:fixture,cache:cache)
        try await runner.run(job:job,book:book,chapters:chapters,source:source){_ in}
        XCTAssertEqual(try store.offlineURLs(bookID:book.id),[chapters[0].url])
        let renewed=OfflineJob(bookID:book.id,origin:source.url,urls:job.urls)
        try store.setOfflineJob(renewed)
        XCTAssertThrowsError(try store.saveOffline(OfflineChapter(title:"x",text:"x"),chapter:chapters[1],job:job))
        await fixture.allow()
        try await runner.run(job:renewed,book:book,chapters:chapters,source:source){_ in}
        let paths=await fixture.history()
        XCTAssertEqual(paths,["/one","/two","/two"])
        XCTAssertEqual(try store.offlineURLs(bookID:book.id),Set(job.urls))
        try await cache.clear()
        XCTAssertEqual(try store.offlineChapter(bookID:book.id,url:chapters[0].url)?.text,"正文")
        try store.clearOffline(bookID:book.id,removeContent:false)
        XCTAssertNil(try store.offlineJob(bookID:book.id))
        XCTAssertThrowsError(try store.saveOffline(OfflineChapter(title:"x",text:"x"),chapter:chapters[0],job:job))
        XCTAssertEqual(try store.offlineURLs(bookID:book.id).count,2)
        try store.clearOffline(bookID:book.id,removeContent:true)
        XCTAssertTrue(try store.offlineURLs(bookID:book.id).isEmpty)
        XCTAssertEqual(try store.books(),[book])
    }
    func testShelfEditAndDelete()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("原名"),"origin":.string("source"),"durChapterPos":.integer(12)])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("one"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let job=OfflineJob(bookID:book.id,origin:"source",urls:["one"]);try store.setOfflineJob(job)
        try store.saveOffline(OfflineChapter(title:"x",text:"y"),chapter:chapter,job:job)
        try store.editShelf(bookID:book.id,title:"其他",author:"",group:"收藏")
        let changed=try XCTUnwrap(store.book(id:book.id))
        XCTAssertEqual(changed.title,"原名");XCTAssertEqual(changed.characterOffset,12)
        XCTAssertEqual(ShelfQuery.filter([changed],keyword:"收藏"),[changed])
        XCTAssertThrowsError(try store.deleteShelf(ids:["book","missing"]))
        XCTAssertNotNil(try store.offlineJob(bookID:book.id))
        try store.deleteShelf(ids:["book"])
        XCTAssertNil(try store.offlineJob(bookID:book.id));XCTAssertTrue(try store.offlineURLs(bookID:book.id).isEmpty)
    }
    func testTOCRefreshRetainsOnlyUnchangedDownloads()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"origin":.string("source")])
        func chapter(_ url:String,_ index:Int,_ title:String)->ChapterRecord{
            ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(url),"index":.integer(Int64(index)),"title":.string(title)])
        }
        let a=chapter("a",0,"A"),b=chapter("b",1,"B"),c=chapter("c",2,"C")
        try store.addBookWithChapters(book,chapters:[a,b,c])
        let job=OfflineJob(bookID:book.id,origin:"source",urls:["a","b","c"])
        try store.setOfflineJob(job)
        for item in [a,b,c]{try store.saveOffline(OfflineChapter(title:item.title,text:"正文"),chapter:item,job:job)}
        let reordered=chapter("a",1,"A"),changed=chapter("b",0,"changed")
        try store.replaceChapters(bookID:book.id,chapters:[changed,reordered])
        XCTAssertEqual(try store.offlineURLs(bookID:book.id),["a"])
        XCTAssertEqual(try store.offlineChapter(bookID:book.id,url:"a")?.text,"正文")
        XCTAssertNil(try store.offlineJob(bookID:book.id))
        XCTAssertThrowsError(try store.replaceChapters(bookID:book.id,chapters:[reordered,reordered]))
        XCTAssertEqual(try store.offlineURLs(bookID:book.id),["a"])
    }
    func testTOCInvalidatesJob()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"origin":.string("source")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("one"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let job=OfflineJob(bookID:book.id,origin:"source",urls:["one"]);try store.setOfflineJob(job)
        try store.replaceChapters(bookID:book.id,chapters:[chapter])
        XCTAssertNil(try store.offlineJob(bookID:book.id))
        XCTAssertThrowsError(try store.saveOffline(OfflineChapter(title:"x",text:"y"),chapter:chapter,job:job))
    }
}
