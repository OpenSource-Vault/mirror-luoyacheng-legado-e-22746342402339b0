import XCTest
import Foundation
import SourceCore

final class RuleTaskScheduleTests:XCTestCase{
    func testScheduledNetworkConsentExpiryRevocationAndLegacyDenial()throws{
        let now=Date(timeIntervalSince1970:10000)
        var task=ScheduledRuleTask(subscription:RuleSubscriptionRecord(name:"a",url:"https://example.test/r",type:0),enabled:true)
        XCTAssertFalse(task.permitsNetwork(at:now))
        task.authorizeNetwork(at:now)
        let previous=task.networkAuthorizationID
        XCTAssertTrue(task.permitsNetwork(at:now))
        XCTAssertFalse(task.permitsNetwork(at:now.addingTimeInterval(31*24*3600)))
        task=try RuleTaskSchedule.decode(RuleTaskSchedule.encode([task]))[0]
        XCTAssertEqual(task.networkAuthorizationID,previous)
        task.revokeNetwork();XCTAssertFalse(task.permitsNetwork(at:now))
        task.authorizeNetwork(at:now)
        XCTAssertNotEqual(previous,task.networkAuthorizationID)
    }
    func testDueClaimRestartAndCompletion()throws{
        let record=RuleSubscriptionRecord(name:"fixture",url:"https://example.test/rules",type:0)
        let start=Date(timeIntervalSince1970:10000)
        var tasks=[ScheduledRuleTask(subscription:record,intervalHours:6,enabled:true)]
        let id=tasks[0].id
        XCTAssertEqual(RuleTaskSchedule.due(tasks,at:start).map(\.id),[id])
        let claimed=try XCTUnwrap(RuleTaskSchedule.claim(id,in:&tasks,at:start))
        tasks=try RuleTaskSchedule.decode(RuleTaskSchedule.encode(tasks))
        XCTAssertNil(RuleTaskSchedule.claim(id,in:&tasks,at:start))
        XCTAssertTrue(RuleTaskSchedule.finish(claimed,in:&tasks,at:start,result:"success",success:true))
        XCTAssertEqual(tasks[0].lastSuccess,start)
        XCTAssertTrue(RuleTaskSchedule.due(tasks,at:start.addingTimeInterval(21599)).isEmpty)
        let next=start.addingTimeInterval(21600)
        XCTAssertNotNil(RuleTaskSchedule.claim(id,in:&tasks,at:next))
        XCTAssertFalse(RuleTaskSchedule.finish(claimed,in:&tasks,at:next,result:"stale",success:true))
        tasks[0].enabled=false
        XCTAssertTrue(RuleTaskSchedule.due(tasks,at:next.addingTimeInterval(21600)).isEmpty)
    }
    func testNextDueAfterClaim()throws{
        let now=Date(timeIntervalSince1970:10000)
        let record=RuleSubscriptionRecord(name:"a",url:"https://example.test/r",type:0)
        var tasks=[ScheduledRuleTask(subscription:record,intervalHours:6,enabled:true)]
        XCTAssertEqual(RuleTaskSchedule.nextDue(tasks,at:now),now)
        let id=tasks[0].id
        _=RuleTaskSchedule.claim(id,in:&tasks,at:now)
        XCTAssertEqual(RuleTaskSchedule.nextDue(tasks,at:now),now.addingTimeInterval(21600))
        tasks[0].enabled=false
        XCTAssertNil(RuleTaskSchedule.nextDue(tasks,at:now))
    }
    func testCronUpstreamSemantics()throws{
        let zone=try XCTUnwrap(TimeZone(secondsFromGMT:0))
        let formatter=ISO8601DateFormatter()
        let now=try XCTUnwrap(formatter.date(from:"2026-12-05T07:59:01Z"))
        let expected=try XCTUnwrap(formatter.date(from:"2026-12-05T08:00:00Z"))
        XCTAssertEqual(try ReaderCronSchedule("0 8 * * *").next(after:now,zone:zone),expected)
        XCTAssertEqual(try ReaderCronSchedule("0 8 1 * 6").next(after:now,zone:zone),expected)
        XCTAssertEqual(try ReaderCronSchedule("*/15 8-9 * * *").next(after:now,zone:zone),expected)
        XCTAssertThrowsError(try ReaderCronSchedule("*/0 * * * *"))
        XCTAssertThrowsError(try ReaderCronSchedule("0 25 * * *"))
        var task=ScheduledRuleTask(subscription:RuleSubscriptionRecord(name:"a",url:"https://example.test/r",type:0),enabled:true)
        task.cron="*/1 * * * *"
        XCTAssertTrue(task.due(at:now))
        let roundtrip=try RuleTaskSchedule.decode(RuleTaskSchedule.encode([task]))
        XCTAssertEqual(roundtrip,[task])
    }
    func testBoundsAndDuplicateSubscription()throws{
        let record=RuleSubscriptionRecord(name:"fixture",url:"https://example.test/rules",type:1)
        let a=ScheduledRuleTask(subscription:record,enabled:true)
        XCTAssertThrowsError(try RuleTaskSchedule.encode([a,ScheduledRuleTask(subscription:record)]))
        let wrong=RuleSubscriptionRecord(name:"replace",url:record.url,type:3)
        XCTAssertEqual(try RuleTaskSchedule.decode(RuleTaskSchedule.encode([ScheduledRuleTask(subscription:wrong)])).first?.type,3)
        let tasks=(0..<5).map{index in ScheduledRuleTask(subscription:RuleSubscriptionRecord(name:"n",url:"https://example.test/\(index)",type:0),enabled:true)}
        XCTAssertEqual(RuleTaskSchedule.due(tasks,at:Date(),limit:5).count,3)
    }
}
