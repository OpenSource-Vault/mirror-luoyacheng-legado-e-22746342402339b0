// SPDX-License-Identifier: GPL-3.0-only
// UI port: CCSSNE/legado item_txt_toc_rule.xml and txt_toc_rule menus.
import SwiftUI
import UniformTypeIdentifiers
import LocalBookCore
import NetworkCore

@MainActor struct OriginalTXTTOCRuleView:View{
    @AppStorage(OriginalTXTTOCRule.storageKey) private var data=Data()
    @State private var selection=Set<Int64>()
    @State private var editor:OriginalTXTTOCRule?
    @State private var importing=false
    @State private var network=false
    @State private var qr=false
    @State private var address=""
    @State private var help=false
    @State private var work:Task<Void,Never>?
    @State private var exporting=false
    @State private var file=SourceJSONFile()
    @State private var error:String?
    private var rules:[OriginalTXTTOCRule]{OriginalTXTTOCRule.load(data)}
    var body:some View{
        List(rules){rule in
            VStack(alignment:.leading,spacing:6){
                HStack(spacing:8){
                    Button{if selection.contains(rule.id){selection.remove(rule.id)}else{selection.insert(rule.id)}}label:{
                        ReaderChoiceRow(title:rule.name,symbol:"list.number",selected:selection.contains(rule.id))
                    }.buttonStyle(.plain)
                    Toggle("启用 \(rule.name)",isOn:Binding(get:{rule.enable},set:{value in var next=rule;next.enable=value;save(next)})).labelsHidden().fixedSize()
                    ReaderAnchoredMenu(title:"规则操作",symbol:"ellipsis",width:260){
                        ReaderMenuButton(title:"编辑规则",symbol:"square.and.pencil"){editor=rule}
                        ReaderMenuButton(title:"置顶",symbol:"arrow.up.to.line"){move([rule.id],top:true)}
                        ReaderMenuButton(title:"置底",symbol:"arrow.down.to.line"){move([rule.id],top:false)}
                        ReaderMenuButton(title:"导出规则",symbol:"square.and.arrow.up"){export([rule])}
                    }
                    ReaderDeleteButton(message:"删除“\(rule.name)”？"){persist(rules.filter{$0.id != rule.id})}
                }
                if let example=rule.example,!example.isEmpty{Text(example).font(.caption).foregroundStyle(.secondary)}
            }.padding(.vertical,8)
        }.listStyle(.insetGrouped).navigationTitle("TXT 目录规则").readerThemedNavigation()
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){Button{editor=OriginalTXTTOCRule(serialNumber:rules.count)}label:{Image(systemName:"plus")}}
            ToolbarItem(placement:.topBarTrailing){
                ReaderAnchoredMenu(title:"规则管理",symbol:"ellipsis"){
                    if !selection.isEmpty{
                        Text("已选择 \(selection.count) 项").font(.caption).foregroundStyle(.secondary)
                        batchActions
                        Divider()
                    }
                    ReaderMenuButton(title:"本地导入",symbol:"tray.and.arrow.down"){importing=true}
                    ReaderMenuButton(title:"网络导入",symbol:"globe"){address="";network=true}
                    ReaderMenuButton(title:"二维码导入",symbol:"qrcode"){qr=true}
                    ReaderMenuButton(title:"导入默认规则",symbol:"arrow.down.doc"){persist(OriginalTXTTOCRule.merged(rules,OriginalTXTTOCRule.defaults))}
                    ReaderMenuButton(title:"帮助",symbol:"questionmark.circle"){help=true}
                }
            }
        }
        .safeAreaInset(edge:.bottom){
            HStack{
                Button(selection.count==rules.count ? "取消全选":"全选"){selection=selection.count==rules.count ? []:Set(rules.map(\.id))}
                Text("\(selection.count)/\(rules.count)").foregroundStyle(.secondary)
                Spacer()
                ReaderDeleteButton(message:"删除所选 \(selection.count) 条目录规则？",showTitle:true){[ids=selection] in
                    persist(rules.filter{!ids.contains($0.id)})
                }.disabled(selection.isEmpty)
                ReaderAnchoredMenu(title:"批量操作",symbol:"ellipsis"){batchActions}.disabled(selection.isEmpty)
            }.readerBatchBar()
        }
        .sheet(item:$editor){rule in OriginalTXTTOCEditor(rule:rule){save($0)}}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json,.plainText]){result in
            do{
                let url=try result.get(),access=url.startAccessingSecurityScopedResource()
                defer{if access{url.stopAccessingSecurityScopedResource()}}
                let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max
                guard size<=1024*1024 else{throw TXTError.limit}
                persist(OriginalTXTTOCRule.merged(rules,try OriginalTXTTOCRule.decode(Data(contentsOf:url))))
            }catch{self.error=error.localizedDescription}
        }
        .alert("网络导入",isPresented:$network){TextField("JSON 或 HTTPS 地址",text:$address);Button("确定"){importText(address)};Button("取消",role:.cancel){}}
        .sheet(isPresented:$qr){LiveSourceScanner{value in qr=false;importText(value)}}
        .alert("帮助",isPresented:$help){Button("确定"){} }message:{Text("目录规则以正则表达式识别 TXT 章节标题；启用的规则用于新导入书籍自动分章。")}
        .overlay{if work != nil{VStack{ProgressView("正在导入");Button("取消"){work?.cancel()}}.readerBatchBar()}}
        .onDisappear{work?.cancel()}
        .fileExporter(isPresented:$exporting,document:file,contentType:.json,defaultFilename:"txtTocRule.json"){result in if case .failure(let error)=result{self.error=error.localizedDescription}}
        .alert("TXT 目录规则",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
    }
    private var batchActions:some View{
        Group{
            ReaderMenuButton(title:"启用选中",symbol:"checkmark.circle"){setEnabled(true)}
            ReaderMenuButton(title:"禁用选中",symbol:"minus.circle"){setEnabled(false)}
            ReaderMenuButton(title:"选中置顶",symbol:"arrow.up.to.line"){move(selection,top:true)}
            ReaderMenuButton(title:"选中置底",symbol:"arrow.down.to.line"){move(selection,top:false)}
            ReaderMenuButton(title:"导出选中",symbol:"square.and.arrow.up"){export(rules.filter{selection.contains($0.id)})}
        }
    }
    private func importText(_ raw:String){
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.hasPrefix("{") || value.hasPrefix("["){
            do{persist(OriginalTXTTOCRule.merged(rules,try OriginalTXTTOCRule.decode(Data(value.utf8))))}catch{self.error=error.localizedDescription}
            return
        }
        guard work==nil,let url=URL(string:value),let origin=HTTPSOrigin(url) else{error="请输入有效规则或 HTTPS 地址";return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let response=try await ExplicitDownload.perform(SourceRequest(url:url),maxBytes:1024*1024)
                try Task.checkCancellation()
                persist(OriginalTXTTOCRule.merged(rules,try OriginalTXTTOCRule.decode(response.data)))
            }catch is CancellationError{}catch{self.error=error.localizedDescription}
        }
    }
    private func persist(_ rules:[OriginalTXTTOCRule]){do{data=try JSONEncoder().encode(rules);selection.formIntersection(Set(rules.map(\.id)))}catch{self.error=error.localizedDescription}}
    private func save(_ rule:OriginalTXTTOCRule){persist(OriginalTXTTOCRule.merged(rules,[rule]))}
    private func setEnabled(_ value:Bool){persist(rules.map{var r=$0;if selection.contains(r.id){r.enable=value};return r})}
    private func move(_ ids:Set<Int64>,top:Bool){
        let picked=rules.filter{ids.contains($0.id)},others=rules.filter{!ids.contains($0.id)}
        persist((top ? Array(picked.reversed())+others:others+picked).enumerated().map{index,item in var r=item;r.serialNumber=index;return r})
    }
    private func export(_ rules:[OriginalTXTTOCRule]){do{file=SourceJSONFile(data:try JSONEncoder().encode(rules));exporting=true}catch{self.error=error.localizedDescription}}
}

