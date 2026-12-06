// SPDX-License-Identifier: GPL-3.0-only
// Port of CCSSNE/legado ImportBookSourceDialog and ImportBookSourceViewModel.
import SwiftUI
import SourceCore
import StorageCore

struct ImportPreviewTarget:Identifiable {let id=UUID();let preview:OriginalSourceImport}

@MainActor struct OriginalSourceImportView:View{
    let preview:OriginalSourceImport
    let repository:SourceRepository
    let onSave:(ManagedImportResult)->Void
    @State private var selection:Set<String>
    init(preview:OriginalSourceImport,repository:SourceRepository,onSave:@escaping(ManagedImportResult)->Void){
        self.preview=preview;self.repository=repository;self.onSave=onSave
        _selection=State(initialValue:preview.initiallySelected)
    }
    @State private var editedPreview:OriginalSourceImport?
    private var activePreview:OriginalSourceImport{editedPreview ?? preview}
    @AppStorage("reader.importKeepName") private var keepName=false
    @AppStorage("reader.importKeepGroup") private var keepGroup=false
    @AppStorage("reader.importKeepEnable") private var keepEnable=false
    @State private var group=""
    @State private var appendGroup=false
    @State private var groupDialog=false
    @State private var busy=false
    @State private var message:String?
    @State private var refreshRequired=false
    @Environment(\.readerChrome) private var chrome
    @State private var inspected:ImportSourceRow?
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            List{
                Section{
                    HStack{
                        Text("新增 \(activePreview.rows.filter{$0.state == .new}.count)")
                        Spacer()
                        Text("更新 \(activePreview.rows.filter{$0.state == .update}.count)")
                        Spacer()
                        Text("已有 \(activePreview.rows.filter{$0.state == .existing}.count)")
                    }.font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
                    if activePreview.duplicateCount>0 || activePreview.excludedCount>0{
                        Text("原始 \(activePreview.inputCount) 条 · 文件内重复 \(activePreview.duplicateCount) 条 · 其他类型未选 \(activePreview.excludedCount) 条")
                            .font(.caption).foregroundStyle(.secondary).listRowBackground(Color.clear)
                    }
                    if activePreview.rows.allSatisfy({$0.state == .existing}){
                        Text("全部来源已存在，默认不覆盖。若要更新定义，可手动全选后确定。")
                            .font(.caption).foregroundStyle(.secondary).listRowBackground(Color.clear)
                    }
                    if refreshRequired{
                        Button("刷新导入预览"){refreshPreview()}.foregroundStyle(chrome.accent)
                        Text("书源已变化，请重新核对后确认。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(activePreview.rows){row in
                HStack(spacing:8){
                    Button{toggle(row.id)}label:{
                        HStack(spacing:12){
                            Image(systemName:selection.contains(row.id) ? "checkmark.square.fill":"square").foregroundStyle(Color.accentColor)
                            VStack(alignment:.leading,spacing:3){
                                Text(row.incoming.name).foregroundStyle(.primary).lineLimit(1)
                                if !row.incoming.groups.isEmpty || activePreview.kind==nil{
                                    Text((activePreview.kind==nil ? (row.incoming.kind == .book ? "书源 · ":"订阅源 · "):"")+row.incoming.groups.joined(separator:"、"))
                                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.buttonStyle(.borderless)
                    Text(row.state == .new ? "新增":row.state == .update ? "更新":"已有").foregroundStyle(.secondary).font(.subheadline)
                    Button("打开"){inspected=row}.buttonStyle(.borderless).font(.subheadline)
                }.padding(.vertical,4).listRowBackground(Color.clear)
                }
            }.listStyle(.plain).scrollContentBackground(.hidden).background{ReaderPageBackground()}
            .navigationTitle(activePreview.kind.map{$0 == .rss ? "导入订阅源":"导入书源"} ?? "导入来源").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(chrome.header,for:.navigationBar).toolbarBackground(.visible,for:.navigationBar)
            .toolbarColorScheme(chrome.darkHeader ? .dark:.light,for:.navigationBar)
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
                VStack(spacing:7){
                Text("共 \(activePreview.rows.count) 条来源 · 仅保存定义，不执行脚本").font(.caption).foregroundStyle(.secondary)
                HStack{
                    Button((selection.count==activePreview.rows.count ? "取消全选":"全选")+" (\(selection.count)/\(activePreview.rows.count))"){
                        selection=selection.count==activePreview.rows.count ? []:Set(activePreview.rows.map(\.id))
                    }
                    Spacer()
                    Button("取消"){dismiss()}
                    Button("确定"){save()}.disabled(selection.isEmpty || refreshRequired)
                }
                }.padding(16).background(Color(uiColor:.systemBackground)).disabled(busy)
            }
            .sheet(item:$inspected){row in
                OriginalImportCodeEditor(row:row){document in
                    let current=try await repository.load()
                    editedPreview=try activePreview.replacing(row.id,with:document,current:current)
                    if selection.remove(row.id) != nil{selection.insert(document.id)}
                    inspected=nil
                }
            }
            .alert("自定义书源分组",isPresented:$groupDialog){TextField("分组名称",text:$group);Button("追加分组"){appendGroup=true};Button("替换分组"){appendGroup=false};Button("取消",role:.cancel){group=""}}
            .alert("导入失败",isPresented:Binding(get:{message != nil},set:{if !$0{message=nil}})){Button("确定"){message=nil}}message:{Text(message ?? "")}
            .overlay{if busy{ProgressView("正在导入…").padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:8))}}
            .disabled(busy)
            .accessibilityHint("导入仅保存书源定义，不执行规则")
        }.interactiveDismissDisabled(busy)
    }
    private func toggle(_ id:String){if selection.contains(id){selection.remove(id)}else{selection.insert(id)}}
    private func toggleState(_ state:ImportSourceState){
        let ids=Set(activePreview.rows.filter{$0.state==state}.map(\.id))
        if ids.isSubset(of:selection){selection.subtract(ids)}else{selection.formUnion(ids)}
    }
    private func refreshPreview(){
        guard !busy else{return}
        busy=true
        Task{@MainActor in
            defer{busy=false}
            do{
                let refreshed=activePreview.refreshing(current:try await repository.load())
                editedPreview=refreshed
                // Re-select only new/update rows, not records that became existing.
                selection=refreshed.initiallySelected
                refreshRequired=false
            }catch{message=error.localizedDescription}
        }
    }
    private func save(){
        guard !busy,!refreshRequired else{return}
        busy=true
        Task{@MainActor in
            defer{busy=false}
            do{
                let docs=try activePreview.selected(selection,keepName:keepName,keepGroup:keepGroup,keepEnable:keepEnable,group:group,appendGroup:appendGroup)
                let rows=activePreview.rows.filter{selection.contains($0.id)}
                let result=try await repository.importPreview(docs,mode:.replaceExisting,previewRows:rows)
                let summary=ManagedImportResult(records:result.records,inserted:result.inserted,replaced:result.replaced,
                    skipped:result.skipped+activePreview.rows.count-selection.count,
                    duplicates:activePreview.duplicateCount+result.duplicates)
                onSave(summary);dismiss()
            }catch SourceEditError.conflict{refreshRequired=true;message="预览期间书源已变化，未写入任何记录。请刷新预览后再确认。"}
            catch{message=error.localizedDescription}
        }
    }
}

// The original CodeDialog permits editing before import; nothing is persisted
// until the parent selection is confirmed.
@MainActor private struct OriginalImportCodeEditor:View{
    let row:ImportSourceRow
    let onSave:(SourceDocument) async throws->Void
    @State private var raw=""
    @State private var busy=false
    @State private var error:String?
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            TextEditor(text:$raw).font(.system(.footnote,design:.monospaced))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .padding(8).navigationTitle(row.incoming.name).navigationBarTitleDisplayMode(.inline)
                .toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(busy)}
                    ToolbarItem(placement:.confirmationAction){Button("保存"){
                        busy=true
                        Task{@MainActor in
                            defer{busy=false}
                            do{try await onSave(SourceDocument.parseSingle(raw,kind:row.incoming.kind))}
                            catch{self.error=error.localizedDescription}
                        }
                    }.disabled(busy)}
                }
                .alert("格式错误",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
                .task{raw=(try? row.incoming.editableJSON()) ?? ""}
        }.interactiveDismissDisabled(busy)
    }
}
