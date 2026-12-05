import XCTest
import Foundation
import SourceCore
import SigmaCore

final class LocalReaderAPITests:XCTestCase{
    func testProviderReadsOnlyAuthorizedSnapshots(){
        let book=LibraryRecord(fields:["bookUrl":.string("book1"),"name":.string("授权书")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book1"),"url":.string("chapter1"),"title":.string("章")])
        let rss=SourceDocument(kind:.rss,fields:["sourceUrl":.string("https://example.test/feed")])
        let snap=LocalReaderSnapshot(sources:0,feeds:1,books:2,sharedSources:[rss],sharedBooks:[book],sharedChapters:["book1":[chapter]])
        func read(_ path:String)->String{
            let raw="GET \(path) HTTP/1.1\r\nHost: 127.0.0.1:18765\r\nAuthorization: Bearer fixture\r\n\r\n"
            return String(decoding:LocalReaderAPI.reply(to:Data(raw.utf8),token:"fixture",snapshot:snap) ?? Data(),as:UTF8.self)
        }
        XCTAssertTrue(read("/books/query").contains("book1"))
        XCTAssertTrue(read("/book/chapter/query?bookUrl=book1").contains("chapter1"))
        XCTAssertTrue(read("/book/chapter/query?bookUrl=private").contains("404"))
        XCTAssertTrue(read("/rssSources/query").contains("sourceUrl"))
        XCTAssertFalse(read("/bookSources/query").contains("sourceUrl"))
    }
    func testOriginalEndpointsAndBodyConsent()throws{
        let book=LibraryRecord(fields:["bookUrl":.string("book1"),"name":.string("授权书"),"readerChapterEdits":.string("private-edit")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book1"),"url":.string("chapter1"),"title":.string("章"),"index":.integer(0)])
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","bookSourceName":"fixture"}"#.utf8))[0]
        func read(_ path:String,_ snapshot:LocalReaderSnapshot,token:String="fixture")->String{
            let raw="GET \(path) HTTP/1.1\r\nHost: 127.0.0.1:18765\r\nAuthorization: Bearer \(token)\r\n\r\n"
            return String(decoding:LocalReaderAPI.reply(to:Data(raw.utf8),token:"fixture",snapshot:snapshot) ?? Data(),as:UTF8.self)
        }
        let shared=LocalReaderSnapshot(sources:1,feeds:0,books:1,sharedSources:[source],sharedBooks:[book],sharedChapters:["book1":[chapter]],sharedContent:["book1":[0:"正文 fixture"]])
        let noBody=LocalReaderSnapshot(sources:1,feeds:0,books:1,sharedBooks:[book],sharedChapters:["book1":[chapter]])
        XCTAssertTrue(read("/getBookSources",shared).contains("isSuccess"))
        XCTAssertTrue(read("/getBookSource?url=https%3A%2F%2Fexample.test",shared).contains("fixture"))
        XCTAssertTrue(read("/getChapterList?url=book1",shared).contains("chapter1"))
        XCTAssertFalse(read("/getBookshelf",shared).contains("private-edit"))
        XCTAssertFalse(read("/books/query",shared).contains("private-edit"))
        XCTAssertTrue(read("/getBookContent?url=book1&index=0",shared).contains("正文 fixture"))
        XCTAssertFalse(read("/getBookContent?url=book1&index=0",noBody).contains("正文 fixture"))
        XCTAssertFalse(read("/getBookContent?url=private&index=0",shared).contains("正文 fixture"))
        XCTAssertTrue(read("/getBookContent?url=book1&index=0",shared,token:"wrong").contains("401"))
    }
    func testRouteAllowlist(){
        XCTAssertEqual(ReaderRoute(url:URL(string:"legado-reader://shelf")!),.shelf)
        XCTAssertNil(ReaderRoute(url:URL(string:"legado-reader://shelf?url=https://example.test")!))
        XCTAssertNil(ReaderRoute(url:URL(string:"legado-reader://admin")!))
    }
    func testExplicitSourceSharing()throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","bookSourceName":"fixture","header":"private-fixture"}"#.utf8))[0]
        func call(_ snapshot:LocalReaderSnapshot)->String{
            let body=#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_source","arguments":{"url":"https://example.test"}}}"#
            let raw="POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:18765\r\nAuthorization: Bearer fixture\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n"+body
            return String(decoding:LocalReaderAPI.reply(to:Data(raw.utf8),token:"fixture",snapshot:snapshot) ?? Data(),as:UTF8.self)
        }
        XCTAssertFalse(call(LocalReaderSnapshot(sources:1,feeds:0,books:0)).contains("private-fixture"))
        XCTAssertTrue(call(LocalReaderSnapshot(sources:1,feeds:0,books:0,sharedSources:[source])).contains("private-fixture"))
    }
    func testAuthenticatedReadOnlyAPI(){
        let snap=LocalReaderSnapshot(sources:3,feeds:2,books:1)
        func request(_ path:String,token:String="fixture",origin:String="")->String{
            let request="GET \(path) HTTP/1.1\r\nHost: 127.0.0.1:18765\r\nAuthorization: Bearer \(token)\r\n"+origin+"\r\n"
            return String(decoding:LocalReaderAPI.reply(to:Data(request.utf8),token:"fixture",snapshot:snap) ?? Data(),as:UTF8.self)
        }
        XCTAssertTrue(request("/v1/summary").contains("\"books\":1"))
        XCTAssertTrue(request("/v1/summary",token:"bad").contains("401"))
        XCTAssertTrue(request("/v1/summary",origin:"Origin: https://example.test\r\n").contains("403"))
        XCTAssertFalse(request("/admin").contains("\"books\""))
        let body=#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#
        let raw="POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:18765\r\nAuthorization: Bearer fixture\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n"+body
        XCTAssertTrue(String(decoding:LocalReaderAPI.reply(to:Data(raw.utf8),token:"fixture",snapshot:snap) ?? Data(),as:UTF8.self).contains("reader_summary"))
    }
}
