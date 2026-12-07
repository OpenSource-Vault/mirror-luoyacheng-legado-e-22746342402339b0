import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NetworkCore

private final class FixtureClock:@unchecked Sendable{
    private let lock=NSLock()
    private var value=Date(timeIntervalSince1970:1000)
    func now()->Date{lock.lock();defer{lock.unlock()};return value}
    func advance(_ seconds:TimeInterval){lock.lock();defer{lock.unlock()};value=value.addingTimeInterval(seconds)}
}
final class SourceAuthorizationTests:XCTestCase{
    func testExplicitNoRedirectDoesNotInvokeHopAuthorization()throws{
        let url=URL(string:"https://example.test/start")!
        let redirect=RedirectGuard(policy:.reject,validate:{_ in throw NetworkError.authorizationDenied})
        XCTAssertNil(redirect.follow(from:url,request:URLRequest(url:URL(string:"https://example.test/next")!)))
        XCTAssertNil(redirect.failure())
    }
    func testSharedReceivedByteQuotaAcrossReservations()throws{
        let store=SourceAuthorizationStore(maxRequests:10,maxConcurrent:2,maxReceivedBytes:10)
        let url=URL(string:"https://example.test")!,origin=try XCTUnwrap(HTTPSOrigin(url)),request=SourceRequest(url:url)
        let a=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let b=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60),allowScriptNetwork:true)
        let first=try a.reserveRequest(request,capability:.page)
        let second=try b.reserveRequest(request,capability:.script)
        try first.consumeBytes(6)
        XCTAssertThrowsError(try second.consumeBytes(5))
        first.release();second.release()
        XCTAssertThrowsError(try a.reserveRequest(request,capability:.page))
        try store.revoke(sourceKey:"a")
        let fresh=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let next=try fresh.reserveRequest(request,capability:.page)
        try next.consumeBytes(10);next.release()
    }
    func testAuthorizedContextRejectsWrongIssuerOriginAndSource()throws{
        let store=SourceAuthorizationStore(),other=SourceAuthorizationStore()
        let url=URL(string:"https://example.test")!,origin=try XCTUnwrap(HTTPSOrigin(url))
        let lease=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        XCTAssertThrowsError(try AuthorizedRequestContext(sourceID:"b",origin:origin,lease:lease,issuer:store,capability:.page))
        XCTAssertThrowsError(try AuthorizedRequestContext(sourceID:"a",origin:origin,lease:lease,issuer:other,capability:.page))
        let context=try AuthorizedRequestContext(sourceID:"a",origin:origin,lease:lease,issuer:store,capability:.page)
        XCTAssertNoThrow(try context.validate(SourceRequest(url:url)))
        XCTAssertThrowsError(try context.validate(SourceRequest(url:URL(string:"https://other.test")!)))
        try store.revoke(sourceKey:"a")
        XCTAssertThrowsError(try context.validate(SourceRequest(url:url)))
        XCTAssertThrowsError(try lease.withAuthorizedCommit(capability:.page){XCTFail("revoked body entered")})
    }
    func testAuthorizedCommitThrowsAndReleasesLock()throws{
        let store=SourceAuthorizationStore(),origin=try XCTUnwrap(HTTPSOrigin(URL(string:"https://example.test")!))
        let lease=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        XCTAssertThrowsError(try lease.withAuthorizedCommit(capability:.page){throw SourceAuthorizationError.invalid})
        XCTAssertTrue(lease.isActive(capability:.page))
        try store.revoke(sourceKey:"a")
        XCTAssertFalse(lease.isActive(capability:.page))
    }
    func testGenerationInvalidationPublishedAndLateSubscriptionRejected()async throws{
        let store=SourceAuthorizationStore()
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:"https://example.test")!))
        let a=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let events=a.generationInvalidations()
        try store.revoke(sourceKey:"a")
        var iterator=events.makeAsyncIterator()
        let next=await iterator.next()
        XCTAssertEqual(next,a.generationAtIssue+1)
        let end=await iterator.next()
        XCTAssertNil(end)
        let fresh=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        var late=a.generationInvalidations().makeAsyncIterator()
        let observed=await late.next()
        XCTAssertEqual(observed,fresh.generationAtIssue)
        XCTAssertTrue(fresh.isActive(capability:.page))
    }
    func testSharedEpochQuotaAcrossOperationsAndIdempotentRelease()throws{
        let store=SourceAuthorizationStore(maxRequests:3,maxConcurrent:1)
        let url=URL(string:"https://example.test")!,origin=try XCTUnwrap(HTTPSOrigin(url)),request=SourceRequest(url:url)
        let a=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60),allowScriptNetwork:true)
        let b=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60),allowLogin:true)
        let first=try a.reserveRequest(request,capability:.script)
        XCTAssertThrowsError(try b.reserveRequest(request,capability:.login))
        first.release();first.release()
        let second=try b.reserveRequest(request,capability:.login)
        second.release()
        let third=try a.reserveRequest(request,capability:.page)
        third.release()
        XCTAssertThrowsError(try b.reserveRequest(request,capability:.page))
        try store.revoke(sourceKey:"a")
        XCTAssertThrowsError(try a.reserveRequest(request,capability:.page))
        let fresh=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        try fresh.reserveRequest(request,capability:.page).release()
    }
    func testRedirectChargesSameActiveSlotAndRejectsAfterQuota()throws{
        let store=SourceAuthorizationStore(maxRequests:2,maxConcurrent:1)
        let url=URL(string:"https://example.test/start")!
        let origin=try XCTUnwrap(HTTPSOrigin(url))
        let lease=try store.grant(sourceKey:"a",origin:origin,expiresAt:Date().addingTimeInterval(60))
        let reservation=try lease.reserveRequest(SourceRequest(url:url),capability:.page)
        let redirect=RedirectGuard(validate:{request in
            guard let target=request.url,lease.allows(SourceRequest(url:target),capability:.page) else{throw NetworkError.authorizationDenied}
            do{try reservation.chargeRedirect()}
            catch SourceAuthorizationError.quota{throw NetworkError.authorizationQuota}
        })
        let next=URLRequest(url:URL(string:"https://example.test/next")!)
        XCTAssertNotNil(redirect.follow(from:url,request:next))
        XCTAssertNil(redirect.follow(from:next.url,request:URLRequest(url:url)))
        guard case .authorizationQuota?=redirect.failure() else{return XCTFail("redirect quota")}
        reservation.release()
        XCTAssertThrowsError(try reservation.chargeRedirect())
        XCTAssertThrowsError(try lease.reserveRequest(SourceRequest(url:url),capability:.page))
    }
    func testRedirectChecksSameOriginAndRevocation()throws{
        let url=URL(string:"https://example.test/start")!
        let store=SourceAuthorizationStore()
        let lease=try store.grant(sourceKey:"a",origin:try XCTUnwrap(HTTPSOrigin(url)),expiresAt:Date().addingTimeInterval(60))
        let guardRedirect:@Sendable (URLRequest)throws->Void={request in
            guard let target=request.url,lease.allows(SourceRequest(url:target),capability:.page) else{throw NetworkError.authorizationDenied}
        }
        let cross=RedirectGuard(validate:guardRedirect)
        XCTAssertNil(cross.follow(from:url,request:URLRequest(url:URL(string:"https://other.test/")!)))
        let credentials=RedirectGuard(validate:guardRedirect)
        XCTAssertNil(credentials.follow(from:url,request:URLRequest(url:URL(string:"https://user@example.test/")!)))
        try store.revoke(sourceKey:"a")
        let revoked=RedirectGuard(validate:guardRedirect)
        XCTAssertNil(revoked.follow(from:url,request:URLRequest(url:url)))
        guard case .authorizationDenied?=revoked.failure() else{return XCTFail("revoked redirect")}
    }
    func testExplicitSameOriginImageReferrerIsNarrow()throws{
        let store=SourceAuthorizationStore(),url=URL(string:"https://books.example.test/cover.jpg")!
        let origin=try XCTUnwrap(HTTPSOrigin(url))
        let expiry=Date().addingTimeInterval(60)
        let plain=try store.grant(sourceKey:"a",origin:origin,expiresAt:expiry,approvedImageCDN:origin)
        let request=SourceRequest(url:url,headers:["Referer":origin.display+"/"],redirectPolicy:.reject)
        XCTAssertFalse(plain.allows(request,capability:.anonymousImage))
        let explicit=try store.grant(sourceKey:"a",origin:origin,expiresAt:expiry,approvedImageCDN:origin,imageOriginReferer:true)
        XCTAssertTrue(explicit.allows(request,capability:.anonymousImage))
        XCTAssertFalse(explicit.allows(SourceRequest(url:url,headers:["Referer":origin.display+"/book?token=private"],redirectPolicy:.reject),capability:.anonymousImage))
        XCTAssertFalse(explicit.allows(SourceRequest(url:url,headers:["Referer":origin.display+"/","Cookie":"a=b"],redirectPolicy:.reject),capability:.anonymousImage))
        XCTAssertFalse(explicit.allows(SourceRequest(url:url,headers:["Referer":origin.display+"/"]),capability:.anonymousImage))
        let otherURL=URL(string:"https://cdn.example.test/cover.jpg")!,cdn=try XCTUnwrap(HTTPSOrigin(otherURL))
        let external=try store.grant(sourceKey:"a",origin:origin,expiresAt:expiry,approvedImageCDN:cdn,imageOriginReferer:true)
        XCTAssertFalse(external.allows(SourceRequest(url:otherURL,headers:["Referer":origin.display+"/"],redirectPolicy:.reject),capability:.anonymousImage))
        try store.revoke(sourceKey:"a")
        XCTAssertFalse(explicit.allows(request,capability:.anonymousImage))
    }
    func testExplicitImageCDNIsNotGeneralCrossOriginGrant()throws{
        let store=SourceAuthorizationStore()
        let source=try XCTUnwrap(HTTPSOrigin(URL(string:"https://example.test")!))
        let cdnURL=URL(string:"https://cdn.example.test/a.jpg")!
        let cdn=try XCTUnwrap(HTTPSOrigin(cdnURL))
        let request=SourceRequest(url:cdnURL)
        let plain=try store.grant(sourceKey:"a",origin:source,expiresAt:Date().addingTimeInterval(60))
        XCTAssertFalse(plain.allows(request,capability:.anonymousImage))
        let image=try store.grant(sourceKey:"a",origin:source,expiresAt:Date().addingTimeInterval(60),allowPOST:true,allowScriptNetwork:true,allowLogin:true,approvedImageCDN:cdn)
        XCTAssertTrue(image.allows(request,capability:.anonymousImage))
        for capability:SourceAuthorizationCapability in [.page,.script,.login]{XCTAssertFalse(image.allows(request,capability:capability))}
        XCTAssertFalse(image.allows(SourceRequest(url:cdnURL,method:.post),capability:.anonymousImage))
        XCTAssertFalse(image.allows(SourceRequest(url:cdnURL,headers:["Authorization":"fixture"]),capability:.anonymousImage))
        XCTAssertFalse(image.allows(SourceRequest(url:URL(string:"https://other.test/a.jpg")!),capability:.anonymousImage))
        XCTAssertFalse(image.allows(SourceRequest(url:URL(string:"http://cdn.example.test/a.jpg")!),capability:.anonymousImage))
        try store.revoke(sourceKey:"a")
        XCTAssertFalse(image.allows(request,capability:.anonymousImage))
        XCTAssertFalse(plain.isActive(capability:.page))
    }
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
