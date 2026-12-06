import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NetworkCore

final class HardeningTests: XCTestCase {
    func testPersistentCookieSnapshot() throws {
        let expiry = Date(timeIntervalSinceNow: 3600)
        let persistent = try XCTUnwrap(HTTPCookie(properties: [.name:"persistent", .value:"value", .domain:"example.test", .path:"/", .expires:expiry, .secure:"TRUE"]))
        let session = try XCTUnwrap(HTTPCookie(properties: [.name:"session", .value:"temp", .domain:"example.test", .path:"/"]))
        let snapshot = try CookieSnapshot.encode([persistent,session])
        XCTAssertEqual(try CookieSnapshot.decode(snapshot).map(\.name), ["persistent"])
        XCTAssertTrue(try XCTUnwrap(CookieSnapshot.decode(snapshot).first).isSecure)
        XCTAssertTrue(try CookieSnapshot.decode(snapshot, now: expiry.addingTimeInterval(1)).isEmpty)
    }
    func testCancelledRateWait() async throws {
        let gate = RateGate(policy: RatePolicy(rule: "1/10000"))
        try await gate.acquire()
        let pending = Task { try await gate.acquire() }
        pending.cancel()
        do { try await pending.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
    }
    func testOversizedResponse() async throws {
        let client = SourceHTTPClient(maxBytes: 2, protocolClasses: [LargeFixture.self])
        do {
            _ = try await client.perform(SourceRequest(url: URL(string: "https://example.test")!))
            XCTFail("Expected body limit")
        } catch NetworkError.bodyTooLarge {}
    }
}
private final class LargeFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"text/plain"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("large".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
