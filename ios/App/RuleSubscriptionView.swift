// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SourceCore
import StorageCore
import NetworkCore
import ContentCore

/// Explicit foreground rule subscription refresh. No JS execution, automatic
/// replacement or deletion. Persist the three most recently selected endpoints.
@MainActor struct RuleSubscriptionView:View{
    let repository:SourceRepository
    let onSave:([SourceDocument])->Void
    @AppStorage("reader.rulesub.book.v1") private var bookAddress=""
    @AppStorage("reader.rulesub.rss.v1") private var rssAddress=""
    @AppStorage("reader.rulesub.replace.v1") private var replacementAddress=""
    @AppStorage("reader.cleanup.v1") private var cleanupData=Data()
    @AppStorage("reader.rulesub.catalog.v1") private var catalogData=Data()
    @State private var catalog:[RuleSubscriptionRecord]=[]
    @State private var subscriptionName=""
    @State private var selectedID:UUID?
    @State private var type=0
    @State private var address=""
    @State private var preview:SourceUpdatePreview?
    @State private var replacement:[LiteralReplacement]=[]
    @AppStorage("reader.cleanup.rollback.v1") private var rollbackData=Data()
    @State private var expectedCleanup:Data?
    @State private var overwrite=false
    @State private var rollbackAvailable=false
    @State private var rollbackConfirm=false
    @State private var work:Task<Void,Never>?
    @State private var saving=false
    @State private var message=""
    var body:some View{
        Form{
            Section("已保存订阅（\(catalog.count)）"){
                ForEach(catalog){record in
                    Button{select(record)}label:{VStack(alignment:.leading){Text(record.name);Text(record.url).font(.caption).lineLimit(1);if let date=record.lastApplied{Text("最近应用 "+date.formatted()).font(.caption2)}}}.disabled(work != nil || saving)
                }.onDelete{offsets in var next=catalog;next.remove(atOffsets:offsets);persist(next)}
                Text("删除订阅配置不会删除已导入的规则。").font(.caption)
            }.disabled(work != nil || saving)
            Section("规则订阅"){
                Picker("类型",selection:$type){Text("书源").tag(0);Text("RSS 源").tag(1);Text("替换规则").tag(3)}
                    .disabled(work != nil || saving)
                TextField("HTTPS JSON 地址",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(work != nil || saving)
                TextField("订阅名称（可选）",text:$subscriptionName).disabled(work != nil || saving)
                Button("保存订阅地址"){saveSubscription()}.disabled(address.isEmpty || work != nil || saving)
                Button("获取更新并预览"){load()}.disabled(address.isEmpty || work != nil || saving)
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                Text("可保存最多64个订阅；仅手动刷新。预览后必须确认应用，不执行订阅脚本。").font(.caption)
            }
            if let preview{
                Section("预览"){
                    Text("新增 \(preview.added) · 变更 \(preview.changed) · 相同 \(preview.unchanged)")
                    ForEach(Array(preview.incoming.prefix(20))){source in Text(source.name).lineLimit(1)}
                    Toggle("允许覆盖已有来源",isOn:$overwrite)
                    Button("确认应用"){applySources(preview)}.disabled(saving || work != nil)
                    Text("只更新所列来源，保留其他来源；预览后本地定义有变更则拒绝写入。").font(.caption)
                }
            }
            if !replacement.isEmpty{
                Section("替换规则预览（追加）"){
                    ForEach(replacement){rule in Text(rule.name)}
                    Button("确认追加规则"){applyReplacement()}.disabled(saving || work != nil)
                    Text("最多64条规则，不自动删除或覆盖已有规则。").font(.caption)
                }
            }
            if rollbackAvailable{Button("恢复最近被覆盖的来源定义"){rollbackConfirm=true}.disabled(saving || work != nil)}
            if !rollbackData.isEmpty{Button("撤销最近替换规则更新"){rollbackReplacement()}.disabled(saving || work != nil)}
            if !message.isEmpty{Text(message).font(.caption)}
        }.navigationTitle("规则订阅").readerThemedNavigation()
        .confirmationDialog("恢复上次覆盖的来源定义？",isPresented:$rollbackConfirm,titleVisibility:.visible){Button("恢复"){restoreSources()}}message:{Text("保留新添加的来源，不删除文章、收藏或其他关联数据。若来源已再次修改则拒绝恢复。") }
        .task{address=bookAddress;do{catalog=try RuleSubscriptionCatalog.decode(catalogData);rollbackAvailable=try await repository.hasSubscriptionRollback()}catch{message="订阅配置或恢复记录无法读取"}}
        .onChange(of:type){_,_ in reset()}
        .onChange(of:address){_,_ in reset()}
        .onDisappear{work?.cancel()}
    }
    private func select(_ record:RuleSubscriptionRecord){
        reset();selectedID=record.id;type=record.type;address=record.url;subscriptionName=record.name
    }
    private func persist(_ records:[RuleSubscriptionRecord]){
        do{_ = try RuleSubscriptionCatalog.decode(catalogData);let data=try RuleSubscriptionCatalog.encode(records);catalogData=data;catalog=records}
        catch{message="订阅配置无法保存"}
    }
    private func saveSubscription(applied:Bool=false){
        let raw=address.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let url=URL(string:raw),HTTPSOrigin(url) != nil else{message="需要有效 HTTPS 地址";return}
        let name=subscriptionName.trimmingCharacters(in:.whitespacesAndNewlines)
        let record=RuleSubscriptionRecord(name:name.isEmpty ? (url.host ?? raw):name,url:raw,type:type,lastApplied:applied ? Date():nil)
        do{let next=try RuleSubscriptionCatalog.save(record,in:RuleSubscriptionCatalog.decode(catalogData));persist(next)}
        catch{message="订阅配置无效、重复或超过限制"}
    }
    private func reset(){preview=nil;replacement=[];expectedCleanup=nil}
    private func load(){
        guard work==nil,!saving else{return}
        let raw=address.trimmingCharacters(in:.whitespacesAndNewlines),kind=type
        guard raw.utf8.count<=8192,let url=URL(string:raw),let origin=HTTPSOrigin(url) else{message="需要有效 HTTPS 地址";return}
        reset();message="读取中"
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:8*1024*1024,loginOrigin:origin)
                let grants=SourceAuthorizationStore(maxRequests:1,maxConcurrent:1)
                let sourceID="subscription:"+UUID().uuidString
                let lease=try grants.grant(sourceKey:sourceID,origin:origin,expiresAt:Date().addingTimeInterval(120))
                let context=try AuthorizedRequestContext(sourceID:sourceID,origin:origin,lease:lease,issuer:grants,capability:.page)
                let response=try await SourceRequestExecutor.execute(SourceRequest(url:url),context:context,client:client)
                guard origin.allows(response.url) else{throw NetworkError.invalidURL}
                if kind==3{
                    guard response.data.count<=256*1024,let rawText=String(data:response.data,encoding:.utf8) else{throw CleanupError.limit}
                    let rules=try CleanupPreferences.importCompatible(rawText)
                    guard !rules.isEmpty else{throw CleanupError.empty}
                    try Task.checkCancellation();expectedCleanup=cleanupData;replacement=rules;replacementAddress=raw
                }else{
                    let incoming=try SourceCodec.decode(response.data)
                    guard incoming.allSatisfy({$0.kind == (kind==0 ? .book:.rss)}) else{throw SourceEditError.invalid}
                    let current=try await repository.load()
                    try Task.checkCancellation()
                    preview=try SourceUpdatePreview(incoming:incoming,current:current)
                    if kind==0{bookAddress=raw}else{rssAddress=raw}
                }
                message="已读取，确认后才写入"
            }catch is CancellationError{message="已取消"}catch{message="更新读取失败：格式、权限或规则不支持"}
        }
    }
    private func applySources(_ value:SourceUpdatePreview){
        guard !saving,work==nil else{return};saving=true
        let mode:SourceImportMode=overwrite ? .replaceExisting:.keepExisting
        Task{@MainActor in
            defer{saving=false}
            do{
                let result=try await repository.applySourceUpdate(value,mode:mode)
                rollbackAvailable=(try? await repository.hasSubscriptionRollback()) ?? rollbackAvailable
                onSave(result.records);saveSubscription(applied:true);reset();message="新增 \(result.inserted) · 更新 \(result.replaced) · 跳过 \(result.skipped)"
            }catch{reset();message="未应用：来源已变更或写入失败，请重新预览"}
        }
    }
    private func restoreSources(){
        guard rollbackAvailable,!saving,work==nil else{return};saving=true
        Task{@MainActor in
            defer{saving=false}
            do{
                let records=try await repository.restoreSubscriptionRollback()
                onSave(records);rollbackAvailable=false;reset();message="已恢复最近覆盖的来源定义"
            }catch{message="恢复失败：来源已变更，请保留当前版本"}
        }
    }
    private func applyReplacement(){
        guard !replacement.isEmpty,let expectedCleanup,expectedCleanup==cleanupData else{reset();message="本地规则已变更，请重新预览";return}
        var draft=CleanupPreferences.decode(cleanupData)
        do{draft.rules=try CleanupPreferences.appendingUnique(replacement,to:draft.rules)}catch{message="规则超限或无效";return}
        guard draft.rules != CleanupPreferences.decode(cleanupData).rules else{reset();message="规则已存在，无需重复追加";return}
        guard let data=try? JSONEncoder().encode(draft),data.count<=256*1024 else{message="规则超限";return}
        guard let receipt=try? JSONEncoder().encode([cleanupData,data]),receipt.count<=768*1024 else{message="回滚记录超限";return}
        rollbackData=receipt;cleanupData=data;saveSubscription(applied:true);reset();message="已追加，重启后仍可撤销"
    }
    private func rollbackReplacement(){
        guard rollbackData.count<=768*1024,let receipt=try? JSONDecoder().decode([Data].self,from:rollbackData),receipt.count==2,receipt[0].count<=256*1024,cleanupData==receipt[1] else{message="规则已被修改或回滚记录损坏，拒绝覆盖";return}
        cleanupData=receipt[0];rollbackData=Data();message="已撤销"
    }
}
