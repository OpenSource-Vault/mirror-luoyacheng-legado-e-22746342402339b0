import XCTest
import Foundation
import SourceCore

final class LocalReaderAPITests:XCTestCase{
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
