import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NetworkCore

final class NetworkCoreTests: XCTestCase {
    func testRateSyntax() {
        XCTAssertEqual(RatePolicy(rule: "3/1000")?.count, 3)
        XCTAssertEqual(RatePolicy(rule: "1000")?.milliseconds, 1000)
        XCTAssertNil(RatePolicy(rule: "0"))
        XCTAssertNil(RatePolicy(rule: "3/0"))
    }
    func testFixedWindow() async throws {
        let gate = RateGate(policy: RatePolicy(rule: "2/60"))
        let clock = ContinuousClock()
        let start = clock.now
        try await gate.acquire()
        try await gate.acquire()
        try await gate.acquire()
        XCTAssertGreaterThanOrEqual(start.duration(to: clock.now), .milliseconds(50))
    }
    func testTextDecoding() throws {
        XCTAssertEqual(try ResponseTextDecoder.decode(Data([0xEF,0xBB,0xBF,0x61])), "a")
        XCTAssertEqual(try ResponseTextDecoder.decode(Data("阅读".utf8), contentType: "text/html; charset=UTF-8"), "阅读")
        XCTAssertEqual(try ResponseTextDecoder.decode(Data([0xE9]), explicit: "iso-8859-1"), "é")
        #if canImport(Darwin)
        XCTAssertEqual(try ResponseTextDecoder.decode(Data([0xD6,0xD0,0xCE,0xC4]), explicit: "GBK"), "中文")
        #endif
    }
    func testXMLDeclarationAndUTF32BOM()throws{
        let prefix = Data("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><title>".utf8)
        let suffix = Data("</title>".utf8)
        XCTAssertEqual(try ResponseTextDecoder.decode(prefix+Data([0xE9])+suffix),"<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><title>é</title>")
        XCTAssertEqual(try ResponseTextDecoder.decode(Data([0xFF,0xFE,0,0,0x41,0,0,0])),"A")
        XCTAssertEqual(try ResponseTextDecoder.decode(Data([0,0,0xFE,0xFF,0,0,0,0x41])),"A")
    }
    func testInvalidScheme() async throws {
        let client = SourceHTTPClient()
        do { _ = try await client.perform(SourceRequest(url: URL(fileURLWithPath: "/tmp/test"))); XCTFail("Unexpected success") }
        catch NetworkError.invalidURL {}
    }
    func testRequestWithFixture() async throws {
        let client = SourceHTTPClient(protocolClasses: [FixtureProtocol.self])
        let input = SourceRequest(url: URL(string: "https://example.test/search")!, method: .post, headers: ["X-Test": "yes"], body: Data("key=x".utf8))
        let response = try await client.perform(input)
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(try response.text(), "ok")
    }
}

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let valid = request.httpMethod == "POST" && request.value(forHTTPHeaderField: "X-Test") == "yes"
        let response = HTTPURLResponse(url: request.url!, statusCode: valid ? 200 : 400, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"text/plain; charset=utf-8"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("ok".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
