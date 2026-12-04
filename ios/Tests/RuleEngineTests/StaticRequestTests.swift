import XCTest
import Foundation
import NetworkCore
import RuleEngine

final class StaticRequestTests: XCTestCase {
    func testPageAlternatives() throws {
        let base = URL(string:"https://example.test")!
        XCTAssertEqual(try StaticRequestRule.compile("/<first,second,other>?q={{key}}",key:"A B",page:8,baseURL:base).url.absoluteString,"https://example.test/other?q=A%20B")
    }
    func testJSONPost() throws {
        let rule = #"https://example.test/search,{"method":"POST","body":{"q":"{{key}}","page":"{{page}}"},"headers":{"X-Name":"test"}}"#
        let request = try StaticRequestRule.compile(rule,key:"a\"&中",page:3)
        XCTAssertEqual(request.method,.post)
        XCTAssertEqual(request.headers["Content-Type"],"application/json; charset=utf-8")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? [String:String])
        XCTAssertEqual(object,["q":"a\"&中","page":"3"])
    }
    func testFormPost() throws {
        let rule = #"https://example.test/search,{"method":"POST","body":"q={{key}}&page={{page}}"}"#
        let request = try StaticRequestRule.compile(rule,key:"a &中",page:2)
        XCTAssertEqual(String(data:try XCTUnwrap(request.body),encoding:.utf8),"q=a+%26%E4%B8%AD&page=2")
    }
    func testUnsupportedOptions() throws {
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"webView":true}"#,key:"x",page:1))
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"js":"x"}"#,key:"x",page:1))
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"charset":"gbk"}"#,key:"x",page:1))
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"headers":{"Host":"other.test"}}"#,key:"x",page:1))
    }
}
