import XCTest
import Foundation
import SigmaCore
import SourceCore

final class HomeSourceQueryTests:XCTestCase{
    func testOriginalGroupTokenAndClearing(){
        let doc=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("metadata"),"bookSourceName":.string("样例"),"bookSourceGroup":.string("小说 书源,正版小说 书源")])
        XCTAssertTrue(doc.matchesHomeQuery(""))
        XCTAssertTrue(doc.matchesHomeQuery("group:小说 书源"))
        XCTAssertTrue(doc.matchesHomeQuery("group:正版小说 书源"))
        XCTAssertFalse(doc.matchesHomeQuery("group:小说"))
        XCTAssertTrue(doc.matchesHomeQuery("正版小说"))
        XCTAssertTrue(doc.matchesHomeQuery("样例"))
        XCTAssertFalse(doc.matchesHomeQuery("漫画"))
        XCTAssertFalse(doc.matchesHomeQuery("metadata"))
    }
}
