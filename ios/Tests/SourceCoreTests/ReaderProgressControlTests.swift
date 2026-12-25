// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import SigmaCore

final class ReaderProgressControlTests: XCTestCase {
    func testReleaseOnlyOnceAndCancellationKeepsCommittedLocation() {
        var progress = ReaderProgressControl()
        progress.synchronize(index: 2, count: 20)
        progress.begin()
        XCTAssertEqual(progress.preview(10.6), 11)
        XCTAssertEqual(progress.index, 2)
        progress.cancel()
        XCTAssertNil(progress.release(10.6))
        XCTAssertEqual(progress.index, 2)
        progress.begin()
        XCTAssertEqual(progress.release(10.6), 11)
        XCTAssertNil(progress.release(19))
        XCTAssertEqual(progress.index, 11)
    }

    func testReflowOrRepositionCancelsPendingDrag() {
        var progress = ReaderProgressControl()
        progress.synchronize(index: 3, count: 20)
        progress.begin()
        progress.synchronize(index: 3, count: 9)
        XCTAssertNil(progress.release(8))
        progress.begin()
        progress.synchronize(index: 6, count: 9)
        XCTAssertNil(progress.release(0))
        progress.begin()
        progress.synchronize(index: 6, count: 9)
        XCTAssertEqual(progress.release(42), 8)
        progress.begin()
        XCTAssertNil(progress.release(.nan))
        XCTAssertEqual(progress.index, 8)
    }

    func testAccessibilityAdjustmentIsDiscreteAndSingleChapterHasNoPhantomPage() {
        var progress = ReaderProgressControl()
        XCTAssertEqual(progress.description(for: 0), "0 / 0")
        progress.synchronize(index: 0, count: 1)
        XCTAssertNil(progress.adjust(forward: true))
        XCTAssertEqual(progress.description(for: 1), "1 / 1")
        progress.synchronize(index: 0, count: 10)
        progress.begin()
        XCTAssertEqual(progress.description(for: 9), "10 / 10")
        XCTAssertEqual(progress.adjust(forward: true), 1)
        XCTAssertNil(progress.release(9))
        XCTAssertEqual(progress.adjust(forward: false), 0)
        XCTAssertNil(progress.adjust(forward: false))
    }
}
