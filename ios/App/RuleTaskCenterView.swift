// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SourceCore
import NetworkCore

@MainActor struct RuleTaskCenterView:View{
    @Binding var data:Data
    @AppStorage("reader.rulesub.catalog.v1") private var catalogData=Data()
    @AppStorage("reader.ruleTasks.background.v1") private var backgroundEnabled=false
    @AppStorage("reader.ruleTasks.backgroundStatus.v1") private var backgroundStatus=""
    @State private var selection:UUID?
    @State private var interval=24
    @State private var message=""
    @State private var enabling:UUID?
    private var tasks:[ScheduledRuleTask]{(try? RuleTaskSchedule.decode(data)) ?? []}
    private var available:[RuleSubscriptionRecord]{
        ((try? RuleSubscriptionCatalog.decode(catalogData)) ?? []).filter{record in
            [0,1].contains(record.type) && !tasks.contains{$0.subscriptionID==record.id}
        }
    }
    var body:some View{
        Form{
            Section("系统后台刷新"){
                Toggle("允许 iOS 后台刷新",isOn:$backgroundEnabled)
                Text("默认关闭。开启后允许已启用的订阅在 iOS 分配的后台时间执行；每次最多1项。系统不保证具体时间，强制退出后可能不运行。").font(.caption)
                if !backgroundStatus.isEmpty{Text(backgroundStatus).font(.caption)}
            }
            Section("自动任务"){
                Text("前台检查到期任务；可独立授权系统后台刷新。启用后访问已保存的 HTTPS 订阅地址，只新增缺失来源，不覆盖已有配置、不运行脚本。").font(.caption)
                if tasks.isEmpty{Text("暂无任务").foregroundStyle(.secondary)}
                ForEach(tasks){task in
                    VStack(alignment:.leading,spacing:6){
                        HStack{Text(task.name).font(.headline);Spacer();Toggle("启用",isOn:Binding(get:{task.enabled},set:{value in if value{enabling=task.id}else{change(task.id){$0.enabled=false}}})).labelsHidden()}
                        Text(task.url).font(.caption).lineLimit(1)
                        Picker("间隔",selection:Binding(get:{task.intervalHours},set:{hours in change(task.id){$0.intervalHours=hours}})){
                            ForEach([1,6,24,168],id:\.self){Text("\($0) 小时").tag($0)}
                        }
                        if let attempt=task.lastAttempt{Text("最近尝试 "+attempt.formatted()).font(.caption)}
                        if let success=task.lastSuccess{Text("最近成功 "+success.formatted()).font(.caption)}
                        if let result=task.result{Text(result).font(.caption).foregroundStyle(.secondary)}
                    }
                }.onDelete{offsets in edit{values in values.remove(atOffsets:offsets)}}
            }
            Section("新增任务"){
                Picker("已保存订阅",selection:$selection){
                    Text("请选择").tag(Optional<UUID>.none)
                    ForEach(available){record in Text(record.name).tag(Optional(record.id))}
                }
                Picker("更新间隔",selection:$interval){ForEach([1,6,24,168],id:\.self){Text("\($0) 小时").tag($0)}}
                Button("添加（默认关闭）"){add()}.disabled(selection==nil)
                Text("当前支持书源和 RSS 源订阅；替换规则仍需手动预览。").font(.caption)
            }
            if !message.isEmpty{Text(message).font(.caption)}
        }.navigationTitle("定时任务")
        .confirmationDialog("允许此订阅按设定间隔在前台联网？",isPresented:Binding(get:{enabling != nil},set:{if !$0{enabling=nil}}),titleVisibility:.visible){
            Button("启用"){if let id=enabling{change(id){$0.enabled=true};enabling=nil}}
        }message:{Text("只追加缺失来源；不会静默覆盖现有规则。")}
    }
    private func edit(_ action:(inout [ScheduledRuleTask])->Void){
        do{var values=try RuleTaskSchedule.decode(data);action(&values);data=try RuleTaskSchedule.encode(values);message=""}
        catch{message="任务配置无效或超出限制，保留原数据"}
    }
    private func change(_ id:UUID,_ action:(inout ScheduledRuleTask)->Void){
        edit{values in if let i=values.firstIndex(where:{$0.id==id}){action(&values[i])}}
    }
    private func add(){
        guard let record=available.first(where:{$0.id==selection}),let url=URL(string:record.url),HTTPSOrigin(url) != nil else{message="请选择有效 HTTPS 订阅";return}
        edit{$0.append(ScheduledRuleTask(subscription:record,intervalHours:interval))}
        selection=nil
    }
}
