import XCTest
import Foundation
import CoreGraphics
import TypographyCore
final class PreferencesTests:XCTestCase{
    func testValidationAndPersistence()throws{
        var value=ReadingPreferences()
        value.fontSize=100;value.lineSpacing = -1;value.margin=100
        value.theme = .custom;value.customBackground="invalid";value.customForeground="#123456"
        let valid=ReadingPreferences.decode(try JSONEncoder().encode(value))
        XCTAssertEqual(valid.fontSize,40);XCTAssertEqual(valid.lineSpacing,0);XCTAssertEqual(valid.margin,40)
        XCTAssertEqual(valid.customBackground,"F7F2E5");XCTAssertNotNil(ReadingPreferences.rgb(valid.customForeground))
        XCTAssertEqual(ReadingPreferences.decode(Data("bad".utf8)),ReadingPreferences())
    }
    func testFontSizeRepagination()throws{
        let raw=String(repeating:"中文阅读测试。新的段落。\n",count:200)
        let size=CGSize(width:250,height:350)
        let small=try Paginator.pages(Paginator.attributed(raw,fontSize:16),size:size)
        let large=try Paginator.pages(Paginator.attributed(raw,fontSize:28),size:size)
        XCTAssertGreaterThan(large.count,small.count)
        let anchor=small[1].location
        XCTAssertTrue(NSLocationInRange(anchor,large[Paginator.pageIndex(for:anchor,in:large)].range))
    }
}
