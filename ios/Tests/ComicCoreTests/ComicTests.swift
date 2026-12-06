import XCTest
import Foundation
import ComicCore
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore

final class ComicTests:XCTestCase{
    private func plan(rule:String="$.images[*]",paid:Bool=false,cdn:URL?=nil,grants:SourceAuthorizationStore?=nil,allowCDN:Bool=true)throws->ComicPlan{
        let source=try SourceCodec.decode(JSONSerialization.data(withJSONObject:["bookSourceUrl":"https://example.test","bookSourceType":2,"ruleContent":["content":rule]]))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"readerMediaType":.integer(2)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/chapter"),"index":.integer(0),"isPay":.bool(paid)])
        let origin=try XCTUnwrap(HTTPSOrigin(XCTUnwrap(URL(string:source.url))))
        let lease=try grants?.grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(60),approvedImageCDN:allowCDN ? cdn.flatMap{HTTPSOrigin($0)}:nil)
        return try ComicPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,authorization:lease),approvedCDN:cdn)
    }
    func testStoredManifestPOSTRequiresExplicitGrant()throws{
        let source=try SourceCodec.decode(JSONSerialization.data(withJSONObject:["bookSourceUrl":"https://example.test","bookSourceType":2,"ruleContent":["content":"$.images[*]"]]))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"readerMediaType":.integer(2)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/chapter"),"index":.integer(0),"readerChapterRequestRule":.string(#"https://example.test/chapter,{"method":"POST","body":"id=1"}"#)])
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!))
        XCTAssertThrowsError(try ComicPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin)))
        let plan=try ComicPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,allowPOST:true))
        XCTAssertEqual(plan.request.method,.post)
        XCTAssertEqual(plan.request.body,Data("id=1".utf8))
    }
    func testManifestOrderAndScope()throws{
        let plan=try plan()
        let response=SourceResponse(data:Data(#"{"images":["/a.jpg","/b.jpg","/a.jpg"]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try plan.pages(response).map(\.path),["/a.jpg","/b.jpg","/a.jpg"])
        let bad=SourceResponse(data:Data(#"{"images":["https://other.test/a.jpg"]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertThrowsError(try plan.pages(bad))
        XCTAssertThrowsError(try self.plan(rule:"@js:result"))
        XCTAssertThrowsError(try self.plan(paid:true))
    }
    func testManifestDigestAndPageRestore()throws{
        let plan=try plan()
        let a=try XCTUnwrap(URL(string:"https://example.test/a")),b=try XCTUnwrap(URL(string:"https://example.test/b"))
        let hash=try plan.manifestDigest([a,b])
        XCTAssertNotEqual(hash,try plan.manifestDigest([b,a]))
        XCTAssertEqual(hash,try plan.manifestDigest([a,b]))
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("chapter"),"index":.integer(0)])
        let saved=ReadingPosition(chapterURL:chapter.url,chapterIndex:0,chapterTitle:"",offset:1,contentDigest:hash)
        XCTAssertEqual(ComicPlan.restoredPage(saved,chapter:chapter,digest:hash,count:2),1)
        XCTAssertEqual(ComicPlan.restoredPage(saved,chapter:chapter,digest:"different",count:2),0)
        XCTAssertEqual(ComicPlan.restoredPage(saved,chapter:chapter,digest:hash,count:1),0)
    }
    func testCDNRequiresScopedLeaseAndRevocationDeniesImage()throws{
        let url=URL(string:"https://cdn.example.test/a.jpg")!,store=SourceAuthorizationStore()
        let missing=try plan(cdn:url,grants:store,allowCDN:false)
        XCTAssertThrowsError(try missing.imageRequest(url))
        let approved=try plan(cdn:url,grants:store)
        XCTAssertTrue(approved.allowsImageRequest(try approved.imageRequest(url)))
        try store.revoke(sourceKey:approved.source.id)
        XCTAssertThrowsError(try approved.imageRequest(url))
        XCTAssertFalse(approved.allowsImageRequest(SourceRequest(url:url)))
    }
    func testExplicitAnonymousCDN()throws{
        let url=try XCTUnwrap(URL(string:"https://cdn.example.test/a.jpg"))
        let plan=try plan(cdn:url)
        let response=SourceResponse(data:Data(#"{"images":["https://cdn.example.test/a.jpg"]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try plan.pages(response),[url])
        XCTAssertTrue(try plan.imageRequest(url).headers.isEmpty)
        XCTAssertNotNil(plan.anonymousCDN(url))
        XCTAssertThrowsError(try plan.imageRequest(URL(string:"https://unknown.test/a.jpg")!))
    }
    func testHTMLAndImage()throws{
        let plan=try plan(rule:"@CSS:img@src")
        let response=SourceResponse(data:Data("<img src='/a.png'><img src='/b.png'>".utf8),url:plan.request.url,status:200,contentType:"text/html",charset:nil)
        XCTAssertEqual(try plan.pages(response).map(\.path),["/a.png","/b.png"])
        let png=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAFElEQVR4nGNssDnBgA0wYRUdtBIAMucBlJBOBUcAAAAASUVORK5CYII=")!
        XCTAssertFalse(try ComicImage.thumbnail(png).isEmpty)
        XCTAssertThrowsError(try ComicImage.thumbnail(Data("<svg/>".utf8)))
    }
    func testComicSearchDetailIdentity()throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","bookSourceType":2,"searchUrl":"/search?q={{key}}","ruleSearch":{"bookList":"$.books[*]","name":"$.name","bookUrl":"$.url"},"ruleBookInfo":{"name":"$.name","tocUrl":"$.toc"},"ruleToc":{"chapterList":"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url"}}"#.utf8))[0]
        let permission=SearchPermission(sourceID:source.id,origin:try XCTUnwrap(HTTPSOrigin(try XCTUnwrap(URL(string:source.url)))))
        let search=try SearchPlan(source:source,keyword:"漫画",permission:permission)
        let response=SourceResponse(data:Data(#"{"books":[{"name":"漫画","url":"/book"}]}"#.utf8),url:search.request.url,status:200,contentType:"application/json",charset:nil)
        let hit=try XCTUnwrap(search.parse(response).first)
        let detail=try BookDetailPlan(source:source,hit:hit,permission:permission)
        let info=SourceResponse(data:Data(#"{"name":"漫画","toc":"/toc"}"#.utf8),url:detail.request.url,status:200,contentType:"application/json",charset:nil)
        let book=try detail.parseInfo(info)
        XCTAssertTrue(book.isComic)
        let toc=try detail.tocRequest(book)
        let chapters=try detail.parseTOC(SourceResponse(data:Data(#"{"chapters":[{"name":"第一话","url":"/chapter"}]}"#.utf8),url:toc.url,status:200,contentType:"application/json",charset:nil),book:book)
        XCTAssertEqual(chapters.map(\.title),["第一话"])
    }
    func testCacheAndKey()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let cache=ComicCache(folder:folder,maxBytes:1024),plan=try plan()
        let a=plan.cacheKey(URL(string:"https://example.test/a")!),b=plan.cacheKey(URL(string:"https://example.test/b")!)
        XCTAssertNotEqual(a,b)
        try await cache.write(Data(repeating:1,count:800),key:a)
        try await Task.sleep(nanoseconds:30_000_000)
        try await cache.write(Data(repeating:2,count:800),key:b)
        let old=try await cache.read(a),new=try await cache.read(b)
        XCTAssertNil(old);XCTAssertNotNil(new)
        try await cache.clear()
        let cleared=try await cache.read(b);XCTAssertNil(cleared)
    }
}
