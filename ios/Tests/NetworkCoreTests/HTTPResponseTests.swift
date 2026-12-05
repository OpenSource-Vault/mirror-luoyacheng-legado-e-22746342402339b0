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
private final class CheckpointProbe:@unchecked Sendable{
    private let lock=NSLock()
    private var count=0
    private let allowed:Int
    init(allowed:Int){self.allowed=allowed}
    func check()->Bool{lock.lock();defer{lock.unlock()};count+=1;return count<=allowed}
}
final class HTTPResponseTests:XCTestCase {
    func testAuthorizedHTTPClientsShareQuotaAndRejectRevokedLease()async throws{
        let store=SourceAuthorizationStore(maxRequests:2,maxConcurrent:1)
        let url=URL(string:"https://example.test/missing")!,origin=try XCTUnwrap(HTTPSOrigin(url))
        let request=SourceRequest(url:url)
        let a=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let b=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60),allowScriptNetwork:true)
        let first=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[ErrorFixture.self])
        let second=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[ErrorFixture.self])
        _=try await first.performAuthorized(request,authorization:a,acceptHTTPError:true)
        _=try await second.performAuthorized(request,authorization:b,capability:.script,acceptHTTPError:true)
        do{_=try await first.performAuthorized(request,authorization:a,acceptHTTPError:true);XCTFail("shared quota exceeded")}catch NetworkError.authorizationQuota{}
        try store.revoke(sourceKey:"a")
        do{_=try await second.performAuthorized(request,authorization:b,capability:.script,acceptHTTPError:true);XCTFail("revoked lease")}catch NetworkError.authorizationDenied{}
    }
    func testAuthorizationCheckpointsRejectResponse()async throws{
        let client=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[ErrorFixture.self])
        let request=SourceRequest(url:URL(string:"https://example.test/missing")!)
        for allowed in [0,2,4]{
            let probe=CheckpointProbe(allowed:allowed)
            do{
                _=try await client.perform(request,acceptHTTPError:true,authorizationCheck:{probe.check()})
                XCTFail("authorization must stop response")
            }catch NetworkError.authorizationDenied{}
        }
    }
    func testPerRequestLimitCannotExceedClientCap() async throws {
        let client=SourceHTTPClient(cookiesEnabled:false,maxBytes:8,protocolClasses:[ErrorFixture.self])
        let request=SourceRequest(url:URL(string:"https://example.test/missing")!)
        do{_=try await client.perform(request,acceptHTTPError:true,responseLimit:4);XCTFail("expected body limit")}catch NetworkError.bodyTooLarge{}
        let response=try await client.perform(request,acceptHTTPError:true,responseLimit:8)
        XCTAssertEqual(response.data.count,7)
        let small=SourceHTTPClient(cookiesEnabled:false,maxBytes:4,protocolClasses:[ErrorFixture.self])
        do{_=try await small.perform(request,acceptHTTPError:true,responseLimit:8);XCTFail("cannot raise client cap")}catch NetworkError.bodyTooLarge{}
    }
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
