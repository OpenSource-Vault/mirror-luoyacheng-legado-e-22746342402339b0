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
    @State private var cron=""
    @State private var cronEdit:UUID?
    @State private var cronDraft=""
    @State private var message=""
    @State private var enabling:UUID?
    private var tasks:[ScheduledRuleTask]{(try? RuleTaskSchedule.decode(data)) ?? []}
    private var available:[RuleSubscriptionRecord]{
        ((try? RuleSubscriptionCatalog.decode(catalogData)) ?? []).filter{record in
            [0,1,3].contains(record.type) && !tasks.contains{$0.subscriptionID==record.id}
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
                Text("前台检查到期任务；可独立授权系统后台刷新。启用后访问已保存的 HTTPS 订阅地址，只新增缺失来源或替换规则，不覆盖已有配置、不运行脚本。").font(.caption)
                if tasks.isEmpty{Text("暂无任务").foregroundStyle(.secondary)}
                ForEach(tasks){task in
                    VStack(alignment:.leading,spacing:6){
                        HStack{Text(task.name).font(.headline);Spacer();Toggle("启用",isOn:Binding(get:{task.enabled},set:{value in if value{enabling=task.id}else{change(task.id){$0.revokeNetwork()}}})).labelsHidden()}
                        Text(task.url).font(.caption).lineLimit(1)
                        if task.enabled && !task.permitsNetwork(at:Date()){
                            Button("重新确认联网授权"){enabling=task.id}.font(.caption)
                        }
                        Picker("间隔",selection:Binding(get:{task.intervalHours},set:{hours in change(task.id){$0.intervalHours=hours}})){
                            ForEach([1,6,24,168],id:\.self){Text("\($0) 小时").tag($0)}
                        }
                        Button(task.cron.map{"Cron: "+$0} ?? "设置 Cron（可选）"){cronDraft=task.cron ?? "";cronEdit=task.id}.font(.caption)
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
                TextField("可选 Cron：0 8 * * *",text:$cron).autocorrectionDisabled().textInputAutocapitalization(.never)
                Text("五字段：分钟 小时 日 月 星期；留空按间隔。系统后台执行时间仍不保证。").font(.caption)
                Button("添加（默认关闭）"){add()}.disabled(selection==nil)
                Text("支持书源、RSS、替换规则订阅；自动追加，不删除本地配置。").font(.caption)
            }
            if !message.isEmpty{Text(message).font(.caption)}
        }.navigationTitle("定时任务").readerThemedNavigation()
        .alert("编辑 Cron",isPresented:Binding(get:{cronEdit != nil},set:{if !$0{cronEdit=nil}})){TextField("0 8 * * *",text:$cronDraft);Button("保存"){if let id=cronEdit{let raw=cronDraft.trimmingCharacters(in:.whitespacesAndNewlines);if raw.isEmpty || (try? ReaderCronSchedule(raw)) != nil{change(id){$0.cron=raw.isEmpty ? nil:raw}}else{message="Cron 格式无效"}};cronEdit=nil};Button("取消",role:.cancel){cronEdit=nil}}message:{Text("留空恢复间隔模式。")}
        .confirmationDialog("允许此订阅按设定间隔在前台联网？",isPresented:Binding(get:{enabling != nil},set:{if !$0{enabling=nil}}),titleVisibility:.visible){
            Button("启用"){if let id=enabling{change(id){$0.authorizeNetwork(at:Date())};enabling=nil}}
        }message:{Text("联网授权有效期30天，到期需重新确认。只追加缺失来源或替换规则；不会静默覆盖现有规则。")}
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
        let raw=cron.trimmingCharacters(in:.whitespacesAndNewlines)
        guard raw.isEmpty || (try? ReaderCronSchedule(raw)) != nil else{message="Cron 格式无效";return}
        var task=ScheduledRuleTask(subscription:record,intervalHours:interval);task.cron=raw.isEmpty ? nil:raw
        edit{$0.append(task)};cron=""
        selection=nil
    }
}
