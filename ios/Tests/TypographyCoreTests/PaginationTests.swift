import XCTest
import Foundation
import CoreGraphics
import TypographyCore
final class PaginationTests:XCTestCase{
    func testCompleteUTF16Coverage()throws{
        let raw=String(repeating:"中文排版，测试👨‍👩‍👧‍👦 e\u{301}。下一段。\n\n",count:90)
        let attributed=Paginator.attributed(raw),pages=try Paginator.pages(attributed,size:CGSize(width:240,height:320))
        XCTAssertGreaterThan(pages.count,1)
        let ns=raw as NSString
        XCTAssertEqual(pages.map{ns.substring(with:$0.range)}.joined(),raw)
        for index in pages.indices{
            let span=pages[index]
            XCTAssertEqual(span.location,index==0 ? 0:pages[index-1].location+pages[index-1].length)
            XCTAssertEqual(ns.rangeOfComposedCharacterSequences(for:span.range),span.range)
        }
    }
    func testResizeAndOffset()throws{
        let attributed=Paginator.attributed(String(repeating:"阅读测试文字。\n",count:100))
        let small=try Paginator.pages(attributed,size:CGSize(width:180,height:200))
        let large=try Paginator.pages(attributed,size:CGSize(width:340,height:500))
        XCTAssertGreaterThan(small.count,large.count)
        let offset=small[1].location,index=Paginator.pageIndex(for:offset,in:large)
        XCTAssertTrue(NSLocationInRange(offset,large[index].range))
        XCTAssertThrowsError(try Paginator.pages(attributed,size:.zero))
    }
    func testEmpty()throws{
        XCTAssertTrue(try Paginator.pages(Paginator.attributed(""),size:CGSize(width:200,height:300)).isEmpty)
    }
}
