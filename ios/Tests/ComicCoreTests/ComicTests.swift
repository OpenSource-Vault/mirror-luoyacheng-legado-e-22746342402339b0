import XCTest
import Foundation
import ComicCore
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore

final class ComicTests:XCTestCase{
    private func plan(rule:String="$.images[*]",paid:Bool=false)throws->ComicPlan{
        let source=try SourceCodec.decode(JSONSerialization.data(withJSONObject:["bookSourceUrl":"https://example.test","bookSourceType":2,"ruleContent":["content":rule]]))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"readerMediaType":.integer(2)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/chapter"),"index":.integer(0),"isPay":.bool(paid)])
        return try ComicPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:XCTUnwrap(HTTPSOrigin(XCTUnwrap(URL(string:source.url))))))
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
    func testHTMLAndImage()throws{
        let plan=try plan(rule:"@CSS:img@src")
        let response=SourceResponse(data:Data("<img src='/a.png'><img src='/b.png'>".utf8),url:plan.request.url,status:200,contentType:"text/html",charset:nil)
        XCTAssertEqual(try plan.pages(response).map(\.path),["/a.png","/b.png"])
        let png=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAFElEQVR4nGNssDnBgA0wYRUdtBIAMucBlJBOBUcAAAAASUVORK5CYII=")!
        XCTAssertFalse(try ComicImage.thumbnail(png).isEmpty)
        XCTAssertThrowsError(try ComicImage.thumbnail(Data("<svg/>".utf8)))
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
