import XCTest
import Foundation
import SourceCore

final class RuleTaskScheduleTests:XCTestCase{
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
    func testBoundsAndDuplicateSubscription()throws{
        let record=RuleSubscriptionRecord(name:"fixture",url:"https://example.test/rules",type:1)
        let a=ScheduledRuleTask(subscription:record,enabled:true)
        XCTAssertThrowsError(try RuleTaskSchedule.encode([a,ScheduledRuleTask(subscription:record)]))
        let wrong=RuleSubscriptionRecord(name:"replace",url:record.url,type:3)
        XCTAssertThrowsError(try RuleTaskSchedule.encode([ScheduledRuleTask(subscription:wrong)]))
        let tasks=(0..<5).map{index in ScheduledRuleTask(subscription:RuleSubscriptionRecord(name:"n",url:"https://example.test/\(index)",type:0),enabled:true)}
        XCTAssertEqual(RuleTaskSchedule.due(tasks,at:Date(),limit:5).count,3)
    }
}
