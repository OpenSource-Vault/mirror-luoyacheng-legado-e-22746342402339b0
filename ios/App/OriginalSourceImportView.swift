// SPDX-License-Identifier: GPL-3.0-only
// Port of CCSSNE/legado ImportBookSourceDialog and ImportBookSourceViewModel.
import SwiftUI
import SourceCore
import StorageCore

@MainActor struct OriginalSourceImportView:View{
    let preview:OriginalSourceImport
    let repository:SourceRepository
    let onSave:(ManagedImportResult)->Void
    @State private var selection=Set<String>()
    @AppStorage("reader.importKeepName") private var keepName=false
    @AppStorage("reader.importKeepGroup") private var keepGroup=false
    @AppStorage("reader.importKeepEnable") private var keepEnable=false
    @State private var group=""
    @State private var appendGroup=false
    @State private var groupDialog=false
    @State private var busy=false
    @State private var message:String?
    @State private var inspected:ImportSourceRow?
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            List(preview.rows){row in
                HStack(spacing:8){
                    Button{toggle(row.id)}label:{
                        HStack(spacing:12){
                            Image(systemName:selection.contains(row.id) ? "checkmark.square.fill":"square").foregroundStyle(Color.accentColor)
                            Text(row.incoming.name).foregroundStyle(.primary).lineLimit(1)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.buttonStyle(.borderless)
                    Text(row.state == .new ? "新增":row.state == .update ? "更新":"已有").foregroundStyle(.secondary).font(.subheadline)
                    Button("打开"){inspected=row}.buttonStyle(.borderless).font(.subheadline)
                }.padding(.vertical,4)
            }.listStyle(.plain)
            .navigationTitle("导入书源").navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.topBarTrailing){Button("自定义分组"){groupDialog=true}}
                ToolbarItem(placement:.topBarTrailing){Menu{
                    Button("选择新增书源"){toggleState(.new)}
                    Button("选择更新书源"){toggleState(.update)}
                    Toggle("保留原名称",isOn:$keepName)
                    Toggle("保留分组",isOn:$keepGroup)
                    Toggle("保留启用状态",isOn:$keepEnable)
                }label:{Image(systemName:"ellipsis")}}
            }
            .safeAreaInset(edge:.bottom){
                HStack{
                    Button((selection.count==preview.rows.count ? "取消全选":"全选")+" (\(selection.count)/\(preview.rows.count))"){
                        selection=selection.count==preview.rows.count ? []:Set(preview.rows.map(\.id))
                    }
                    Spacer()
                    Button("取消"){dismiss()}
                    Button("确定"){save()}.disabled(selection.isEmpty)
                }.padding(16).background(Color(uiColor:.systemBackground)).disabled(busy)
            }
            .sheet(item:$inspected){row in
                NavigationStack{ScrollView{Text((try? row.incoming.editableJSON()) ?? "").font(.system(.footnote,design:.monospaced)).textSelection(.enabled).padding()}.navigationTitle(row.incoming.name).navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.confirmationAction){Button("关闭"){inspected=nil}}}}
            }
            .alert("自定义书源分组",isPresented:$groupDialog){TextField("分组名称",text:$group);Button("追加分组"){appendGroup=true};Button("替换分组"){appendGroup=false};Button("取消",role:.cancel){group=""}}
            .alert("导入失败",isPresented:Binding(get:{message != nil},set:{if !$0{message=nil}})){Button("确定"){message=nil}}message:{Text(message ?? "")}
            .overlay{if busy{ProgressView("正在导入…").padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:8))}}
            .disabled(busy)
            .onAppear{selection=preview.initiallySelected}
        }.interactiveDismissDisabled(busy)
    }
    private func toggle(_ id:String){if selection.contains(id){selection.remove(id)}else{selection.insert(id)}}
    private func toggleState(_ state:ImportSourceState){
        let ids=Set(preview.rows.filter{$0.state==state}.map(\.id))
        if ids.isSubset(of:selection){selection.subtract(ids)}else{selection.formUnion(ids)}
    }
    private func save(){
        busy=true
        Task{@MainActor in
            defer{busy=false}
            do{
                let docs=try preview.selected(selection,keepName:keepName,keepGroup:keepGroup,keepEnable:keepEnable,group:group,appendGroup:appendGroup)
                let result=try await repository.importPreview(docs,mode:.replaceExisting)
                onSave(result);dismiss()
            }catch{message=error.localizedDescription}
        }
    }
}
