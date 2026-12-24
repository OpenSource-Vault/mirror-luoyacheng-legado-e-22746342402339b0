import XCTest
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore
import ContentCore
import StorageCore
import OfflineCore

/// Deterministic replay only. This transport never opens a socket.
private actor ChainFixture:BookPageTransport {
    let pages:[String:String]
    let html:Bool
    private var visits:[SourceRequest]=[]
    init(pages:[String:String],html:Bool=false){self.pages=pages;self.html=html}
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        guard permission.allows(request),let text=pages[request.url.path] else{throw SearchFailure.invalidResponse}
        visits.append(request)
        return SourceResponse(data:Data(text.utf8),url:request.url,status:200,contentType:html ? "text/html":"application/json",charset:nil)
    }
    func requests()->[SourceRequest]{visits}
}
final class SourceChainTests:XCTestCase {
    private enum Scenario {case json,post,script,html,pages,listed}
    private func run(_ scenario:Scenario,diagnostic:Bool=false)async throws{
        let html=scenario == .html,listed=scenario == .listed,paged=scenario == .pages || listed,script=scenario == .script,post=scenario == .post
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:"https://chain.example.test")!))
        let search=post ? #"/search,{"method":"POST","body":"q={{key}}"}"#:script ? "/search?p={{page+1}}":"/search?q={{key}}"
        var definition:[String:Any]=[
            "bookSourceUrl":origin.display,"bookSourceName":"chain","searchUrl":search,
            "ruleSearch":["bookList":"$.books[*]","name":"$.name","bookUrl":"$.url"],
            "ruleBookInfo":["name":"$.name","tocUrl":"$.toc"],
            "ruleToc":["chapterList":"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url","updateTime":"$.tag"],
            "ruleContent":["content":"$.body"]
        ]
        var pages=[
            "/search":#"{"books":[{"name":"书","url":"/book"}]}"#,
            "/book":#"{"name":"书","toc":"/toc"}"#,
            "/toc":#"{"chapters":[{"name":"一","url":"/read","tag":"2026-12-06"}]}"#,
            "/read":#"{"body":"正文一"}"#
        ]
        if script{
            definition["ruleSearch"]=["bookList":"$.books[*]","name":"$.name@js:result","bookUrl":"$.url@js:result"]
            definition["ruleToc"]=["chapterList":"$.chapters[*]","chapterName":"$.name@js:result","chapterUrl":"$.url@js:result","updateTime":"$.tag"]
            definition["ruleContent"]=["content":"$.body@js:result"]
        }
        if html{
            definition["ruleSearch"]=["bookList":"@CSS:div.book","name":"@CSS:a@text","bookUrl":"@CSS:a@href"]
            definition["ruleBookInfo"]=["name":"@CSS:h1@text","tocUrl":"@CSS:a@href"]
            definition["ruleToc"]=["chapterList":"@CSS:li","chapterName":"@CSS:a@text","chapterUrl":"@CSS:a@href"]
            definition["ruleContent"]=["content":"@CSS:div.content@text"]
            pages=["/search":"<div class='book'><a href='/book'>书</a></div>",
                   "/book":"<h1>书</h1><a href='/toc'>目录</a>",
                   "/toc":"<ul><li><a href='/read'>一</a></li></ul>",
                   "/read":"<div class='content'>正文一</div>"]
        }
        if paged{
            definition["ruleToc"]=["chapterList":"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url","nextTocUrl":"$.next"]
            definition["ruleContent"]=["content":"$.body","nextContentUrl":"$.next"]
            pages["/toc"]=#"{"chapters":[{"name":"一","url":"/read"}],"next":"/toc2"}"#
            pages["/toc2"]=#"{"chapters":[{"name":"二","url":"/second"}]}"#
            pages["/read"]=#"{"body":"正文一","next":"/read2"}"#
            pages["/read2"]=#"{"body":"正文二"}"#
            if listed{
                definition["ruleToc"]=["chapterList":"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url","nextTocUrl":"$.next[*]"]
                definition["ruleContent"]=["content":"$.body","nextContentUrl":"$.next[*]"]
                pages["/toc"]=#"{"chapters":[{"name":"一","url":"/read"}],"next":["/toc2","/toc3"]}"#
                pages["/toc2"]=#"{"chapters":[{"name":"二","url":"/second"}],"next":["/must-not-follow"]}"#
                pages["/toc3"]=#"{"chapters":[{"name":"三","url":"/third"}]}"#
                pages["/read"]=#"{"body":"正文一","next":["/read2","/read3"]}"#
                pages["/read2"]=#"{"body":"正文二","next":["/must-not-follow"]}"#
                pages["/read3"]=#"{"body":"正文三"}"#
            }
        }
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let dbURL=folder.appendingPathComponent("db.sqlite"),db=SQLiteSourceStore(file:dbURL)
        let imported=try SourceCodec.decode(JSONSerialization.data(withJSONObject:definition))
        _=try db.merge(imported)
        let source=try XCTUnwrap(db.load().first)
        XCTAssertEqual(source,imported.first)
        let store=SourceAuthorizationStore()
        let lease=try store.grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(120),allowPOST:post)
        let permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowScript:script,authorization:lease)
        let fixture=ChainFixture(pages:pages,html:html)
        let plan=try await SearchPlan.prepare(source:source,keyword:"甲 &",permission:permission,allowScript:script,transport:fixture)
        if post{XCTAssertEqual(plan.request.method,.post);XCTAssertEqual(plan.request.body,Data("q=%E7%94%B2+%26".utf8))}
        if script{XCTAssertEqual(plan.request.url.query,"p=2")}
        let response=try await fixture.fetchPage(plan.request,source:source,permission:plan.permission)
        let hits=try await plan.parseOnline(response,transport:fixture)
        let hit=try XCTUnwrap(hits.first)
        XCTAssertEqual(hits.count,1);XCTAssertEqual(hit.name,"书")
        let detail=try await BookDetailPlan(source:source,hit:hit,permission:plan.permission).load(using:fixture)
        XCTAssertEqual(detail.book.title,"书")
        XCTAssertEqual(detail.chapters.map(\.title),listed ? ["一","二","三"]:(paged ? ["一","二"]:["一"]))
        if !html && !paged{XCTAssertEqual(detail.chapters.first?.fields["tag"],.string("2026-12-06"))}
        XCTAssertEqual(detail.chapters.first?.fields["baseUrl"],.string(origin.display+"/toc"))
        try db.addBookWithChapters(detail.book,chapters:detail.chapters)
        let reopened=SQLiteSourceStore(file:dbURL)
        let book=try XCTUnwrap(reopened.book(id:detail.book.id))
        let chapters=try reopened.chapters(bookID:book.id)
        XCTAssertEqual(chapters,detail.chapters)
        let chapter=try XCTUnwrap(chapters.first)
        let contentPlan=try ChapterContentPlan(source:source,book:book,chapter:chapter,permission:plan.permission,knownChapters:chapters)
        let cache=ChapterCache(folder:folder.appendingPathComponent("cache"))
        let loader=diagnostic ? ChapterLoader(transport:fixture):ChapterLoader(transport:fixture,cache:cache)
        let content=try await loader.load(contentPlan,refresh:true)
        XCTAssertEqual(content.text,listed ? "正文一\n\n正文二\n\n正文三":(paged ? "正文一\n\n正文二":"正文一"))
        let visits=await fixture.requests()
        XCTAssertEqual(visits.map{$0.url.path},listed ? ["/search","/book","/toc","/toc2","/toc3","/read","/read2","/read3"]:(paged ? ["/search","/book","/toc","/toc2","/read","/read2"]:["/search","/book","/toc","/read"]))
        if diagnostic{
            let cached=try await cache.read(contentPlan.cacheKey)
            XCTAssertNil(cached)
        }else{
            let cached=try await loader.load(contentPlan)
            XCTAssertEqual(cached,content)
            let after=await fixture.requests()
            XCTAssertEqual(after.count,visits.count)
            let anchor = ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:1)
            _ = try reopened.updateReading(expected:book,position:anchor,bookmark:nil)
            let durable = SQLiteSourceStore(file:dbURL)
            let resumed = try XCTUnwrap(durable.book(id:book.id))
            XCTAssertEqual(resumed.readingPosition,anchor)
            let job = OfflineJob(bookID:book.id,origin:source.url,urls:[chapter.url])
            try durable.setOfflineJob(job)
            try await cache.clear()
            let runner = OfflineDownloader(repository:SourceRepository(store:durable),transport:fixture,cache:cache)
            try await runner.run(job:job,book:resumed,chapters:chapters,source:source,allowScript:script,allowPOST:post,authorization:lease) { _ in }
            try await cache.clear()
            XCTAssertEqual(try SQLiteSourceStore(file:dbURL).offlineChapter(bookID:book.id,url:chapter.url)?.text,content.text)
        }
        try store.revoke(sourceKey:source.id)
        do{_=try await loader.load(contentPlan,refresh:true);XCTFail("revoked network refresh")}
        catch SearchFailure.invalidResponse{}
        catch SearchFailure.permission{}
    }
    func testJSONGETChain()async throws{try await run(.json)}
    func testPOSTChain()async throws{try await run(.post)}
    func testDynamicScriptChain()async throws{try await run(.script)}
    func testHTMLDOMChain()async throws{try await run(.html)}
    func testPaginatedChain()async throws{try await run(.pages)}
    func testExplicitPageListChain()async throws{try await run(.listed)}
    func testDiagnosticUsesFullChainWithoutCache()async throws{try await run(.listed,diagnostic:true)}
}
