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
private final class RetryFixture:URLProtocol,@unchecked Sendable{
    private static let lock=NSLock()
    private static var attempts=0
    static func reset(){lock.lock();attempts=0;lock.unlock()}
    static func count()->Int{lock.lock();defer{lock.unlock()};return attempts}
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        Self.lock.lock();Self.attempts+=1;let attempt=Self.attempts;Self.lock.unlock()
        let response=HTTPURLResponse(url:request.url!,statusCode:attempt==1 ? 503:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"text/plain"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data("fixture".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
private final class DelayedHeaderFixture:URLProtocol,@unchecked Sendable{
    private static let lock=NSLock()
    private static var started=false
    private static var stopped=false
    static func reset(){lock.lock();started=false;stopped=false;lock.unlock()}
    static func state()->(Bool,Bool){lock.lock();defer{lock.unlock()};return(started,stopped)}
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        Self.lock.lock();Self.started=true;Self.lock.unlock()
        // Intentionally do not deliver headers. Cancellation must stop this
        // request instead of waiting for the server/resource timeout.
    }
    override func stopLoading(){Self.lock.lock();Self.stopped=true;Self.lock.unlock()}
}
private final class CheckpointProbe:@unchecked Sendable{
    private let lock=NSLock()
    private var count=0
    private let allowed:Int
    init(allowed:Int){self.allowed=allowed}
    func check()->Bool{lock.lock();defer{lock.unlock()};count+=1;return count<=allowed}
}
final class HTTPResponseTests:XCTestCase {
    func testTypedExecutorRejectsInvalidHostConfirmationAndRevocationBeforeTransport()async throws{
        RetryFixture.reset()
        let url=URL(string:"https://example.test/retry")!,origin=try XCTUnwrap(HTTPSOrigin(url))
        let store=SourceAuthorizationStore(maxRequests:1,maxConcurrent:1)
        let lease=try store.grant(sourceKey:"confirmed",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let context=try AuthorizedRequestContext(sourceID:"confirmed",origin:origin,lease:lease,issuer:store,capability:.page)
        let client=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[RetryFixture.self])
        let request=SourceRequest(url:url)
        do{_=try await SourceRequestExecutor.execute(request,context:context,client:client,additionalCheck:{false});XCTFail("disabled host confirmation")}
        catch NetworkError.authorizationDenied{}
        let foreign=SourceRequest(url:URL(string:"https://other.test/retry")!)
        do{_=try await SourceRequestExecutor.execute(foreign,context:context,client:client);XCTFail("foreign origin")}
        catch NetworkError.authorizationDenied{}
        XCTAssertEqual(RetryFixture.count(),0)
        try store.revoke(sourceKey:"confirmed")
        do{_=try await SourceRequestExecutor.execute(request,context:context,client:client);XCTFail("revoked lease")}
        catch NetworkError.authorizationDenied{}
        XCTAssertEqual(RetryFixture.count(),0)
    }
    func testAuthorizedExecutorSharesReceivedBytesAcrossClients()async throws{
        let url=URL(string:"https://example.test/missing")!,origin=try XCTUnwrap(HTTPSOrigin(url))
        let store=SourceAuthorizationStore(maxReceivedBytes:10)
        let lease=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let context=try AuthorizedRequestContext(sourceID:"a",origin:origin,lease:lease,issuer:store,capability:.page)
        let a=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[ErrorFixture.self])
        let b=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[ErrorFixture.self])
        let result=try await SourceRequestExecutor.execute(SourceRequest(url:url),context:context,client:a,acceptHTTPError:true)
        XCTAssertEqual(result.data.count,7)
        do{_=try await SourceRequestExecutor.execute(SourceRequest(url:url),context:context,client:b,acceptHTTPError:true);XCTFail("shared byte quota")}catch NetworkError.authorizationQuota{}
        do{_=try await SourceRequestExecutor.execute(SourceRequest(url:url),context:context,client:a,acceptHTTPError:true);XCTFail("exhausted quota")}catch NetworkError.authorizationQuota{}
    }
    func testAuthorizedRetryConsumesSharedQuotaAndOnlyRetriesTransientGET()async throws{
        RetryFixture.reset()
        let url=URL(string:"https://example.test/retry")!,origin=try XCTUnwrap(HTTPSOrigin(url))
        let store=SourceAuthorizationStore(maxRequests:2,maxConcurrent:1)
        let lease=try store.grant(sourceKey:"retry",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let client=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[RetryFixture.self])
        let result=try await client.performAuthorized(SourceRequest(url:url,retry:1),authorization:lease)
        XCTAssertEqual(result.status,200)
        XCTAssertEqual(RetryFixture.count(),2)
        do{_=try await client.performAuthorized(SourceRequest(url:url),authorization:lease);XCTFail("quota")}catch NetworkError.authorizationQuota{}
        let post=SourceRequest(url:url,method:.post,retry:1)
        do{_=try await client.performAuthorized(post,authorization:lease);XCTFail("POST retry")}catch NetworkError.invalidConfiguration{}
    }
    func testRetryCannotBypassQuota()async throws{
        RetryFixture.reset()
        let url=URL(string:"https://example.test/retry")!,origin=try XCTUnwrap(HTTPSOrigin(url))
        let store=SourceAuthorizationStore(maxRequests:1,maxConcurrent:1)
        let lease=try store.grant(sourceKey:"retry",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let client=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[RetryFixture.self])
        do{_=try await client.performAuthorized(SourceRequest(url:url,retry:2),authorization:lease);XCTFail("quota")}catch NetworkError.authorizationQuota{}
        XCTAssertEqual(RetryFixture.count(),1)
    }
    func testRevocationCancelsRequestWaitingForHeaders()async throws{
        DelayedHeaderFixture.reset()
        let store=SourceAuthorizationStore()
        let url=URL(string:"https://example.test/slow")!,origin=try XCTUnwrap(HTTPSOrigin(url))
        let lease=try store.grant(sourceKey:"slow",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let client=SourceHTTPClient(cookiesEnabled:false,protocolClasses:[DelayedHeaderFixture.self])
        let completed=expectation(description:"revoked request returns")
        let task=Task{
            defer{completed.fulfill()}
            do{_=try await client.performAuthorized(SourceRequest(url:url),authorization:lease);XCTFail("revoked body")}
            catch NetworkError.authorizationDenied{}
            catch{XCTFail("wrong error: "+String(describing:error))}
        }
        defer{task.cancel()}
        for _ in 0..<200{
            if DelayedHeaderFixture.state().0{break}
            try await Task.sleep(nanoseconds:10_000_000)
        }
        XCTAssertTrue(DelayedHeaderFixture.state().0)
        try store.revoke(sourceKey:"slow")
        await fulfillment(of:[completed],timeout:3)
        for _ in 0..<100{
            if DelayedHeaderFixture.state().1{break}
            try await Task.sleep(nanoseconds:10_000_000)
        }
        XCTAssertTrue(DelayedHeaderFixture.state().1)
    }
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
