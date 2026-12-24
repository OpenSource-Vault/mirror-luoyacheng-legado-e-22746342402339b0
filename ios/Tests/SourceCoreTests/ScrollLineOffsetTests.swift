// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
import SigmaCore

final class ScrollLineOffsetTests: XCTestCase {
    func testPartialLineRestoresAndScalesOnReflow() {
        let shift = ScrollLineOffset.capture(y:124.125,lineY:112,height:24.25)
        XCTAssertEqual(shift,5000)
        XCTAssertEqual(ScrollLineOffset.restored(shift,lineY:112,height:24.25,maximum:510),124.125,accuracy:0.01)
        XCTAssertEqual(ScrollLineOffset.restored(shift,lineY:240,height:36,maximum:510),258)
        let gap = ScrollLineOffset.capture(y:93,lineY:100,height:20)
        XCTAssertEqual(gap,-3500)
        XCTAssertEqual(ScrollLineOffset.restored(gap,lineY:200,height:40,maximum:510),186)
    }

    func testRecentScrollHistoryReordersByChapterKeyAndEvictsOldest() throws {
        let digest=String(repeating:"a",count:64)
        func chapter(_ index:Int) -> ChapterRecord {
            ChapterRecord(fields:["url":.string("row-\(index)"),"index":.integer(Int64(index+1)),"title":.string("新标题")])
        }
        var book=LibraryRecord(fields:["bookUrl":.string("key")])
        for i in 0..<14 {
            let p=ReadingPosition(chapterURL:"row-\(i)",chapterIndex:i,chapterTitle:"旧标题",offset:17+i,
                                  contentDigest:digest,paragraphAnchor:"段落",scrollLineOffset:150+i)
            book=try book.updatingReading(position:p)
        }
        let reopened=try JSONDecoder().decode(LibraryRecord.self,from:JSONEncoder().encode(book))
        let history=reopened.scrollChapterHistory
        XCTAssertNil(history.position(for:chapter(0)))
        XCTAssertEqual(history.position(for:chapter(1))?.offset,18)
        let last=try XCTUnwrap(history.position(for:chapter(12)))
        XCTAssertEqual(last.chapterIndex,13)
        XCTAssertEqual(last.chapterTitle,"新标题")
        XCTAssertEqual(last.offset,29)
        XCTAssertEqual(last.scrollLineOffset,162)
        XCTAssertEqual(last.contentDigest,digest)
        XCTAssertEqual(last.paragraphAnchor,"段落")
        XCTAssertNil(history.position(for:chapter(13)))
        XCTAssertEqual(reopened.readingPosition?.chapterURL,"row-13")
        XCTAssertTrue(reopened.completedChapterURLs.isEmpty)
        XCTAssertTrue(reopened.readingBookmarks.isEmpty)
    }

    func testScrollReturnRemovesStaleStartAndRejectsInvalidRecords() {
        let row=ChapterRecord(fields:["url":.string("c"),"index":.integer(1),"title":.string("二")])
        let digest=String(repeating:"0",count:64)
        var history=ScrollChapterHistory()
        func position(_ offset:Int,_ shift:Int?) -> ReadingPosition {
            ReadingPosition(chapterURL:"c",chapterIndex:1,chapterTitle:"二",offset:offset,
                            contentDigest:digest,scrollLineOffset:shift)
        }
        history.remember(position(0,2500))
        XCTAssertEqual(history.position(for:row)?.scrollLineOffset,2500)
        history.remember(position(14,-500))
        XCTAssertEqual(history.position(for:row)?.offset,14)
        history.remember(position(0,0))
        XCTAssertNil(history.position(for:row))
        for invalid in [position(42,nil),position(2,Int.max),position(-1,200)] {
            history.remember(invalid)
            XCTAssertNil(history.position(for:row))
        }
        let corrupt=LibraryRecord(fields:["readerScrollReturns":.array([.string("broken")])])
        XCTAssertNil(corrupt.scrollChapterHistory.position(for:row))
    }

    func testViewportLimitsAndInvalidGeometry() {
        XCTAssertNil(ScrollLineOffset.capture(y:100,lineY:10,height:0))
        XCTAssertNil(ScrollLineOffset.capture(y:.nan,lineY:10,height:1))
        XCTAssertNil(ScrollLineOffset.capture(y:100,lineY:10,height:.leastNonzeroMagnitude))
        XCTAssertEqual(ScrollLineOffset.restored(-1000,lineY:0,height:20,maximum:70),0)
        XCTAssertEqual(ScrollLineOffset.restored(5000,lineY:90,height:20,maximum:96),96)
        XCTAssertEqual(ScrollLineOffset.restored(5000,lineY:40,height:20,maximum:0),0)
        XCTAssertEqual(ScrollLineOffset.restored(Int.max,lineY:10,height:20,maximum:100),10)
        XCTAssertEqual(ScrollLineOffset.restored(nil,lineY:10,height:20,maximum:100),10)
    }

    func testLegacyPositionAndCorruptOptionalShiftKeepUTF16Anchor() throws {
        let old = Data(#"{"chapterURL":"url","chapterIndex":2,"chapterTitle":"三","offset":3}"#.utf8)
        let position = try JSONDecoder().decode(ReadingPosition.self,from:old)
        XCTAssertNil(position.scrollLineOffset)
        let original = LibraryRecord(fields:["bookUrl":.string("book")])
        var fields = try original.updatingReading(position:position).fields
        fields["readerScrollLineOffset"] = .integer(Int64.max)
        XCTAssertEqual(LibraryRecord(fields:fields).readingPosition,position)
        let invalid = ReadingPosition(chapterURL:"url",chapterIndex:2,chapterTitle:"三",offset:3,scrollLineOffset:Int.max)
        XCTAssertThrowsError(try original.updatingReading(position:invalid))
    }
}
