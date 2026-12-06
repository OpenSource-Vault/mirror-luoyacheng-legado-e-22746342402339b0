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
    func testUTF8LiteralFormAndEscapedKey()throws{
        let request=try StaticRequestRule.compile(#"https://example.test/,{method:POST,body:'literal=中文 A&q={{key}}&old=%2F'}"#,key:"a+b%",page:1)
        XCTAssertEqual(request.body,Data("literal=%E4%B8%AD%E6%96%87+A&q=a%2Bb%25&old=%2F".utf8))
    }
    func testLegacyGBKKeywordAndForm()throws{
        let query=try StaticRequestRule.compile(#"https://example.test/?q={{key}},{"charset":"gbk"}"#,key:"中文",page:1)
        XCTAssertEqual(query.url.absoluteString,"https://example.test/?q=%D6%D0%CE%C4")
        XCTAssertNil(query.charset)
        let form=try StaticRequestRule.compile(#"https://example.test/,{"method":"POST","charset":"gbk","body":"q={{key}}"}"#,key:"中文 A",page:1)
        XCTAssertEqual(String(decoding:try XCTUnwrap(form.body),as:UTF8.self),"q=%D6%D0%CE%C4+A")
    }
    func testBoundedRetryOptions()throws{
        XCTAssertEqual(try StaticRequestRule.compile(#"https://example.test,{"retry":"2"}"#,key:"",page:1).retry,2)
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"retry":3}"#,key:"",page:1))
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"method":"POST","retry":1}"#,key:"",page:1))
    }
    func testLenientRequestOptionsAndDuplicateRejection()throws{
        let request=try StaticRequestRule.compile(#"https://example.test/search?q={{key}}, {method:POST, body:'key={{key}}', charset=>'gbk', /* comment */ retry:0,}"#,key:"中文",page:1)
        XCTAssertEqual(request.method,.post)
        XCTAssertEqual(request.url.absoluteString,"https://example.test/search?q=%D6%D0%CE%C4")
        XCTAssertEqual(request.body,Data("key=%D6%D0%CE%C4".utf8))
        for raw in [#"{method:'GET',method:'POST'}"#,#"{headers:{Accept:'a',Accept:'b'}}"#,#"{method:GET} trailing"#,#"{body:'unterminated}"#,#"{method:GET, /* unclosed}"#]{
            XCTAssertThrowsError(try RequestOptions.decode(raw))
        }
    }
    func testLegacyLiteralQueryAndBodyPreserveEscapes()throws{
        let request=try StaticRequestRule.compile(#"https://example.test/?q=中文&escaped=%D6%D0, {method:'POST',charset:gbk,body:'q=中文&old=%CE%C4'}"#,key:"",page:1)
        XCTAssertEqual(request.url.absoluteString,"https://example.test/?q=%D6%D0%CE%C4&escaped=%D6%D0")
        XCTAssertEqual(request.body,Data("q=%D6%D0%CE%C4&old=%CE%C4".utf8))
    }
    func testUnsupportedOptions() throws {
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"webView":true}"#,key:"x",page:1))
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"js":"x"}"#,key:"x",page:1))
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"charset":"unknown"}"#,key:"x",page:1))
        XCTAssertThrowsError(try StaticRequestRule.compile(#"https://example.test,{"headers":{"Host":"other.test"}}"#,key:"x",page:1))
    }
}
