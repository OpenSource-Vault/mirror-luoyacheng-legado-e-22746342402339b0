// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import BackgroundTasks
import SourceCore
import StorageCore
import NetworkCore
import DiagnosticsCore
import ContentCore

@MainActor final class RuleTaskRunner{
    static let identifier="org.opensourcevault.legado.reader.rule-refresh"
    static let shared=RuleTaskRunner()
    private let defaults=UserDefaults.standard
    private let repository=SourceRepository(store:SQLiteSourceStore(file:URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.sqlite"),legacyFile:URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.json")))
    private var running=false
    private var tasks:[ScheduledRuleTask]?{try? RuleTaskSchedule.decode(defaults.data(forKey:"reader.ruleTasks.v1") ?? Data())}
    private var paused:Bool{defaults.bool(forKey:"reader.ruleTasks.paused.v1")}
    private var backgroundEnabled:Bool{defaults.bool(forKey:"reader.ruleTasks.background.v1")}
    func schedule(){
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier:Self.identifier)
        guard backgroundEnabled,!paused,let tasks,let due=RuleTaskSchedule.nextDue(tasks.filter{$0.permitsNetwork(at:Date())},at:Date()) else{return}
        let request=BGAppRefreshTaskRequest(identifier:Self.identifier)
        request.earliestBeginDate=max(due,Date().addingTimeInterval(15*60))
        do{try BGTaskScheduler.shared.submit(request);defaults.set("已向 iOS 提交后台刷新请求",forKey:"reader.ruleTasks.backgroundStatus.v1")}
        catch{defaults.set("iOS 未接受后台请求；保留前台补跑",forKey:"reader.ruleTasks.backgroundStatus.v1")}
    }
    func background()async{
        guard backgroundEnabled,!paused else{return}
        _=await runDue(background:true)
        schedule()
    }
    func runDue(background:Bool=false)async->Bool{
        guard !running,!paused,(!background || backgroundEnabled),let tasks else{return false}
        running=true;defer{running=false}
        var changed=false
        for item in RuleTaskSchedule.due(tasks.filter{$0.permitsNetwork(at:Date())},at:Date(),limit:background ? 1:3){
            if Task.isCancelled || paused || (background && !backgroundEnabled){break}
            if await execute(item.id,background:background){changed=true}
        }
        return changed
    }
    private func catalogContains(_ task:ScheduledRuleTask)->Bool{
        guard let values=try? RuleSubscriptionCatalog.decode(defaults.data(forKey:"reader.rulesub.catalog.v1") ?? Data()) else{return false}
        return values.contains{$0.id==task.subscriptionID && $0.url==task.url && $0.type==task.type}
    }
    private func persist(_ tasks:[ScheduledRuleTask])throws{
        defaults.set(try RuleTaskSchedule.encode(tasks),forKey:"reader.ruleTasks.v1")
    }
    private nonisolated static func stillAuthorized(_ claimed:ScheduledRuleTask,background:Bool)->Bool{
        let defaults=UserDefaults.standard
        guard !defaults.bool(forKey:"reader.ruleTasks.paused.v1"),
              !background || defaults.bool(forKey:"reader.ruleTasks.background.v1"),
              let tasks=try? RuleTaskSchedule.decode(defaults.data(forKey:"reader.ruleTasks.v1") ?? Data()),
              let current=tasks.first(where:{$0.id==claimed.id}),
              current.permitsNetwork(at:Date()),
              current.networkAuthorizationID==claimed.networkAuthorizationID,
              current.lastAttempt==claimed.lastAttempt,
              current.url==claimed.url,current.subscriptionID==claimed.subscriptionID,current.type==claimed.type,
              let catalog=try? RuleSubscriptionCatalog.decode(defaults.data(forKey:"reader.rulesub.catalog.v1") ?? Data()) else{return false}
        return catalog.contains{$0.id==claimed.subscriptionID && $0.url==claimed.url && $0.type==claimed.type}
    }
    private func execute(_ id:UUID,background:Bool)async->Bool{
        guard !paused,(!background || backgroundEnabled),var values=tasks,
              values.first(where:{$0.id==id})?.permitsNetwork(at:Date())==true,
              let claimed=RuleTaskSchedule.claim(id,in:&values,at:Date()) else{return false}
        do{try persist(values)}catch{return false}
        var result="执行失败",success=false
        do{
            guard catalogContains(claimed),let url=URL(string:claimed.url),let origin=HTTPSOrigin(url) else{throw SourceEditError.invalid}
            try Task.checkCancellation()
            let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:8*1024*1024,loginOrigin:origin)
            guard let until=claimed.networkAuthorizedUntil,Self.stillAuthorized(claimed,background:background) else{throw NetworkError.authorizationDenied}
            let grants=SourceAuthorizationStore(maxRequests:1,maxConcurrent:1)
            let sourceID="rule-task:"+id.uuidString
            let lease=try grants.grant(sourceKey:sourceID,origin:origin,expiresAt:min(until,Date().addingTimeInterval(120)))
            let context=try AuthorizedRequestContext(sourceID:sourceID,origin:origin,lease:lease,issuer:grants,capability:.page)
            let response=try await SourceRequestExecutor.execute(SourceRequest(url:url),context:context,client:client,additionalCheck:{Self.stillAuthorized(claimed,background:background)})
            guard origin.allows(response.url) else{throw NetworkError.invalidURL}
            try Task.checkCancellation()
            guard Self.stillAuthorized(claimed,background:background),!paused,(!background || backgroundEnabled),catalogContains(claimed),
                  let current=tasks?.first(where:{$0.id==id}),current.enabled,current.lastAttempt==claimed.lastAttempt else{throw CancellationError()}
            if claimed.type==3{
                guard response.data.count<=256*1024,let raw=String(data:response.data,encoding:.utf8) else{throw CleanupError.limit}
                let rules=try CleanupPreferences.importCompatible(raw)
                guard !rules.isEmpty else{throw CleanupError.empty}
                let old=defaults.data(forKey:"reader.cleanup.v1") ?? Data()
                var preferences=old.isEmpty ? CleanupPreferences():try JSONDecoder().decode(CleanupPreferences.self,from:old)
                let count=preferences.rules.count
                preferences.rules=try CleanupPreferences.appendingUnique(rules,to:preferences.rules)
                let added=preferences.rules.count-count
                if added>0{
                    let next=try JSONEncoder().encode(preferences)
                    let receipt=try JSONEncoder().encode([old,next])
                    guard next.count<=256*1024,receipt.count<=768*1024 else{throw CleanupError.limit}
                    try Task.checkCancellation()
                    defaults.set(receipt,forKey:"reader.cleanup.rollback.v1")
                    defaults.set(next,forKey:"reader.cleanup.v1")
                }
                result="新增 \(added) 条替换规则"
            }else{
                let docs=try SourceCodec.decode(response.data)
                guard !docs.isEmpty,docs.count<=10000,docs.allSatisfy({$0.kind == (claimed.type==0 ? .book:.rss)}) else{throw SourceEditError.invalid}
                let imported=try await repository.importAuthorizedTask(docs,context:context,commitCheck:{Self.stillAuthorized(claimed,background:background)})
                result="新增 \(imported.inserted) 条，跳过 \(imported.skipped) 条"
            }
            success=true
        }catch is CancellationError{result="已取消或停用"}catch{result="失败：订阅已删除、格式或网络不支持"}
        if var current=tasks,RuleTaskSchedule.finish(claimed,in:&current,at:Date(),result:result,success:success){try? persist(current)}
        return success
    }
}
