import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NetworkCore

private final class ErrorFixture:URLProtocol,@unchecked Sendable {
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        let response=HTTPURLResponse(url:request.url!,statusCode:404,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"text/plain; charset=utf-8","ETag":"test"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data("missing".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
final class HTTPResponseTests:XCTestCase {
    func testOptInHTTPErrorResponse() async throws {
        let client=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[ErrorFixture.self])
        let request=SourceRequest(url:URL(string:"https://example.test/missing")!)
        do { _=try await client.perform(request);XCTFail("default must reject HTTP errors") } catch NetworkError.httpStatus(404) {}
        let response=try await client.perform(request,acceptHTTPError:true)
        XCTAssertEqual(response.status,404)
        XCTAssertEqual(response.headers["etag"],"test")
        XCTAssertEqual(try response.text(),"missing")
    }
}