@MainActor private struct OriginalTXTTOCEditor:View{
    @State var rule:OriginalTXTTOCRule
    let onSave:(OriginalTXTTOCRule)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var result=""
    var body:some View{
        NavigationStack{
            Form{
                TextField("名称",text:$rule.name)
                Section("目录规则"){TextEditor(text:$rule.rule).font(.system(.body,design:.monospaced)).frame(minHeight:110).autocorrectionDisabled().textInputAutocapitalization(.never)}
                Section("示例"){TextEditor(text:Binding(get:{rule.example ?? ""},set:{rule.example=$0})).frame(minHeight:100)}
                Button("测试"){
                    do{
                        let regex=try rule.compiled(),sample=String((rule.example ?? "").prefix(4096)),ns=sample as NSString
                        result=regex.matches(in:sample,range:NSRange(location:0,length:ns.length)).map{ns.substring(with:$0.range)}.joined(separator:"\n")
                        if result.isEmpty{result="未匹配"}
                    }catch{result=error.localizedDescription}
                }
                if !result.isEmpty{Text(result).textSelection(.enabled)}
            }.navigationTitle("编辑目录规则").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}};ToolbarItem(placement:.confirmationAction){Button("保存"){onSave(rule);dismiss()}.disabled(rule.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}}
        }
    }
}
