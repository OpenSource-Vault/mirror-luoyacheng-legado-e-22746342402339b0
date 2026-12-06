import XCTest
import Foundation
import CryptoKit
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
    func testStaticRequestPreflightAndRedacted464Rows()throws{
        let sources=(0..<464).map{n in
            SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test/s"+String(n)),"bookSourceName":.string("fixture"),"searchUrl":.string(n%2==0 ? "/search?q={{key}}":"https://other.test/search")])
        }
        let reports=try SourceCompatibilityAudit.scan(sources)
        XCTAssertEqual(reports.count,464)
        XCTAssertEqual(reports.filter{$0.rejectedRules.contains("searchUrl")}.count,232)
        let data=try SourceCompatibilityAudit.redactedReport(reports)
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        XCTAssertEqual(object["total"] as? Int,464)
        XCTAssertEqual((object["rows"] as? [[String:Any]])?.count,464)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("example.test"))
    }
    func testExternalCorpusOfflineAudit()throws{
        let env=ProcessInfo.processInfo.environment
        guard let path=env["LEGADO_E5_SOURCE_FILE"],let output=env["LEGADO_E5_REPORT"] else{throw XCTSkip("Private corpus not provided; E5 not run")}
        let file=URL(fileURLWithPath:path)
        let size=try FileManager.default.attributesOfItem(atPath:file.path)[.size] as? NSNumber
        guard let size,size.intValue<=32*1024*1024 else{throw SearchFailure.limit}
        let bytes=try Data(contentsOf:file)
        let sources=try SourceCodec.decode(bytes)
        XCTAssertEqual(sources.count,464)
        XCTAssertTrue(sources.allSatisfy{$0.kind == .book})
        let reports=try SourceCompatibilityAudit.scan(sources)
        XCTAssertEqual(reports.count,464,"Expected original corpus, not a synthetic substitute")
        XCTAssertEqual(Set(reports.map(\.id)).count,464)
        let destination=URL(fileURLWithPath:output)
        guard file.standardizedFileURL.resolvingSymlinksInPath() != destination.standardizedFileURL.resolvingSymlinksInPath() else{throw SearchFailure.invalidResponse}
        let digest=SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
        try SourceCompatibilityAudit.redactedReport(reports,corpusSHA256:digest).write(to:destination,options:.atomic)
    }
    func testDisabledSourceAndUnsupportedFieldsAreCounted()throws{
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test"),"enabled":.bool(false),"searchUrl":.string("/search"),"header":.object(["Authorization":.string("secret")]),"ruleToc":.object(["formatJs":.string("title"),"preUpdateJs":.string("0")])])
        let report=try XCTUnwrap(SourceCompatibilityAudit.scan([source]).first)
        XCTAssertFalse(report.enabled)
        XCTAssertTrue(report.rejectedRules.contains("searchUrl"))
        XCTAssertTrue(report.rejectedRules.contains("ruleToc.formatJs"))
        XCTAssertTrue(report.rejectedRules.contains("ruleToc.preUpdateJs"))
        let data=try SourceCompatibilityAudit.redactedReport([report],corpusSHA256:String(repeating:"a",count:64))
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        let counts=try XCTUnwrap(object["rejectedFieldCounts"] as? [String:Int])
        XCTAssertEqual(counts["ruleToc.formatJs"],1)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("secret"))
    }
    func testNonURLSourceRetained()throws{
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("information only")])
        let result=try XCTUnwrap(SourceCompatibilityAudit.scan([source]).first)
        XCTAssertTrue(result.needsReview)
        XCTAssertEqual(result.id,source.id)
    }
}
