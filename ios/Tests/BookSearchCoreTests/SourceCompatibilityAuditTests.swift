import XCTest
import Foundation
import SourceCore
import SigmaCore
import BookSearchCore

final class SourceCompatibilityAuditTests:XCTestCase{
    func testOfflineAuditDoesNotExecuteScripts()throws{
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test"),"bookSourceName":.string("fixture"),"header":.string("@js:while(true){}"),"ruleSearch":.object(["name":.string("@js:while(true){}"),"bookList":.string("$.items[*]"),"bookUrl":.string("{{unsupported}}")])])
        let result=try SourceCompatibilityAudit.scan([source])
        XCTAssertEqual(result.count,1)
        XCTAssertEqual(result[0].ruleCount,3)
        XCTAssertTrue(result[0].findings.contains("动态请求头"))
        XCTAssertTrue(result[0].rejectedRules.contains("ruleSearch.bookUrl"))
        XCTAssertTrue(result[0].needsReview)
    }
    func testNonURLSourceRetained()throws{
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("information only")])
        let result=try XCTUnwrap(SourceCompatibilityAudit.scan([source]).first)
        XCTAssertTrue(result.needsReview)
        XCTAssertEqual(result.id,source.id)
    }
}
