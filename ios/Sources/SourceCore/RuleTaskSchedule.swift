// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Foreground task schedule. An attempt is recorded before network access, so
/// restarting or cancelling does not cause an immediate duplicate request.
public struct ScheduledRuleTask:Codable,Equatable,Sendable,Identifiable{
    public let id:UUID
    public let subscriptionID:UUID
    public let name:String
    public let url:String
    public let type:Int
    public var intervalHours:Int
    public var cron:String?
    public var enabled:Bool
    public var lastAttempt:Date?
    public var lastSuccess:Date?
    public var result:String?
    // Explicit user opt-in for scheduled networking; absent on legacy tasks.
    public var networkAuthorizedUntil:Date?
    public var networkAuthorizationID:UUID?
    public mutating func authorizeNetwork(at now:Date){
        enabled=true;networkAuthorizedUntil=now.addingTimeInterval(30*24*3600);networkAuthorizationID=UUID()
    }
    public mutating func revokeNetwork(){
        enabled=false;networkAuthorizedUntil=nil;networkAuthorizationID=nil
    }
    public func permitsNetwork(at now:Date)->Bool{
        enabled && networkAuthorizationID != nil && (networkAuthorizedUntil.map{$0>now} ?? false)
    }
    public init(id:UUID=UUID(),subscription:RuleSubscriptionRecord,intervalHours:Int=24,enabled:Bool=false){
        self.id=id;subscriptionID=subscription.id;name=subscription.name;url=subscription.url;type=subscription.type
        self.intervalHours=intervalHours;self.enabled=enabled
    }
    public var valid:Bool{
        [0,1,3].contains(type) && [1,6,24,168].contains(intervalHours) &&
        (cron.map{(try? ReaderCronSchedule($0)) != nil} ?? true) &&
        RuleSubscriptionRecord(id:subscriptionID,name:name,url:url,type:type).valid &&
        (lastAttempt?.timeIntervalSince1970.isFinite ?? true) &&
        (lastSuccess?.timeIntervalSince1970.isFinite ?? true) && (networkAuthorizedUntil?.timeIntervalSince1970.isFinite ?? true) && (result?.utf8.count ?? 0)<=256
    }
    public func due(at now:Date)->Bool{
        guard enabled,valid else{return false}
        if let cron,let schedule=try? ReaderCronSchedule(cron){return schedule.next(after:lastAttempt ?? now.addingTimeInterval(-300)).map{$0<=now} ?? false}
        guard let lastAttempt else{return true}
        return now.timeIntervalSince(lastAttempt)>=Double(intervalHours)*3600
    }
}
public enum RuleTaskSchedule{
    public static func decode(_ data:Data)throws->[ScheduledRuleTask]{
        if data.isEmpty{return []}
        guard data.count<=512*1024 else{throw SourceEditError.invalid}
        let values=try JSONDecoder().decode([ScheduledRuleTask].self,from:data)
        try validate(values);return values
    }
    public static func encode(_ tasks:[ScheduledRuleTask])throws->Data{
        try validate(tasks)
        let data=try JSONEncoder().encode(tasks)
        guard data.count<=512*1024 else{throw SourceEditError.invalid}
        return data
    }
    private static func validate(_ values:[ScheduledRuleTask])throws{
        guard values.count<=64,values.allSatisfy(\.valid),Set(values.map(\.id)).count==values.count,
              Set(values.map(\.subscriptionID)).count==values.count else{throw SourceEditError.invalid}
    }
    public static func due(_ tasks:[ScheduledRuleTask],at now:Date,limit:Int=3)->[ScheduledRuleTask]{
        Array(tasks.filter{$0.due(at:now)}.sorted{
            let a=$0.lastAttempt ?? .distantPast,b=$1.lastAttempt ?? .distantPast
            return a==b ? $0.id.uuidString<$1.id.uuidString:a<b
        }.prefix(max(0,min(3,limit))))
    }
    public static func nextDue(_ tasks:[ScheduledRuleTask],at now:Date)->Date?{
        tasks.filter{$0.enabled && $0.valid}.compactMap{task -> Date? in
            if let cron=task.cron,let schedule=try? ReaderCronSchedule(cron){return schedule.next(after:task.lastAttempt ?? now.addingTimeInterval(-300)).map{max(now,$0)}}
            return max(now,task.lastAttempt?.addingTimeInterval(Double(task.intervalHours)*3600) ?? now)
        }.min()
    }
    public static func claim(_ id:UUID,in tasks:inout [ScheduledRuleTask],at now:Date)->ScheduledRuleTask?{
        guard let index=tasks.firstIndex(where:{$0.id==id}),tasks[index].due(at:now) else{return nil}
        tasks[index].lastAttempt=now;tasks[index].result="已开始；若意外退出将在下个周期重试"
        return tasks[index]
    }
    @discardableResult public static func finish(_ claimed:ScheduledRuleTask,in tasks:inout [ScheduledRuleTask],at now:Date,result:String,success:Bool)->Bool{
        guard result.utf8.count<=256,let index=tasks.firstIndex(where:{$0.id==claimed.id}),
              tasks[index].lastAttempt==claimed.lastAttempt else{return false}
        tasks[index].result=result
        if success{tasks[index].lastSuccess=now}
        return true
    }
}
