import XCTest
import Foundation
import RuleEngine

final class OriginalDictionaryRuleTests:XCTestCase{
    func testUpstreamDefaultsAndMerge()throws{
        XCTAssertEqual(OriginalDictionaryRule.defaults.count,3)
        let list=OriginalDictionaryRule.load(Data())
        XCTAssertEqual(list.map(\.name),["海词中文","海词英文","百度汉语"])
        var changed=list[0];changed.enabled=false
        XCTAssertEqual(OriginalDictionaryRule.merged(list,[changed]).first?.enabled,false)
        XCTAssertEqual(try OriginalDictionaryRule.decode(JSONEncoder().encode(list)),list)
    }
    func testRequestAndBundledSelectors()throws{
        let chinese=try XCTUnwrap(OriginalDictionaryRule.defaults.first{$0.name=="海词中文"})
        let request=try chinese.request(word:"阅读")
        XCTAssertEqual(request.url.host,"hanyu.dict.cn")
        XCTAssertTrue(request.url.absoluteString.contains("%E9%98%85"))
        XCTAssertEqual(try chinese.extract("<html><body><div id='cy'>释义</div><div>外部内容</div></body></html>"),"释义")
    }
    func testUnsupportedScriptAndOrigin()throws{
        let rule=OriginalDictionaryRule(name:"fixture",urlRule:"http://example.test/{{key}}",showRule:"@js:result")
        XCTAssertThrowsError(try rule.request(word:"test"))
        XCTAssertThrowsError(try rule.extract("<p>test</p>"))
    }
}
