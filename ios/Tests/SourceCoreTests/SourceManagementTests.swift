import XCTest
import Foundation
import SourceCore
import SigmaCore

final class SourceManagementTests:XCTestCase {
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
