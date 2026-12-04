import XCTest
import Foundation
import RuleEngine

final class RuleEngineTests: XCTestCase {
    let engine = RuleEngine()
    let html = #"<html><body><div id="list"><a href="/1">甲</a><a href="/2">乙</a></div><span class="author">作者</span></body></html>"#
    let json = #"{"books":[{"name":"甲","url":"/1"},{"name":"乙","url":"/2"}],"a.b":"special"}"#
    func testCSSAndLegacy() throws {
        XCTAssertEqual(try engine.strings("@CSS:#list a@text", in: html), ["甲","乙"])
        XCTAssertEqual(try engine.strings("id.list@tag.a@href", in: html), ["/1","/2"])
    }
    func testXPath() throws {
        XCTAssertEqual(try engine.strings("@XPath://div[@id='list']/a/text()", in: html), ["甲","乙"])
        XCTAssertEqual(try engine.strings("//div/a/@href", in: html), ["/1","/2"])
    }
    func testJSONPath() throws {
        XCTAssertEqual(try engine.strings("$.books[*].name", in: json), ["甲","乙"])
        XCTAssertEqual(try engine.strings("$.books[-1].url", in: json), ["/2"])
        XCTAssertEqual(try engine.strings("$['a.b']", in: json), ["special"])
        XCTAssertEqual(try engine.strings("$.books[?(@.name=='甲')].url", in: json), ["/1"])
    }
    func testCombination() throws {
        XCTAssertEqual(try engine.strings("@CSS:#missing@text||#list a@text", in: html), ["甲","乙"])
        XCTAssertEqual(try engine.strings("$.books[*].name%%$.books[*].url", in: json), ["甲","/1","乙","/2"])
        XCTAssertEqual(try engine.strings("@CSS:#list a@text&&.author@text", in: html), ["甲","乙","作者"])
        XCTAssertEqual(try engine.strings("@CSS:[data-x='a||b']@text", in: "<p data-x='a||b'>yes</p>"), ["yes"])
    }
    func testRegexAndReplacement() throws {
        XCTAssertEqual(try engine.strings(#":\d+"#, in: "a12 b34"), ["12","34"])
        XCTAssertEqual(try engine.strings("@CSS:#list a@href##/##chapter-", in: html), ["chapter-1","chapter-2"])
        XCTAssertEqual(try engine.strings("##广告##", in: "正文广告"), ["正文"])
    }
    func testURLResolution() throws {
        let base = URL(string: "https://example.test/catalog/")!
        XCTAssertEqual(try engine.strings("@CSS:#list a@href", in: html, baseURL: base, resolveURLs: true), ["https://example.test/1","https://example.test/2"])
        XCTAssertEqual(try URLTemplate.resolve("/search?q={{key}}&p={{page}}", key: "中 &", page: 2, baseURL: base).absoluteString,
                       "https://example.test/search?q=%E4%B8%AD%20%26&p=2")
    }
    func testUnsupportedAndSafety() throws {
        XCTAssertThrowsError(try engine.strings("@js:java.ajax('x')", in: html))
        XCTAssertThrowsError(try engine.strings("@CSS:a[", in: html))
        XCTAssertThrowsError(try engine.strings("@XPath://x", in: "<?xml version='1.0'?><!DOCTYPE x SYSTEM 'file:///etc/passwd'><x/>"))
        XCTAssertThrowsError(try URLTemplate.resolve("file:///etc/passwd", key: "", page: 1))
        XCTAssertThrowsError(try engine.strings("a", in: String(repeating:"x", count: 2*1024*1024+1)))
    }
}
