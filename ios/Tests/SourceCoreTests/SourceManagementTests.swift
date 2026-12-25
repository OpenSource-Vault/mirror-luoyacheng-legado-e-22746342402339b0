import XCTest
import Foundation
import SourceCore
import SigmaCore

final class SourceManagementTests:XCTestCase {
    func testSearchScopeSurvivesLateImportsAndRemoval() throws {
        let one=try SourceDocument.parseSingle(#"{"bookSourceUrl":"https://first.test","bookSourceGroup":"甲,乙"}"#,kind:.book)
        let two=try SourceDocument.parseSingle(#"{"bookSourceUrl":"https://second.test","bookSourceGroup":"乙"}"#,kind:.book)
        let all=BookSearchScope.all
        let subset=BookSearchScope.groups(["甲"])
        let only=BookSearchScope.sources([one.id])
        let initial:[SourceDocument]=[]
        XCTAssertTrue(initial.filter(all.includes).isEmpty)
        XCTAssertEqual([one,two].filter(all.includes),[one,two])
        XCTAssertEqual([one,two].filter(subset.includes),[one])
        XCTAssertEqual([one,two].filter(BookSearchScope.groups(["乙"]).includes),[one,two])
        XCTAssertTrue([two].filter(only.includes).isEmpty)
        XCTAssertEqual([two,one].filter(only.includes),[one])
    }

    func testMultipleRuleSubscriptions()throws{
        let a=RuleSubscriptionRecord(name:"甲",url:"https://example.test/rules",type:0)
        let b=RuleSubscriptionRecord(name:"乙",url:a.url,type:1)
        let first=try RuleSubscriptionCatalog.save(a,in:[])
        let two=try RuleSubscriptionCatalog.save(b,in:first)
        XCTAssertEqual(try RuleSubscriptionCatalog.decode(RuleSubscriptionCatalog.encode(two)),two)
        let updated=RuleSubscriptionRecord(name:"新名称",url:a.url,type:0,lastApplied:Date(timeIntervalSince1970:100))
        let result=try RuleSubscriptionCatalog.save(updated,in:two)
        XCTAssertEqual(result.count,2);XCTAssertEqual(result[0].id,a.id);XCTAssertEqual(result[0].lastApplied,updated.lastApplied)
        XCTAssertThrowsError(try RuleSubscriptionCatalog.encode([a,a]))
        XCTAssertThrowsError(try RuleSubscriptionCatalog.save(RuleSubscriptionRecord(name:"bad",url:"http://example.test",type:0),in:two))
    }
    func testGroupsAndUnknownFields()throws {
        let source=try SourceDocument.parseSingle(#"{"bookSourceUrl":"https://example.test","bookSourceGroup":"A;B，A；C","ruleSearch":{"unknown":123},"custom":true}"#,kind:.book)
        XCTAssertEqual(source.groups,["A","B","C"])
        XCTAssertTrue(source.enabled);XCTAssertTrue(source.discoveryEnabled)
        let edited=try source.updating(SourceMetadataPatch(name:" 新名称 ",groups:"D；E，D",enabled:false,discoveryEnabled:false,priority:4))
        XCTAssertEqual(edited.name,"新名称");XCTAssertEqual(edited.groups,["D","E"])
        XCTAssertFalse(edited.enabled);XCTAssertFalse(edited.discoveryEnabled);XCTAssertEqual(edited.priority,4)
        XCTAssertEqual(edited.fields["ruleSearch"],source.fields["ruleSearch"])
        XCTAssertEqual(edited.fields["custom"],.bool(true))
        XCTAssertEqual(try SourceDocument.parseSingle(edited.editableJSON(),kind:.book,expectedID:source.id),edited)
    }
    func testFilterAndSort()throws {
        let docs=try SourceCodec.decode(Data(#"[{"bookSourceUrl":"a","bookSourceName":"Beta","bookSourceGroup":"G","customOrder":4},{"bookSourceUrl":"b","bookSourceName":"Alpha","bookSourceGroup":"G","customOrder":1,"enabled":false},{"bookSourceUrl":"c"},{"sourceUrl":"a","sourceGroup":"G"}]"#.utf8))
        XCTAssertEqual(SourceQuery(kind:.book,group:.named("G"),sort:.priority).apply(to:docs).map(\.url),["b","a"])
        XCTAssertEqual(SourceQuery(kind:.book,keyword:"BETA",enabled:.enabled).apply(to:docs).map(\.url),["a"])
        XCTAssertEqual(SourceQuery(kind:.book,group:.ungrouped).apply(to:docs).map(\.url),["c"])
        XCTAssertEqual(SourceQuery(kind:.book,enabled:.disabled).apply(to:docs).map(\.url),["b"])
    }
    func testIdentityAndRSSPatch()throws {
        let doc=try SourceDocument.parseSingle(#"{"sourceUrl":"rss","sourceName":"News"}"#,kind:.rss)
        let edited=try doc.updating(SourceMetadataPatch(groups:"news",enabled:false,discoveryEnabled:false))
        XCTAssertEqual(edited.groups,["news"]);XCTAssertFalse(edited.enabled);XCTAssertNil(edited.fields["enabledExplore"])
        XCTAssertThrowsError(try SourceDocument.parseSingle(#"{"sourceUrl":"other"}"#,kind:.rss,expectedID:doc.id))
        XCTAssertThrowsError(try SourceDocument.parseSingle(#"{"bookSourceUrl":"rss"}"#,kind:.rss))
    }
}
