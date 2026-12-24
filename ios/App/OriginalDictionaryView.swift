// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE item_dict_rule.xml, dialog_dict_rule_edit.xml, DictDialog.kt.
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import RuleEngine
import NetworkCore

@MainActor struct OriginalDictionaryRuleView:View{
    @AppStorage(OriginalDictionaryRule.storageKey) private var data=Data()
    @State private var selection=Set<String>()
    @State private var editor:OriginalDictionaryRule?
    @State private var importing=false
    @State private var online=false
    @State private var qr=false
    @State private var address=""
    @State private var exporting=false
    @State private var exportFile=SourceJSONFile()
    @State private var help=false
    @State private var error:String?
    @State private var work:Task<Void,Never>?
    private var rules:[OriginalDictionaryRule]{OriginalDictionaryRule.load(data)}
    var body:some View{
        List{
            ForEach(rules){rule in
                HStack(spacing:8){
                    Button{if selection.contains(rule.id){selection.remove(rule.id)}else{selection.insert(rule.id)}}label:{
                        ReaderChoiceRow(title:rule.name,symbol:"character.book.closed",selected:selection.contains(rule.id))
                    }.buttonStyle(.plain)
                    Toggle("启用 \(rule.name)",isOn:Binding(get:{rule.enabled},set:{value in var next=rule;next.enabled=value;save(next)})).labelsHidden().fixedSize()
                    Button{editor=rule}label:{Image(systemName:"square.and.pencil").frame(minWidth:32,minHeight:44)}.buttonStyle(.borderless).accessibilityLabel("编辑 \(rule.name)")
                    ReaderDeleteButton(message:"删除“\(rule.name)”？"){persist(rules.filter{$0.id != rule.id})}
                }.padding(.vertical,4)
            }.onMove{from,to in var next=rules;next.move(fromOffsets:from,toOffset:to);persist(next.enumerated().map{index,item in var rule=item;rule.sortNumber=index;return rule})}
        }.listStyle(.insetGrouped).navigationTitle("字典规则").readerThemedNavigation()
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){Button{editor=OriginalDictionaryRule(sortNumber:rules.count)}label:{Image(systemName:"plus")}}
            ToolbarItem(placement:.topBarTrailing){
                ReaderAnchoredMenu(title:"字典管理",symbol:"ellipsis"){
                    if !selection.isEmpty{
                        Text("已选择 \(selection.count) 项").font(.caption).foregroundStyle(.secondary)
                        batchActions
                        Divider()
                    }
                    ReaderMenuButton(title:"本地导入",symbol:"tray.and.arrow.down"){importing=true}
                    ReaderMenuButton(title:"网络导入",symbol:"globe"){address="";online=true}
                    ReaderMenuButton(title:"二维码导入",symbol:"qrcode"){qr=true}
                    ReaderMenuButton(title:"导入默认规则",symbol:"arrow.down.doc"){persist(OriginalDictionaryRule.merged(rules,OriginalDictionaryRule.defaults))}
                    ReaderMenuButton(title:"帮助",symbol:"questionmark.circle"){help=true}
                }
            }
        }
        .safeAreaInset(edge:.bottom){
            HStack{
                Button(selection.count==rules.count && !rules.isEmpty ? "取消全选":"全选"){selection=selection.count==rules.count ? []:Set(rules.map(\.id))}
                Text("\(selection.count)/\(rules.count)").foregroundStyle(.secondary)
                Spacer()
                ReaderDeleteButton(message:"删除所选 \(selection.count) 条字典规则？",showTitle:true){[ids=selection] in
                    persist(rules.filter{!ids.contains($0.id)})
                }.disabled(selection.isEmpty)
                ReaderAnchoredMenu(title:"批量操作",symbol:"ellipsis"){batchActions}.disabled(selection.isEmpty)
            }.readerBatchBar()
        }
        .sheet(item:$editor){rule in OriginalDictionaryEditor(rule:rule){new in
            if rule.name != new.name && rules.contains(where:{$0.name==new.name}){self.error="字典名称已存在";return false}
            persist(OriginalDictionaryRule.merged(rules.filter{$0.name != rule.name},[new]));return true
        }}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json,.plainText]){result in
            do{
                let url=try result.get(),access=url.startAccessingSecurityScopedResource()
                defer{if access{url.stopAccessingSecurityScopedResource()}}
                let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max
                guard size<=1024*1024 else{throw RuleError.limitExceeded}
                try importData(Data(contentsOf:url))
            }catch{self.error=error.localizedDescription}
        }
        .alert("网络导入",isPresented:$online){TextField("规则 JSON 或 HTTPS 地址",text:$address);Button("确定"){importText(address)};Button("取消",role:.cancel){}}
        .sheet(isPresented:$qr){LiveSourceScanner{value in qr=false;importText(value)}}
        .fileExporter(isPresented:$exporting,document:exportFile,contentType:.json,defaultFilename:"dictRules.json"){result in if case .failure(let error)=result{self.error=error.localizedDescription}}
        .alert("字典规则",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        .alert("帮助",isPresented:$help){Button("确定"){} }message:{Text("URL 规则使用 {{key}} 代入查询词；显示规则提取结果。当前自定义 JavaScript 和完整 Java 规则仍待移植。")}
        .overlay{if work != nil{VStack{ProgressView("正在导入");Button("取消"){work?.cancel()}}.padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:8))}}
        .onDisappear{work?.cancel()}
    }
    private var batchActions:some View{
        Group{
            ReaderMenuButton(title:"启用选中",symbol:"checkmark.circle"){setEnabled(true)}
            ReaderMenuButton(title:"禁用选中",symbol:"minus.circle"){setEnabled(false)}
            ReaderMenuButton(title:"导出选中",symbol:"square.and.arrow.up"){export()}
        }
    }
    private func persist(_ rules:[OriginalDictionaryRule]){do{data=try JSONEncoder().encode(rules);selection.formIntersection(Set(rules.map(\.id)))}catch{self.error=error.localizedDescription}}
    private func save(_ rule:OriginalDictionaryRule){persist(OriginalDictionaryRule.merged(rules,[rule]))}
    private func setEnabled(_ value:Bool){persist(rules.map{var item=$0;if selection.contains(item.id){item.enabled=value};return item})}
    private func export(){do{exportFile=SourceJSONFile(data:try JSONEncoder().encode(rules.filter{selection.contains($0.id)}));exporting=true}catch{self.error=error.localizedDescription}}
    private func importData(_ bytes:Data)throws{persist(OriginalDictionaryRule.merged(rules,try OriginalDictionaryRule.decode(bytes)))}
    private func importText(_ raw:String){
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.hasPrefix("{") || value.hasPrefix("["){do{try importData(Data(value.utf8))}catch{self.error=error.localizedDescription};return}
        guard work==nil,let url=URL(string:value),let origin=HTTPSOrigin(url) else{error="请输入有效规则或 HTTPS 地址";return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let response=try await ExplicitDownload.perform(SourceRequest(url:url),maxBytes:1024*1024)
                try Task.checkCancellation()
                try importData(response.data)
            }catch is CancellationError{}catch{self.error=error.localizedDescription}
        }
    }
}
@MainActor private struct OriginalDictionaryEditor:View{
    @State var rule:OriginalDictionaryRule
    let onSave:(OriginalDictionaryRule)->Bool
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            Form{
                TextField("名称",text:$rule.name)
                Section("URL 规则"){TextEditor(text:$rule.urlRule).frame(minHeight:90).autocorrectionDisabled().textInputAutocapitalization(.never)}
                Section("显示规则"){TextEditor(text:$rule.showRule).frame(minHeight:130).autocorrectionDisabled().textInputAutocapitalization(.never)}
            }.navigationTitle("字典规则").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}};ToolbarItem(placement:.confirmationAction){Button("保存"){if onSave(rule){dismiss()}}.disabled(rule.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || rule.urlRule.isEmpty)}}
        }
    }
}
@MainActor struct OriginalDictionaryLookupView:View{
    let word:String
    @AppStorage(OriginalDictionaryRule.storageKey) private var data=Data()
    @State private var current:String?
    @State private var result=""
    @State private var loading=false
    @State private var pendingPOST:String?
    @Environment(\.dismiss) private var dismiss
    private var rules:[OriginalDictionaryRule]{OriginalDictionaryRule.load(data).filter(\.enabled)}
    var body:some View{
        NavigationStack{
            VStack(spacing:0){
                if rules.count<=4{HStack(spacing:0){ForEach(rules){rule in tab(rule).frame(maxWidth:.infinity)}}}
                else{ScrollView(.horizontal,showsIndicators:false){HStack(spacing:12){ForEach(rules){rule in tab(rule)}}}}
                Divider()
                if loading{ProgressView().padding()}
                ScrollView{Text(result).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding()}
                if rules.isEmpty{Text("没有启用的字典规则").foregroundStyle(.secondary).padding()}
            }.navigationTitle(word).readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("关闭"){dismiss()}}}
                .task{if current==nil{current=rules.first?.id}}
                .task(id:current){await lookup()}
        }.presentationDetents([.medium,.large])
            .confirmationDialog("允许向该字典提交查询词？",isPresented:Binding(get:{pendingPOST != nil},set:{if !$0{pendingPOST=nil}}),titleVisibility:.visible){
                Button("允许 POST"){
                    let selected=pendingPOST;pendingPOST=nil
                    Task{@MainActor in guard selected==current else{return};await lookup(allowPOST:true)}
                }
            }
    }
    private func tab(_ rule:OriginalDictionaryRule)->some View{
        Button{current=rule.id}label:{VStack(spacing:8){Text(rule.name).font(.subheadline).lineLimit(1);Rectangle().fill(current==rule.id ? Color.accentColor:.clear).frame(height:2)}.padding(.horizontal,6).padding(.top,12)}.buttonStyle(.plain)
    }
    private func lookup(allowPOST:Bool=false)async{
        guard let current,let rule=rules.first(where:{$0.id==current}) else{return}
        result="";loading=true
        defer{if self.current==current{loading=false}}
        do{
            if try rule.request(word:word).method == .post,!allowPOST{pendingPOST=current;return}
            let value=try await rule.lookup(word:word,allowPOST:allowPOST)
            try Task.checkCancellation()
            guard self.current==current else{return}
            result=value.isEmpty ? "没有查询结果":value
        }catch is CancellationError{}catch{if self.current==current{result=error.localizedDescription}}
    }
}
@MainActor struct OriginalReaderSelectionView:View{
    let text:String
    @State private var selected=""
    @State private var lookup=false
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            OriginalSelectablePage(text:text,selected:$selected)
                .padding(8).navigationTitle("选择文字").readerThemedNavigation()
                .toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                    ToolbarItem(placement:.confirmationAction){Button("字典"){lookup=true}.disabled(selected.isEmpty)}
                }
                .sheet(isPresented:$lookup){OriginalDictionaryLookupView(word:selected)}
        }
    }
}
private struct OriginalSelectablePage:UIViewRepresentable{
    let text:String
    @Binding var selected:String
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->UITextView{
        let view=UITextView()
        view.isEditable=false;view.isSelectable=true;view.font=UIFont.preferredFont(forTextStyle:.body);view.delegate=context.coordinator;view.backgroundColor = .clear
        view.text=text
        return view
    }
    func updateUIView(_ view:UITextView,context:Context){context.coordinator.parent=self;if view.text != text{view.text=text}}
    final class Coordinator:NSObject,UITextViewDelegate{
        var parent:OriginalSelectablePage
        init(_ parent:OriginalSelectablePage){self.parent=parent}
        func textViewDidChangeSelection(_ textView:UITextView){
            let range=textView.selectedRange,ns=(textView.text ?? "") as NSString
            guard range.location != NSNotFound,range.location<=ns.length,range.length<=ns.length-range.location else{parent.selected="";return}
            let value=ns.substring(with:range)
            parent.selected=value.utf8.count<=1024 ? value:""
        }
    }
}
