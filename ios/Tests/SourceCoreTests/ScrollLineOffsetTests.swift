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
