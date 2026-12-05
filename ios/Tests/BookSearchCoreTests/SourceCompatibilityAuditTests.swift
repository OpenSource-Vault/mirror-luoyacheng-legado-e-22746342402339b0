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
    func testRedactedAuditExportContainsNoSourceData()throws{
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://private.example.test"),"bookSourceName":.string("PRIVATE_NAME"),"header":.string("@js:PRIVATE_SCRIPT"),"loginUrl":.string("PRIVATE_LOGIN"),"ruleSearch":.object(["bookUrl":.string("{{PRIVATE_RULE}}")])])
        let bytes=try SourceCompatibilityAudit.redactedReport(SourceCompatibilityAudit.scan([source]))
        let output=String(decoding:bytes,as:UTF8.self)
        for secret in ["private.example.test","PRIVATE_NAME","PRIVATE_SCRIPT","PRIVATE_LOGIN","PRIVATE_RULE",source.id]{XCTAssertFalse(output.contains(secret))}
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
        XCTAssertEqual(object["total"] as? Int,1)
        XCTAssertEqual(object["networkExecuted"] as? Bool,false)
        XCTAssertEqual(object["scope"] as? String,"offline-static-preflight-only")
        XCTAssertTrue(output.contains("ruleSearch.bookUrl"))
    }
    func testNonURLSourceRetained()throws{
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("information only")])
        let result=try XCTUnwrap(SourceCompatibilityAudit.scan([source]).first)
        XCTAssertTrue(result.needsReview)
        XCTAssertEqual(result.id,source.id)
    }
}
