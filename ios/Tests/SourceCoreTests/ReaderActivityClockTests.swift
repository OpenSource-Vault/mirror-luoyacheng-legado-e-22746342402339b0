// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
import SigmaCore

final class ReaderActivityClockTests:XCTestCase{
    func testWaitPauseResumeAndDuplicateStop(){
        var clock=ReaderActivityClock()
        XCTAssertEqual(clock.measure(at:10),0)
        clock.start(at:20);clock.start(at:21)
        XCTAssertEqual(clock.measure(at:24.75,stopping:true),4)
        XCTAssertEqual(clock.measure(at:30,stopping:true),0)
        XCTAssertEqual(clock.measure(at:120),0)
        clock.start(at:200)
        XCTAssertEqual(clock.measure(at:200.25),1)
        XCTAssertEqual(clock.measure(at:202.25,stopping:true),2)
        XCTAssertEqual(clock.measure(at:500),0)
    }
    func testDelayedMeasurementCrossesMidnightOnce()throws{
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=try XCTUnwrap(TimeZone(secondsFromGMT:0))
        let end=try XCTUnwrap(ISO8601DateFormatter().date(from:"2026-12-26T00:00:02Z"))
        let parts=ReaderActivityCalendar.pulses(seconds:125,endingAt:end)
        XCTAssertEqual(parts.map(\.seconds),[60,60,5])
        var totals=[String:Int]()
        for part in parts{
            totals.merge(ReaderActivityCalendar.split(seconds:part.seconds,endingAt:part.end,calendar:calendar),uniquingKeysWith:+)
        }
        XCTAssertEqual(totals,["2026-12-25":123,"2026-12-26":2])
    }
}
