// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
import SigmaCore

final class ReaderTextSelectionTests: XCTestCase {
    func testPagedAndScrolledSelectionCopyTheSameComposedText() throws {
        let body = "首页\n第二页：👨‍👩‍👧‍👦e\u{301}阅\n下一行" as NSString
        let page = body.range(of: "第二页：👨‍👩‍👧‍👦e\u{301}阅")
        let expected = body.range(of: "👨‍👩‍👧‍👦e\u{301}")
        let partial = NSRange(location: expected.location + 1, length: expected.length - 2)
        let local = NSRange(location: partial.location - page.location, length: partial.length)
        XCTAssertEqual(ReaderTextSelection.chapterRange(local, page: page, text: body), expected)
        let chapter = NSRange(location: 0, length: body.length)
        XCTAssertEqual(ReaderTextSelection.chapterRange(partial, page: chapter, text: body), expected)
        let across = body.range(of: "阅\n下一行")
        XCTAssertEqual(ReaderTextSelection.chapterRange(across, page: chapter, text: body), across)
    }

    func testDragBothWaysRetainsTouchedWordAndComposedEndpoints() throws {
        let prefix = String(repeating: "山川与河流", count: 80)
        let body = (prefix + "👩🏽‍🚀\n原词\ne\u{301}尾") as NSString
        let word = body.range(of: "原词")
        func selected(_ offset: Int) throws -> String {
            body.substring(with: try XCTUnwrap(ReaderTextSelection.extending(word, to: offset, in: body)))
        }
        XCTAssertEqual(try selected(0), prefix + "👩🏽‍🚀\n原词")
        XCTAssertEqual(try selected(prefix.utf16.count + 1), "👩🏽‍🚀\n原词")
        XCTAssertEqual(try selected(word.location + 1), "原词")
        XCTAssertEqual(try selected(NSMaxRange(word) + 2), "原词\ne\u{301}")
        XCTAssertEqual(try selected(body.length), "原词\ne\u{301}尾")
        XCTAssertNil(ReaderTextSelection.extending(word, to: NSNotFound, in: body))
        XCTAssertNil(ReaderTextSelection.extending(NSRange(location: 2, length: Int.max), to: 0, in: body))
    }

    func testStaleTextKitRangesCannotIndexNewPage() {
        let body: NSString = "正文"
        let page = NSRange(location: 0, length: 2)
        for range in [NSRange(location: NSNotFound, length: 1), NSRange(location: -1, length: 1),
                      NSRange(location: 1, length: Int.max), NSRange(location: 1, length: -1),
                      NSRange(location: 1, length: 0), NSRange(location: 2, length: 1)] {
            XCTAssertNil(ReaderTextSelection.chapterRange(range, page: page, text: body))
            XCTAssertNil(ReaderTextSelection.chapterRange(page, page: range, text: body))
        }
    }

    func testIndentAndEndOfLineFallback() {
        let text: NSString = "　　字\n📚 "
        XCTAssertEqual(ReaderTextSelection.nearestCharacter(to: 0, in: text), text.range(of: "字"))
        XCTAssertEqual(ReaderTextSelection.nearestCharacter(to: text.length, in: text), text.range(of: "📚"))
        XCTAssertNil(ReaderTextSelection.nearestCharacter(to: NSNotFound, in: text))
        XCTAssertNil(ReaderTextSelection.nearestCharacter(to: 0, in: "   \n"))
    }
}
