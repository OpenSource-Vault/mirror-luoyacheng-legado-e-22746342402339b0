import XCTest
import Foundation
import NetworkCore

private final class FixtureClock:@unchecked Sendable{
    private let lock=NSLock()
    private var value=Date(timeIntervalSince1970:1000)
    func now()->Date{lock.lock();defer{lock.unlock()};return value}
    func advance(_ seconds:TimeInterval){lock.lock();defer{lock.unlock()};value=value.addingTimeInterval(seconds)}
}
final class SourceAuthorizationTests:XCTestCase{
    func testParallelOperationScopesExpireIndependentlyAndRevokeTogether()throws{
        let clock=FixtureClock(),store=SourceAuthorizationStore(now:{clock.now()})
        let url=try XCTUnwrap(URL(string:"https://example.test")),origin=try XCTUnwrap(HTTPSOrigin(url))
        let search=try store.grant(sourceKey:"a",origin:origin,expiresAt:clock.now().addingTimeInterval(10),allowScriptNetwork:true,purpose:.search)
        let detail=try store.grant(sourceKey:"a",origin:origin,expiresAt:clock.now().addingTimeInterval(60),allowPOST:true,allowLogin:true,purpose:.detail)
        XCTAssertNotEqual(search.operationID,detail.operationID)
        XCTAssertEqual(search.generationAtIssue,detail.generationAtIssue)
        XCTAssertTrue(search.isActive(capability:.script))
        XCTAssertFalse(detail.isActive(capability:.script))
        XCTAssertFalse(search.isActive(capability:.login))
        XCTAssertTrue(detail.isActive(capability:.login))
        XCTAssertFalse(search.allows(SourceRequest(url:url,method:.post),capability:.page))
        XCTAssertTrue(detail.allows(SourceRequest(url:url,method:.post),capability:.page))
        clock.advance(11)
        XCTAssertFalse(search.isActive(capability:.page))
        XCTAssertTrue(detail.isActive(capability:.page))
        try store.revoke(sourceKey:"a")
        XCTAssertFalse(detail.isActive(capability:.page))
        let fresh=try store.grant(sourceKey:"a",origin:origin,expiresAt:clock.now().addingTimeInterval(60))
        XCTAssertGreaterThan(fresh.generationAtIssue,detail.generationAtIssue)
        XCTAssertFalse(detail.isActive(capability:.login))
        XCTAssertTrue(fresh.isActive(capability:.page))
    }
    func testOriginChangeInvalidatesOldScopes()throws{
        let store=SourceAuthorizationStore(),expires=Date().addingTimeInterval(60)
        let a=try XCTUnwrap(HTTPSOrigin(URL(string:"https://example.test")!))
        let b=try XCTUnwrap(HTTPSOrigin(URL(string:"https://other.test")!))
        let first=try store.grant(sourceKey:"a",origin:a,expiresAt:expires)
        let second=try store.grant(sourceKey:"a",origin:b,expiresAt:expires)
        XCTAssertFalse(first.isActive(capability:.page))
        XCTAssertTrue(second.isActive(capability:.page))
    }
    func testSourceIsolationExpiryAndGeneration()throws{
        let now=Date(timeIntervalSince1970:1000)
        let store=SourceAuthorizationStore(now:{now})
        let url=try XCTUnwrap(URL(string:"https://example.test"))
        let origin=try XCTUnwrap(HTTPSOrigin(url))
        let request=SourceRequest(url:url)
        XCTAssertThrowsError(try store.lease(sourceKey:"a"))
        XCTAssertThrowsError(try store.grant(sourceKey:"a",origin:origin,expiresAt:now))
        let a=try store.grant(sourceKey:"a",origin:origin,expiresAt:now.addingTimeInterval(60),allowScriptNetwork:true)
        let b=try store.grant(sourceKey:"b",origin:origin,expiresAt:now.addingTimeInterval(60))
        XCTAssertTrue(a.allows(request,capability:.script))
        XCTAssertFalse(b.allows(request,capability:.script))
        XCTAssertFalse(a.allows(SourceRequest(url:url,method:.post),capability:.page))
        XCTAssertFalse(a.allows(SourceRequest(url:URL(string:"http://example.test")!),capability:.page))
        XCTAssertFalse(a.allows(SourceRequest(url:URL(string:"https://other.test")!),capability:.page))
        try store.revoke(sourceKey:"a")
        XCTAssertFalse(a.isActive(capability:.script))
        XCTAssertTrue(b.isActive(capability:.page))
        let next=try store.grant(sourceKey:"a",origin:origin,expiresAt:now.addingTimeInterval(60),allowScriptNetwork:true)
        XCTAssertFalse(a.isActive(capability:.script))
        XCTAssertTrue(next.isActive(capability:.script))
    }
}
