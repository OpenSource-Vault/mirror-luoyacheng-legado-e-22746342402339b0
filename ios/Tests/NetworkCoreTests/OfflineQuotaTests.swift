// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkCore

private final class WindowClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1000)
    func now() -> Date { lock.lock(); defer { lock.unlock() }; return value }
    func move(_ seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        value.addTimeInterval(seconds)
    }
}

final class OfflineQuotaTests: XCTestCase {
    private let url = URL(string:"https://reader.example.test/chapter")!

    func testOnlyExplicitResumeAfterDeadlineAndDrainRenewsExhaustedWindow() throws {
        let clock = WindowClock()
        let store = SourceAuthorizationStore(now:{ clock.now() },maxRequests:1)
        let origin = try XCTUnwrap(HTTPSOrigin(url))
        func grant(_ resume: Bool) throws -> SourceAuthorizationLease {
            try store.grant(sourceKey:"reader",origin:origin,expiresAt:clock.now().addingTimeInterval(1800),
                            purpose:.detail,explicitDownloadResume:resume)
        }
        let old = try grant(false)
        let request = SourceRequest(url:url)
        let ticket = try old.reserveRequest(request,capability:.page)
        XCTAssertEqual(old.quotaState,.requests(until:old.expiresAt))
        XCTAssertEqual(store.downloadResumeState(sourceKey:"reader"),.requests(until:old.expiresAt))
        clock.move(1799)
        XCTAssertThrowsError(try grant(true))
        let other = try grant(false)
        XCTAssertThrowsError(try other.reserveRequest(request,capability:.page))
        XCTAssertEqual(other.quotaState,.requests(until:old.expiresAt))
        clock.move(1)
        XCTAssertEqual(store.downloadResumeState(sourceKey:"reader"),.busy)
        XCTAssertThrowsError(try grant(true))
        ticket.release()
        XCTAssertEqual(store.downloadResumeState(sourceKey:"reader"),.available)
        XCTAssertEqual(store.quotaState(sourceKey:"reader"),.requests(until:old.expiresAt))
        let ordinary = try grant(false)
        XCTAssertThrowsError(try ordinary.reserveRequest(request,capability:.page))
        XCTAssertThrowsError(try store.grant(sourceKey:"reader",origin:origin,expiresAt:ordinary.expiresAt,
                                             purpose:.search,explicitDownloadResume:true))
        let next = try grant(true)
        XCTAssertEqual(next.generationAtIssue,old.generationAtIssue)
        XCTAssertFalse(other.isActive(capability:.page))
        XCTAssertFalse(ordinary.isActive(capability:.page))
        clock.move(-2)
        XCTAssertFalse(old.isActive(capability:.page))
        XCTAssertThrowsError(try old.reserveRequest(request,capability:.page))
        let sameWindow = try grant(true)
        try next.reserveRequest(request,capability:.page).release()
        XCTAssertThrowsError(try sameWindow.reserveRequest(request,capability:.page))
        XCTAssertThrowsError(try grant(true))
    }

    func testBytesAndConcurrentLimitNeverChangeAuthority() throws {
        let clock = WindowClock()
        let store = SourceAuthorizationStore(now:{ clock.now() },maxRequests:5,maxConcurrent:1,maxReceivedBytes:4)
        let origin = try XCTUnwrap(HTTPSOrigin(url))
        func grant(_ resume: Bool) throws -> SourceAuthorizationLease {
            try store.grant(sourceKey:"reader",origin:origin,expiresAt:clock.now().addingTimeInterval(30),
                            purpose:.detail,explicitDownloadResume:resume)
        }
        let first = try grant(false)
        let end = clock.now().addingTimeInterval(1800)
        let active = try first.reserveRequest(SourceRequest(url:url),capability:.page)
        XCTAssertEqual(first.quotaState,.busy)
        XCTAssertThrowsError(try grant(true))
        try active.consumeBytes(2)
        active.release()
        XCTAssertEqual(first.quotaState,.available)
        let second = try grant(true)
        let ticket = try second.reserveRequest(SourceRequest(url:url),capability:.page)
        XCTAssertThrowsError(try ticket.consumeBytes(3))
        ticket.release()
        XCTAssertEqual(first.quotaState,.bytes(until:end))
        clock.move(31)
        XCTAssertEqual(store.downloadResumeState(sourceKey:"reader"),.bytes(until:end))
        XCTAssertThrowsError(try grant(true))
        clock.move(1769)
        XCTAssertEqual(store.downloadResumeState(sourceKey:"reader"),.available)
        XCTAssertEqual(store.quotaState(sourceKey:"reader"),.bytes(until:end))
        let resumed = try grant(true)
        XCTAssertEqual(resumed.quotaState,.available)
        XCTAssertFalse(resumed.allows(SourceRequest(url:url,method:.post),capability:.page))
        XCTAssertFalse(resumed.isActive(capability:.script))
        XCTAssertFalse(resumed.isActive(capability:.login))
        try store.revoke(sourceKey:"reader")
        XCTAssertThrowsError(try grant(true))
        XCTAssertFalse(resumed.isActive(capability:.page))
    }
}
