// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE/legado aa8819f: item_replace_rule.xml, activity_replace_edit.xml,
// replace_rule.xml, replace_rule_item.xml, replace_rule_sel.xml.
import SwiftUI
import ContentCore
import NetworkCore
import UniformTypeIdentifiers

@MainActor struct CleanupSettingsView:View{
    @Binding var preferences:CleanupPreferences
    var presentedAsSheet=true
    @Environment(\.dismiss) private var dismiss
    @State private var draft=CleanupPreferences()
    @State private var selection=Set<UUID>()
    @State private var group:String?
    @State private var keyword=""
    @State private var editor:LiteralReplacement?
    @State private var importing=false
    @State private var network=false
    @State private var address=""
    @State private var qr=false
    @State private var exporting=false
    @State private var file=SourceJSONFile()
    @State private var deleting=false
    @State private var help=false
    @State private var manageGroups=false
    @State private var preview:[LiteralReplacement]=[]
    @State private var previewOpen=false
    @State private var importSelection=Set<UUID>()
    @State private var importGroup=""
    @State private var appendGroup=true
    @State private var work:Task<Void,Never>?
    @State private var error:String?
    private var groups:[String]{Array(Set(draft.rules.flatMap(\.groups))).sorted()}
    private var visible:[LiteralReplacement]{
        let grouped=group.map{g in draft.rules.filter{g.isEmpty ? $0.groups.isEmpty:$0.groups.contains(g)}} ?? draft.rules
        return grouped.filter{keyword.isEmpty || $0.name.localizedCaseInsensitiveContains(keyword) || $0.pattern.localizedCaseInsensitiveContains(keyword) || $0.groups.contains(where:{$0.localizedCaseInsensitiveContains(keyword)})}
    }
    var body:some View{
        if presentedAsSheet{NavigationStack{content}}else{content}
    }
    private var content:some View{
            List{
                ForEach(visible){rule in
                    HStack(spacing:6){
                        Button{if selection.contains(rule.id){selection.remove(rule.id)}else{selection.insert(rule.id)}}label:{
                            HStack{Image(systemName:selection.contains(rule.id) ? "checkmark.square.fill":"square")
                                Text(rule.name+(rule.groups.isEmpty ? "":" ("+rule.groups.joined(separator:",")+")")).lineLimit(1);Spacer(minLength:0)}
                        }.buttonStyle(.borderless).foregroundStyle(.primary)
                        Toggle("",isOn:Binding(get:{rule.enabled},set:{value in var changed=rule;changed.enabled=value;save(changed)})).labelsHidden().fixedSize()
                        Button{editor=rule}label:{Image("ic_edit").renderingMode(.template).resizable().scaledToFit().frame(width:24,height:24).frame(width:36,height:36)}.buttonStyle(.borderless)
                        Menu{
                            Button("置顶",systemImage:"arrow.up.to.line"){move([rule.id],top:true)}
                            Button("置底",systemImage:"arrow.down.to.line"){move([rule.id],top:false)}
                            Button("删除",systemImage:"trash",role:.destructive){selection=[rule.id];deleting=true}
                        }label:{Image(systemName:"ellipsis").frame(width:30,height:36)}
                    }.padding(.vertical,4)
                }
            }.listStyle(.insetGrouped).navigationTitle("替换净化").readerThemedNavigation().searchable(text:$keyword,prompt:"搜索替换规则")
            .toolbar{
                if presentedAsSheet{ToolbarItem(placement:.cancellationAction){Button("返回"){dismiss()}}}
                ToolbarItem(placement:.topBarTrailing){Menu{
                    Button("分组管理",systemImage:"folder"){manageGroups=true}
                    Button("全部",systemImage:"square.stack"){setGroup(nil)}
                    Button("未分组",systemImage:"folder.badge.questionmark"){setGroup("")}
                    ForEach(groups,id:\.self){name in Button{setGroup(name)}label:{Label(name,systemImage:"folder")}}
                }label:{Image(systemName:"folder")}}
                ToolbarItem(placement:.topBarTrailing){Menu{
                    Button("添加替换规则",systemImage:"plus"){var rule=LiteralReplacement(name:"",pattern:"");rule.usesRegex=true;rule.androidScope=true;rule.group=group;rule.timeoutMillisecond=3000;editor=rule}
                    Button("本地导入",systemImage:"tray.and.arrow.down"){importing=true}
                    Button("网络导入",systemImage:"globe"){address="";network=true}
                    Button("二维码导入",systemImage:"qrcode"){qr=true}
                    Button("帮助",systemImage:"questionmark.circle"){help=true}
                }label:{Image(systemName:"ellipsis")}}
            }
            .safeAreaInset(edge:.bottom){
                HStack{
                    Button(!visible.isEmpty && Set(visible.map(\.id)).isSubset(of:selection) ? "取消全选":"全选"){
                        let ids=Set(visible.map(\.id));if ids.isSubset(of:selection){selection.subtract(ids)}else{selection.formUnion(ids)}
                    }
                    Text("\(selection.count)/\(visible.count)").foregroundStyle(.secondary)
                    Spacer()
                    Button("删除",systemImage:"trash",role:.destructive){deleting=true}.disabled(selection.isEmpty)
                    Menu{
                        Button("启用选中",systemImage:"checkmark.circle"){setEnabled(true)}
                        Button("禁用选中",systemImage:"minus.circle"){setEnabled(false)}
                        Button("选中置顶",systemImage:"arrow.up.to.line"){move(selection,top:true)}
                        Button("选中置底",systemImage:"arrow.down.to.line"){move(selection,top:false)}
                        Button("导出选中",systemImage:"square.and.arrow.up"){export()}
                    }label:{Image(systemName:"ellipsis")}.disabled(selection.isEmpty)
                }.readerBatchBar()
            }
            .sheet(item:$editor){rule in OriginalReplaceEditor(rule:rule){new in save(new)}}
            .sheet(isPresented:$manageGroups){OriginalReplaceGroupView(rules:$draft.rules,onChange:{commit()})}
            .sheet(isPresented:$previewOpen){importPreview}
            .fileImporter(isPresented:$importing,allowedContentTypes:[.json,.plainText]){result in
                do{
                    let url=try result.get(),access=url.startAccessingSecurityScopedResource()
                    defer{if access{url.stopAccessingSecurityScopedResource()}}
                    let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max
                    guard size<=256*1024 else{throw CleanupError.limit}
                    let bytes=try Data(contentsOf:url)
                    guard bytes.count<=256*1024,let raw=String(data:bytes,encoding:.utf8) else{throw CleanupError.limit}
                    try prepare(raw)
                }catch{self.error=error.localizedDescription}
            }
            .alert("网络导入",isPresented:$network){TextField("JSON 或 HTTPS 地址",text:$address);Button("确定"){importText(address)};Button("取消",role:.cancel){}}
            .sheet(isPresented:$qr){LiveSourceScanner{value in qr=false;importText(value)}}
            .fileExporter(isPresented:$exporting,document:file,contentType:.json,defaultFilename:"replaceRule.json"){result in if case .failure(let error)=result{self.error=error.localizedDescription}}
            .confirmationDialog("删除选中规则？",isPresented:$deleting,titleVisibility:.visible){Button("删除",systemImage:"trash",role:.destructive){draft.rules.removeAll{selection.contains($0.id)};selection=[];commit()}}
            .alert("帮助",isPresented:$help){Button("确定"){} }message:{Text("替换规则可限制书名或来源 URL、排除范围、作用于标题或正文。当前正则仍限有界语法，超时字段保留用于原版交换。")}
            .alert("替换净化",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
            .overlay{if work != nil{VStack{ProgressView("正在导入");Button("取消"){work?.cancel()}}.readerBatchBar()}}
            .onDisappear{work?.cancel()}
            .task{draft=preferences}
    }
    private var importPreview:some View{
        NavigationStack{
            List{
                Section{
                    TextField("分组",text:$importGroup)
                    Toggle("追加分组",isOn:$appendGroup)
                }
                ForEach(preview){rule in
                    Button{if importSelection.contains(rule.id){importSelection.remove(rule.id)}else{importSelection.insert(rule.id)}}label:{
                        HStack{Image(systemName:importSelection.contains(rule.id) ? "checkmark.square.fill":"square");VStack(alignment:.leading){Text(rule.name.isEmpty ? rule.pattern:rule.name);Text(draft.rules.contains{$0.exportID==rule.exportID} ? "已存在":"新增").font(.caption).foregroundStyle(.secondary)};Spacer()}
                    }.buttonStyle(.plain)
                }
            }.listStyle(.insetGrouped).navigationTitle("导入替换规则").readerThemedNavigation().toolbar{
                ToolbarItem(placement:.cancellationAction){Button("取消"){previewOpen=false}}
                ToolbarItem(placement:.confirmationAction){Button("确定"){applyImport()}.disabled(importSelection.isEmpty)}
            }.safeAreaInset(edge:.bottom){HStack{
                Button(importSelection.count==preview.count ? "取消全选":"全选"){importSelection=importSelection.count==preview.count ? []:Set(preview.map(\.id))}
                Spacer();Text("\(importSelection.count)/\(preview.count)")
            }.readerBatchBar()}
        }
    }
    private func setGroup(_ value:String?){group=value;selection=[]}
    private func commit(){
        guard draft.rules.count<=64,draft.rules.allSatisfy(\.valid),let bytes=try? JSONEncoder().encode(draft),bytes.count<=256*1024 else{error="规则不完整或超过当前兼容限制";draft=preferences;return}
        preferences=draft
    }
    private func save(_ rule:LiteralReplacement){
        if let index=draft.rules.firstIndex(where:{$0.id==rule.id}){draft.rules[index]=rule}
        else{draft.rules.append(rule)}
        commit()
    }
    private func setEnabled(_ enabled:Bool){for index in draft.rules.indices where selection.contains(draft.rules[index].id){draft.rules[index].enabled=enabled};commit()}
    private func move(_ ids:Set<UUID>,top:Bool){
        let chosen=draft.rules.filter{ids.contains($0.id)},other=draft.rules.filter{!ids.contains($0.id)}
        draft.rules=top ? chosen+other:other+chosen;commit()
    }
    private func export(){do{file=SourceJSONFile(data:try CleanupPreferences.exportOriginal(draft.rules.filter{selection.contains($0.id)}));exporting=true}catch{self.error=error.localizedDescription}}
    private func prepare(_ raw:String)throws{
        preview=try CleanupPreferences.importCompatible(raw)
        importSelection=Set(preview.filter{rule in rule.originalID==nil || !draft.rules.contains{$0.exportID==rule.exportID}}.map(\.id))
        importGroup="";appendGroup=true;previewOpen=true
    }
    private func applyImport(){
        do{
            let incoming=preview.filter{importSelection.contains($0.id)}.map{rule in
                var next=rule
                if !importGroup.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                    next.group=LiteralReplacement.splitGroups((appendGroup ? (rule.group ?? "")+",":"")+importGroup).joined(separator:",")
                }
                return next
            }
            draft.rules=try CleanupPreferences.mergingOriginal(incoming,into:draft.rules)
            commit();previewOpen=false
        }catch{self.error=error.localizedDescription;previewOpen=false}
    }
    private func importText(_ raw:String){
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.hasPrefix("{") || value.hasPrefix("["){do{try prepare(value)}catch{self.error=error.localizedDescription};return}
        guard work==nil,let url=URL(string:value),let origin=HTTPSOrigin(url) else{error="请输入有效 JSON 或 HTTPS 地址";return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let response=try await ExplicitDownload.perform(SourceRequest(url:url),maxBytes:256*1024)
                try Task.checkCancellation();try prepare(response.text())
            }catch is CancellationError{}catch{self.error=error.localizedDescription}
        }
    }
}
@MainActor private struct OriginalReplaceEditor:View{
    @State var rule:LiteralReplacement
    let onSave:(LiteralReplacement)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            Form{
                TextField("规则名称",text:$rule.name)
                TextField("分组",text:Binding(get:{rule.group ?? ""},set:{rule.group=$0}))
                Section("替换规则"){TextEditor(text:$rule.pattern).frame(minHeight:80).autocorrectionDisabled().textInputAutocapitalization(.never)}
                Toggle("使用正则表达式",isOn:$rule.usesRegex)
                Section("替换为"){TextEditor(text:$rule.replacement).frame(minHeight:60)}
                Toggle("作用于标题",isOn:$rule.title)
                Toggle("作用于正文",isOn:$rule.body)
                TextField("作用范围",text:$rule.scope)
                TextField("排除范围",text:Binding(get:{rule.excludedScope ?? ""},set:{rule.excludedScope=$0}))
                TextField("超时时间（毫秒）",value:Binding(get:{rule.timeoutMillisecond ?? 3000},set:{rule.timeoutMillisecond=$0}),format:.number).keyboardType(.numberPad)
                if !rule.valid{Text("请填写有效规则；当前只支持有界正则。").font(.caption).foregroundStyle(.secondary)}
            }.navigationTitle("编辑替换规则").readerThemedNavigation()
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("保存"){onSave(rule);dismiss()}.disabled(!rule.valid)}
            }
        }
    }
}
@MainActor private struct OriginalReplaceGroupView:View{
    @Binding var rules:[LiteralReplacement]
    let onChange:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected:String?
    @State private var name=""
    @State private var editing=false
    private var groups:[String]{Array(Set(rules.flatMap(\.groups))).sorted()}
    var body:some View{
        NavigationStack{
            List(groups,id:\.self){group in
                HStack{Text(group);Spacer();Menu{
                    Button("重命名"){selected=group;name=group;editing=true}
                    Button("删除",systemImage:"trash",role:.destructive){change(group,to:"")}
                }label:{Image(systemName:"ellipsis")}}
            }.navigationTitle("分组管理").readerThemedNavigation().toolbar{
                ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button{selected=nil;name="";editing=true}label:{Image(systemName:"plus")}}
            }
            .alert("分组名称",isPresented:$editing){TextField("名称",text:$name);Button("确定"){if let selected{change(selected,to:name)}else{for i in rules.indices where rules[i].groups.isEmpty{rules[i].group=name};onChange()}};Button("取消",role:.cancel){}}
        }
    }
    private func change(_ old:String,to new:String){
        for i in rules.indices where rules[i].groups.contains(old){
            rules[i].group=LiteralReplacement.splitGroups(rules[i].groups.filter{$0 != old}.joined(separator:",")+","+new).joined(separator:",")
        };onChange()
    }
}
