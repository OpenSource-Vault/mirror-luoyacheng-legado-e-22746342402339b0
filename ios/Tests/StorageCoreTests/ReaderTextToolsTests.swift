import XCTest
import Foundation
import SigmaCore

final class ReaderTextToolsTests:XCTestCase{
    func testUTF16OffsetsAndLiteralSearch()throws{
        let input="😀你好.ABC。\n你好.abc"
        let hits=try ReaderTextTools.matches(input,query:"你好.abc")
        XCTAssertEqual(hits.map(\.offset),[2,10])
        for hit in hits{
            XCTAssertEqual((input as NSString).substring(with:NSRange(location:hit.offset,length:hit.length)).lowercased(),"你好.abc")
        }
        XCTAssertEqual(try ReaderTextTools.matches(input,query:"你好",limit:1).count,1)
        XCTAssertTrue(try ReaderTextTools.matches(input,query:"你好X").isEmpty)
        XCTAssertThrowsError(try ReaderTextTools.matches(input,query:" "))
    }
    func testExportRequiresTextAndRespectsLimit()throws{
        var data=Data("书名".utf8)
        try ReaderTextTools.appendChapter(title:"第一章",text:"正文",to:&data)
        XCTAssertEqual(String(decoding:data,as:UTF8.self),"书名\n\n第一章\n\n正文")
        let original=data
        XCTAssertThrowsError(try ReaderTextTools.appendChapter(title:"第二章",text:"",to:&data))
        XCTAssertEqual(data,original)
        XCTAssertThrowsError(try ReaderTextTools.appendChapter(title:"超限",text:String(repeating:"a",count:ReaderTextTools.maxChapterBytes+1),to:&data))
        XCTAssertEqual(data,original)
    }
}
