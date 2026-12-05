import XCTest
import Foundation
import NetworkCore

final class SourceAuthorizationTests:XCTestCase{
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
