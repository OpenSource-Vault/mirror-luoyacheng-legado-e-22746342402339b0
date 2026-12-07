// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SourceCore
import StorageCore
import WebLoginCore
import NetworkCore
import BookSearchCore

struct SourceJSONFile:FileDocument {
    static var readableContentTypes:[UTType] { [.json] }
    var data:Data
    init(data:Data=Data()){ self.data=data }
    init(configuration:ReadConfiguration)throws {
        guard let data=configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data=data
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper { FileWrapper(regularFileWithContents:data) }
}

@MainActor struct SourceManagerView:View {
    let kind:SourceKind
    @Binding var records:[SourceDocument]
    let repository:SourceRepository
    let loginRegistry:LoginRegistry
    var transport:AnonymousSearchTransport?=nil
    @Environment(\.readerChrome) private var chrome
    @State private var keyword=""
    @State private var group:SourceGroupFilter = .all
    private func selectGroup(_ value:SourceGroupFilter = .all,enabled state:SourceEnabledFilter = .all,discovery:Int=0,login:Bool=false){group=value;enabled=state;discoveryFilter=discovery;loginFilter=login;checkFilter="全部"}
    @State private var enabled:SourceEnabledFilter = .all
    @State private var sort:SourceSort = .priority
    @State private var selection=Set<String>()
    @State private var selecting=false
    @State private var busy=false
    @State private var status:String?
    @State private var editor:EditorTarget?
    @State private var deleteConfirmation=false
    @State private var groupDialog=false
    @State private var groupAdd=true
    @State private var manageGroups=false
    @State private var shareURL:URL?
    @State private var sharing=false
    @State private var groupText=""
    @State private var exportConfirmation=false
    @State private var exportFile=SourceJSONFile()
    @State private var exporting=false
    @State private var importing=false
    @State private var descending=false
    @State private var domainGrouping=false
    @State private var domainSort="manual"
    @State private var discoveryFilter=0
    @State private var loginFilter=false
    @State private var textImport=false
    @State private var pendingSheetImport:ManagedImportResult?
    @State private var networkImport=false
    @State private var passphraseImport=false
    @State private var qrImport=false
    @State private var scriptImport=false
    @State private var collapsed=Set<String>()
    @State private var onlyScript=false
    @State private var advancedFilters=false
    @State private var mainPopup=false
    @State private var groupPopup=false
    @State private var showHelp=false
    @State private var showCompatibility=false
    @State private var sortPopup=false
    private var sourceGroupNames:[String]{SourceQuery.groups(in:records,kind:kind)}
    @AppStorage(SourceCheckHistory.key) private var historyData=Data()
    @State private var checkFilter="全部"
    @State private var structuredEditor:EditorTarget?
    private var discoveryCount:Int { kindRecords.filter{$0.enabled && $0.discoveryEnabled && !($0.fields["exploreUrl"]?.string ?? "").isEmpty}.count }
    private var kindRecords:[SourceDocument] { records.filter{$0.kind==kind} }
    private var checkHistory:SourceCheckHistory{SourceCheckHistory(data:historyData)}
    private var visible:[SourceDocument] {
        let history=checkHistory
        var rows=SourceQuery(kind:kind,keyword:keyword,group:group,enabled:enabled,sort:sort).apply(to:records).filter{source in
            guard !onlyScript || MainSourceEngine.isMain(source) else{return false}
            guard !loginFilter || !(source.fields["loginUrl"]?.string ?? "").isEmpty else{return false}
            if discoveryFilter != 0,source.discoveryEnabled != (discoveryFilter==1){return false}
            guard kind == .book,checkFilter != "全部" else{return true}
            guard let entry=history.result(source) else{return checkFilter=="未检测"}
            return SourceCheckHistory.label(entry)==checkFilter
        }
        switch domainSort{
        case "url":rows.sort{$0.url.localizedStandardCompare($1.url) == .orderedAscending}
        case "weight":rows.sort{($0.fields["weight"]?.int ?? 0)<($1.fields["weight"]?.int ?? 0)}
        case "time":rows.sort{($0.fields["lastUpdateTime"]?.int ?? 0)>($1.fields["lastUpdateTime"]?.int ?? 0)}
        case "response":rows.sort{($0.fields["respondTime"]?.int ?? 0)<($1.fields["respondTime"]?.int ?? 0)}
        case "enabled":return rows.sorted{a,b in if a.enabled != b.enabled{return descending ? !a.enabled:a.enabled};return a.name.localizedStandardCompare(b.name) == .orderedAscending}
        default:break
        }
        return descending ? Array(rows.reversed()):rows
    }
    private struct DisplayGroup:Identifiable {
        let id:String
        let title:String
        let records:[SourceDocument]
    }
    private var displayGroups:[DisplayGroup] {
        let grouped=Dictionary(grouping:visible){source -> String in
            if domainGrouping{return "group:"+(URL(string:source.url)?.host ?? source.url)}
            return "ungrouped"
        }
        return grouped.keys.sorted{a,b in
            if a=="ungrouped"{return false};if b=="ungrouped"{return true}
            return a.localizedStandardCompare(b) == .orderedAscending
        }.map{key in DisplayGroup(id:key,title:key=="ungrouped" ? "未分组":String(key.dropFirst(6)),records:grouped[key] ?? [])}
    }
    private var targets:Set<String> { selecting ? selection : Set(visible.map(\.id)) }
    private var title:String { kind == .book ? "书源管理" : "订阅源管理" }

    var body:some View { statusPresentation }

    private var sourceList:some View {
        Group{
            if kindRecords.isEmpty,kind == .rss{
                Text("还没有订阅源").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                List{
                    if kindRecords.isEmpty{
                        Section{
                            VStack(spacing:12){
                                Text("还没有书源").foregroundStyle(.secondary)
                                Button("本地导入",systemImage:"doc.badge.plus"){importing=true}
                                    .buttonStyle(.borderedProminent).accessibilityIdentifier("source.localImport")
                                Button("网络导入",systemImage:"globe"){networkImport=true}.buttonStyle(.borderless)
                            }.frame(maxWidth:.infinity).padding(.vertical,20)
                        }.listRowBackground(Color.clear)
                    }
                    if domainGrouping{groupedSections}else{ForEach(visible){source in sourceRow(source)}}
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }.background{ReaderPageBackground()}
        .safeAreaInset(edge:.top,spacing:0){if selecting{selectionBar}}
    }
    @ViewBuilder private var importSection:some View {
            Section {
                HStack {
                    Button { networkImport=true } label:{Label("网络导入",systemImage:"globe").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent)
                    Button { importing=true } label:{Label("本地导入",systemImage:"doc.badge.plus").frame(maxWidth:.infinity)}.buttonStyle(.bordered)
                }
                HStack(spacing:16){
                    ReaderMetric(title:"全部",value:kindRecords.count,icon:"books.vertical")
                    ReaderMetric(title:"已启用",value:kindRecords.filter{$0.enabled}.count,icon:"checkmark.circle")
                    if kind == .book{ReaderMetric(title:"发现",value:discoveryCount,icon:"safari")}
                }.padding(.vertical,5)
                HStack{
                    Button("手动导入",systemImage:"doc.on.clipboard"){textImport=true}
                    Spacer()
                    Button("扫码",systemImage:"qrcode"){qrImport=true}
                }.buttonStyle(.borderless)
                if kind == .book{NavigationLink("书源兼容性检查（离线）"){SourceCompatibilityView(sources:kindRecords)}}
            }
    }
    @ViewBuilder private var filterSection:some View {
            Section {
                if kind == .book{
                    ScrollView(.horizontal,showsIndicators:false){
                        HStack(spacing:6){
                            ForEach(["全部","抓取异常","正文异常","未检测"],id:\.self){item in
                                Button{checkFilter=item}label:{ReaderPill(title:item,selected:checkFilter==item)}.buttonStyle(.plain)
                                    .accessibilityAddTraits(checkFilter==item ? .isSelected:[])
                            }
                        }
                    }
                }
                DisclosureGroup("分组、状态与排序",isExpanded:$advancedFilters){
                Picker("分组",selection:$group) {
                    Text("全部分组").tag(SourceGroupFilter.all)
                    Text("未分组").tag(SourceGroupFilter.ungrouped)
                    ForEach(SourceQuery.groups(in:records,kind:kind),id:\.self) { Text($0).tag(SourceGroupFilter.named($0)) }
                }
                Picker("状态",selection:$enabled) {
                    Text("全部").tag(SourceEnabledFilter.all)
                    Text("已启用").tag(SourceEnabledFilter.enabled)
                    Text("已停用").tag(SourceEnabledFilter.disabled)
                }
                if kind == .book {
                    Toggle("仅独立 JS 书源",isOn:$onlyScript)
                    Picker("检测结果",selection:$checkFilter){
                        ForEach(["全部","未检测","抓取异常","详情/目录异常","正文异常","正文通过","搜索通过","目录通过","搜索为空","无可读章节"],id:\.self){Text($0).tag($0)}
                    }
                }
                Picker("排序",selection:$sort) {
                    Text("导入顺序").tag(SourceSort.original)
                    Text("名称").tag(SourceSort.name)
                    Text("优先级").tag(SourceSort.priority)
                }
                }
            }
    }
    @ViewBuilder private var batchSection:some View {
                Section {
                    Text("已选择 \(selection.count) 条 · 当前筛选 \(visible.count) 条").font(.caption).foregroundStyle(.secondary)
                    Menu("批量操作（\(selection.count)）") {
                        Button("启用"){patch(SourceMetadataPatch(enabled:true))}
                        Button("停用"){patch(SourceMetadataPatch(enabled:false))}
                        if kind == .book {
                            Button("启用发现"){patch(SourceMetadataPatch(discoveryEnabled:true))}
                            Button("停用发现"){patch(SourceMetadataPatch(discoveryEnabled:false))}
                        }
                        Button("添加分组"){groupAdd=true;groupText="";groupDialog=true}
                        Button("导出"){exportConfirmation=true}
                        Button("删除",role:.destructive){deleteConfirmation=true}
                    }.disabled(selection.isEmpty || busy)
                }
    }
    private var selectionBar:some View{
        HStack(spacing:8){
            Button{
                let ids=Set(visible.map(\.id));selecting=true
                if ids.isSubset(of:selection){selection.subtract(ids)}else{selection.formUnion(ids)}
            }label:{
                HStack(spacing:8){Image(systemName:!visible.isEmpty && Set(visible.map(\.id)).isSubset(of:selection) ? "checkmark.square.fill":"square").font(.system(size:20)).foregroundStyle(.secondary);Text("全选（\(selection.count)/\(visible.count)）").foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.65)}
            }
            Spacer(minLength:4)
            Button("反选"){let ids=Set(visible.map(\.id));selection.formSymmetricDifference(ids);selecting=true}.buttonStyle(.bordered).disabled(visible.isEmpty)
            Button("删除",role:.destructive){deleteConfirmation=true}.buttonStyle(.bordered).disabled(selection.isEmpty)
            Menu{
                Button("启用选中"){patch(SourceMetadataPatch(enabled:true))}
                Button("禁用选中"){patch(SourceMetadataPatch(enabled:false))}
                Button("添加分组"){groupAdd=true;groupText="";groupDialog=true}
                Button("移除分组"){groupAdd=false;groupText="";groupDialog=true}
                if kind == .book{
                    Button("启用发现"){patch(SourceMetadataPatch(discoveryEnabled:true))}
                    Button("禁用发现"){patch(SourceMetadataPatch(discoveryEnabled:false))}
                }
                Button("选中置顶"){moveSelection(top:true)}
                Button("选中置底"){moveSelection(top:false)}
                Button("导出选中"){exportConfirmation=true}
                Button("分享选中书源"){shareSelected()}
                if let transport{NavigationLink("检测选中书源"){SourceCheckView(records:visible.filter{selection.contains($0.id)},transport:transport)}}
                Button("选择选中区间"){
                    let ids=visible.map(\.id),indices=ids.indices.filter{selection.contains(ids[$0])}
                    if let first=indices.first,let last=indices.last{selection.formUnion(ids[first...last])}
                }
            }label:{Image(systemName:"ellipsis")}.disabled(selection.isEmpty)
            Button{selecting=false;selection.removeAll()}label:{Image(systemName:"xmark.circle")}.accessibilityLabel("结束批量选择")
        }.buttonStyle(.borderless).font(.subheadline)
            .padding(.horizontal,16).frame(minHeight:52)
            .background(chrome.background).disabled(busy)
    }
    @ViewBuilder private var groupedSections:some View {
            if visible.isEmpty{
                Section{Text("没有符合条件的来源").foregroundStyle(.secondary)}
            }
            ForEach(displayGroups){bucket in
                Section{
                    if !collapsed.contains(bucket.id){
                        ForEach(bucket.records){source in sourceRow(source)}
                    }
                }header:{
                    Button{
                        if collapsed.contains(bucket.id){collapsed.remove(bucket.id)}else{collapsed.insert(bucket.id)}
                    }label:{
                        HStack{Image(systemName:collapsed.contains(bucket.id) ? "chevron.right":"chevron.down");Text(bucket.title);Text("\(bucket.records.count)").foregroundStyle(.secondary);Spacer()}
                    }.buttonStyle(.plain)
                }
            }
    }

    private var navigationContent:some View {
        sourceList
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(kind == .book ? "书源":"订阅源")
        .readerThemedNavigation()
        // Batch operations must never silently affect hidden filter results.
        .onChange(of:visible.map(\.id)){_,ids in selection.formIntersection(Set(ids))}
        .navigationDestination(isPresented:$showHelp){CompatibilityView().readerThemedNavigation()}
        .navigationDestination(isPresented:$showCompatibility){SourceCompatibilityView(sources:kindRecords).readerThemedNavigation()}
        .overlay{
            if mainPopup{
                ReaderOriginalPopup(count:kind == .book ? 12:10,close:{mainPopup=false}){
                    Button{mainPopup=false;structuredEditor=EditorTarget(original:nil)}label:{ReaderPopupRow(title:kind == .book ? "新建书源":"新建订阅源",icon:"plus")}.buttonStyle(.plain)
                    Button{mainPopup=false;importing=true}label:{ReaderPopupRow(title:"本地导入",icon:"square.and.arrow.down")}.buttonStyle(.plain).accessibilityIdentifier("source.menu.localImport")
                    Button{mainPopup=false;networkImport=true}label:{ReaderPopupRow(title:"网络导入",icon:"square.and.arrow.down")}.buttonStyle(.plain)
                    Button{mainPopup=false;qrImport=true}label:{ReaderPopupRow(title:"二维码导入",icon:"qrcode")}.buttonStyle(.plain)
                    Button{domainGrouping.toggle();mainPopup=false}label:{ReaderPopupRow(title:"按域名分组显示",checked:domainGrouping)}.buttonStyle(.plain)
                    Button{mainPopup=false;showHelp=true}label:{ReaderPopupRow(title:"帮助",icon:"questionmark.circle")}.buttonStyle(.plain)
                    Button{mainPopup=false;textImport=true}label:{ReaderPopupRow(title:"粘贴导入")}.buttonStyle(.plain)
                    Button{mainPopup=false;passphraseImport=true}label:{ReaderPopupRow(title:"分享口令")}.buttonStyle(.plain)
                    Button{mainPopup=false;selecting.toggle();selection.removeAll()}label:{ReaderPopupRow(title:selecting ? "退出选择":"批量选择")}.buttonStyle(.plain)
                    Button{mainPopup=false;exportConfirmation=true}label:{ReaderPopupRow(title:"导出")}.buttonStyle(.plain).disabled(targets.isEmpty)
                    if kind == .book{
                        Button{mainPopup=false;scriptImport=true}label:{ReaderPopupRow(title:"导入独立脚本")}.buttonStyle(.plain)
                        Button{mainPopup=false;showCompatibility=true}label:{ReaderPopupRow(title:"书源兼容性检查")}.buttonStyle(.plain)
                    }
                }
            }else if sortPopup{
                ReaderOriginalPopup(count:8,close:{sortPopup=false}){
                    Button{descending.toggle();sortPopup=false}label:{ReaderPopupRow(title:"倒序",checked:descending)}.buttonStyle(.plain)
                    Button{sort = .priority;domainSort="manual";sortPopup=false}label:{ReaderPopupRow(title:"手动排序")}.buttonStyle(.plain)
                    Button{sort = .priority;domainSort="weight";sortPopup=false}label:{ReaderPopupRow(title:"智能排序")}.buttonStyle(.plain)
                    Button{sort = .name;domainSort="manual";sortPopup=false}label:{ReaderPopupRow(title:"名称排序")}.buttonStyle(.plain)
                    Button{domainSort="url";sortPopup=false}label:{ReaderPopupRow(title:"地址排序")}.buttonStyle(.plain)
                    Button{domainSort="time";sortPopup=false}label:{ReaderPopupRow(title:"更新时间排序")}.buttonStyle(.plain)
                    Button{domainSort="response";sortPopup=false}label:{ReaderPopupRow(title:"响应时间排序")}.buttonStyle(.plain)
                    Button{domainSort="enabled";sortPopup=false}label:{ReaderPopupRow(title:"是否启用")}.buttonStyle(.plain)
                }
            }else if groupPopup{
                ReaderOriginalPopup(count:(kind == .book ? 8:6)+sourceGroupNames.count,close:{groupPopup=false}){
                    Button{selectGroup();groupPopup=false}label:{ReaderPopupRow(title:"全部",centered:true)}.buttonStyle(.plain)
                    Button{groupPopup=false;manageGroups=true}label:{ReaderPopupRow(title:"分组管理")}.buttonStyle(.plain)
                    Button{selectGroup(enabled:.enabled);groupPopup=false}label:{ReaderPopupRow(title:"已启用")}.buttonStyle(.plain)
                    Button{selectGroup(enabled:.disabled);groupPopup=false}label:{ReaderPopupRow(title:"未启用")}.buttonStyle(.plain)
                    Button{selectGroup(login:true);groupPopup=false}label:{ReaderPopupRow(title:"需要登录")}.buttonStyle(.plain)
                    Button{selectGroup(.ungrouped);groupPopup=false}label:{ReaderPopupRow(title:"未分组")}.buttonStyle(.plain)
                    if kind == .book{
                        Button{selectGroup(discovery:1);groupPopup=false}label:{ReaderPopupRow(title:"启用发现")}.buttonStyle(.plain)
                        Button{selectGroup(discovery:2);groupPopup=false}label:{ReaderPopupRow(title:"未启用发现")}.buttonStyle(.plain)
                    }
                    ForEach(sourceGroupNames,id:\.self){name in Button{selectGroup(.named(name));groupPopup=false}label:{ReaderPopupRow(title:name)}.buttonStyle(.plain)}
                }
            }
        }
        .toolbar {
            ToolbarItem(placement:.principal){
                ReaderHeaderSearch(placeholder:kind == .book ? "搜索书源":"搜索订阅源",text:$keyword)
            }
            ToolbarItem(placement:.topBarTrailing){
                Button{mainPopup=false;groupPopup=false;sortPopup.toggle()}label:{ReaderHeaderIcon(name:"arrow.up.arrow.down")}.tint(chrome.headerInk).accessibilityLabel("排序")
            }
            ToolbarItem(placement:.topBarTrailing){
                Button{mainPopup=false;sortPopup=false;groupPopup.toggle()}label:{ReaderHeaderIcon(name:"rectangle.3.group")}.tint(chrome.headerInk).accessibilityLabel("分组")
            }
            ToolbarItem(placement:.topBarTrailing){
                Button{groupPopup=false;sortPopup=false;mainPopup.toggle()}label:{ReaderHeaderIcon(name:"ellipsis").rotationEffect(.degrees(90))}.tint(chrome.headerInk).accessibilityLabel("更多")
            }
        }.disabled(busy)
        .onDisappear{mainPopup=false;groupPopup=false;sortPopup=false}
        .overlay{if busy{ProgressView("处理中…").padding(20).background(.regularMaterial,in:RoundedRectangle(cornerRadius:8))}}
    }
    private var editorPresentation:some View {
        navigationContent
        .sheet(item:$structuredEditor){target in SourceFieldEditor(kind:kind,original:target.original,repository:repository){records=$0}}
        .sheet(item:$editor) { target in
            SourceJSONEditor(kind:kind,original:target.original,repository:repository){records=$0}
        }
    }
    private var importPresentation:some View {
        editorPresentation
        .sheet(isPresented:$textImport,onDismiss:finishSheetImport) { SourceTextImportView(repository:repository){result in receiveSheetImport(result)} }
        .sheet(isPresented:$scriptImport,onDismiss:finishSheetImport) { MainSourceImportView(repository:repository){result in receiveSheetImport(result)} }
        .sheet(isPresented:$qrImport,onDismiss:finishSheetImport) { SourceQRImportView(repository:repository,originalKind:kind){result in receiveSheetImport(result)} }
        .sheet(isPresented:$networkImport,onDismiss:finishSheetImport) { NetworkSourceImportView(repository:repository,originalKind:kind){result in receiveSheetImport(result)} }
        .sheet(isPresented:$passphraseImport,onDismiss:finishSheetImport){SourcePassphraseView(repository:repository,kind:kind){result in receiveSheetImport(result)}}
        .sheet(isPresented:$manageGroups){OriginalSourceGroupManager(kind:kind,records:$records,repository:repository)}
        .sheet(isPresented:$sharing,onDismiss:{if let shareURL{try? FileManager.default.removeItem(at:shareURL.deletingLastPathComponent())};shareURL=nil}){if let shareURL{NavigationStack{ShareLink(item:shareURL).padding().navigationTitle("分享选中书源").readerThemedNavigation()}}}
    }
    private var filePresentation:some View {
        importPresentation
        .sourceLocalImporter(isPresented:$importing,repository:repository,preferredKind:kind,onSave:applyImport)
        .fileExporter(isPresented:$exporting,document:exportFile,contentType:.json,defaultFilename:kind == .book ? "book-sources" : "rss-sources") { result in
            if case .failure=result { status="导出失败" }
        }
    }
    private var confirmationPresentation:some View {
        filePresentation
        .confirmationDialog("删除所选来源？",isPresented:$deleteConfirmation,titleVisibility:.visible) {
            Button("删除 \(selection.count) 条",role:.destructive){
                let ids=selection
                perform {
                    for id in ids{try loginRegistry.authorizationStore.revoke(sourceKey:id)}
                    records=try await repository.delete(ids:ids);selection.removeAll()
                }
            }
        } message:{Text(kind == .rss ? "删除订阅源将同时永久删除该源已保存的文章、已读记录与收藏，保留 Keychain 登录会话。":"删除定义及脚本变量，不删除书架书籍或 Keychain 登录会话。需要清除登录时，请先在来源详情中退出本地会话。")}
        .alert(groupAdd ? "添加分组":"移除分组",isPresented:$groupDialog) {
            TextField("多个分组用逗号隔开",text:$groupText)
            Button("确定"){let ids=selection,value=groupText,change:SourceGroupChange=groupAdd ? .add:.remove;perform{records=try await repository.changeGroups(ids:ids,groups:value,change:change)}}
            Button("取消",role:.cancel){}
        } message:{Text("多个分组用逗号隔开。")}
        .confirmationDialog("导出完整原始 JSON？",isPresented:$exportConfirmation,titleVisibility:.visible) {
            Button("导出") {
                let ids=targets
                perform { exportFile=SourceJSONFile(data:try await repository.export(ids:ids));exporting=true }
            }
        } message:{Text("源定义可能含自定义请求头、令牌或脚本。请勿公开分享敏感文件。不会导出单独存储的 Keychain Cookie 或脚本变量。")}
    }
    private var statusPresentation:some View {
        confirmationPresentation
        .alert("来源管理",isPresented:Binding(get:{status != nil},set:{if !$0{status=nil}})) {
            Button("确定"){status=nil}
        } message:{Text(status ?? "")}
    }
    @ViewBuilder private func sourceRow(_ source:SourceDocument)->some View{
        HStack(spacing:8){
            Button{
                selecting=true
                if selection.contains(source.id){selection.remove(source.id)}else{selection.insert(source.id)}
            }label:{
                Image(systemName:selection.contains(source.id) ? "checkmark.square.fill":"square").font(.system(size:21)).foregroundStyle(selection.contains(source.id) ? Color.accentColor:.secondary)
            }.buttonStyle(.borderless).accessibilityLabel("选择 "+source.name)
            Text(source.name+(source.groups.isEmpty ? "":" ("+source.groups.joined(separator:",")+")")).font(.system(size:15*chrome.fontScale)).foregroundStyle(.primary).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                .contentShape(Rectangle()).onTapGesture{selecting=true;if selection.contains(source.id){selection.remove(source.id)}else{selection.insert(source.id)}}
            ReaderOriginalSwitch(label:"启用 "+source.name,isOn:Binding(get:{source.enabled},set:{value in perform{
                if !value{try loginRegistry.authorizationStore.revoke(sourceKey:source.id)}
                records=try await repository.patch(ids:[source.id],patch:SourceMetadataPatch(enabled:value))
            }}))
                .fixedSize()
            Button{structuredEditor=EditorTarget(original:source)}label:{Image("ic_edit").renderingMode(.template).resizable().scaledToFit().frame(width:20,height:20).foregroundStyle(.primary).frame(width:30,height:36)}.buttonStyle(.borderless).accessibilityLabel("编辑")
            Menu{
                NavigationLink("详情"){SourceDetailView(sourceID:source.id,records:$records,repository:repository,loginRegistry:loginRegistry,transport:transport)}
                if kind == .book{Button(source.discoveryEnabled ? "禁用发现":"启用发现"){perform{records=try await repository.patch(ids:[source.id],patch:SourceMetadataPatch(discoveryEnabled:!source.discoveryEnabled))}}}
                Button("编辑 JSON"){editor=EditorTarget(original:source)}
                if let transport,source.kind == .book{NavigationLink("搜索"){BookSearchView(records:[source],repository:repository,transport:transport,initialSourceID:source.id)};NavigationLink("检测"){SourceCheckView(records:[source],transport:transport,initialSourceID:source.id)}}
                Button("删除",role:.destructive){selecting=true;selection=[source.id];deleteConfirmation=true}
            }label:{
                Image(systemName:"ellipsis").rotationEffect(.degrees(90)).foregroundStyle(.primary).frame(width:28,height:36)
                    .overlay(alignment:.topTrailing){if source.discoveryEnabled && !(source.fields["exploreUrl"]?.string ?? "").isEmpty{Circle().fill(.green).frame(width:8,height:8)}}
            }.accessibilityLabel("更多")
        }.frame(minHeight:62).listRowInsets(EdgeInsets(top:2,leading:16,bottom:2,trailing:10)).listRowBackground(Color.clear)
    }
    private func sourceLabel(_ source:SourceDocument)->some View {
        VStack(alignment:.leading,spacing:4) {
            HStack { Text(source.name).font(.body); Spacer(); Label(source.enabled ? "启用":"停用",systemImage:source.enabled ? "checkmark.circle.fill":"minus.circle").font(.caption).foregroundStyle(source.enabled ? Color.accentColor : Color.secondary) }
            HStack(spacing:6){
                if source.kind == .book{
                    Text(MainSourceEngine.isMain(source) ? "JS":"规则").font(.caption2).padding(.horizontal,5).padding(.vertical,2).background(Color.accentColor.opacity(0.12),in:RoundedRectangle(cornerRadius:4))
                    if source.discoveryEnabled && !(source.fields["exploreUrl"]?.string ?? "").isEmpty{Image(systemName:"safari").font(.caption2).accessibilityLabel("支持发现")}
                }
                Text(source.groups.isEmpty ? "未分组" : source.groups.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
            }
            Text(source.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            if let entry=checkHistory.result(source){Text(SourceCheckHistory.label(entry)+" · "+entry.date.formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundStyle(.secondary)}
        }
    }
    private func moveSelection(top:Bool){
        let ids=selection
        perform{records=try await repository.moveSources(ids:ids,toTop:top);sort = .priority;domainSort="manual";descending=false}
    }
    private func shareSelected(){
        let ids=selection
        perform{
            let data=try await repository.export(ids:ids)
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let url=folder.appendingPathComponent("shareBookSource.json")
            do{try data.write(to:url,options:.atomic)}catch{try? FileManager.default.removeItem(at:folder);throw error}
            shareURL=url;sharing=true
        }
    }
    private func patch(_ value:SourceMetadataPatch) {
        let ids=selection
        perform{
            if value.enabled == false{for id in ids{try loginRegistry.authorizationStore.revoke(sourceKey:id)}}
            records=try await repository.patch(ids:ids,patch:value)
        }
    }
    private func perform(_ action:@escaping @MainActor () async throws->Void) {
        guard !busy else{return};busy=true
        Task { @MainActor in
            defer{busy=false}
            do {try await action()} catch {status="操作失败：\(error.localizedDescription)"}
        }
    }
    private func receiveSheetImport(_ result:ManagedImportResult){
        records=result.records;pendingSheetImport=result
    }
    private func finishSheetImport(){
        if let result=pendingSheetImport{pendingSheetImport=nil;applyImport(result)}
    }
    private func applyImport(_ result:ManagedImportResult) {
        records=result.records
        keyword="";selectGroup();onlyScript=false;selection=[];selecting=false
        status="新增 \(result.inserted)，更新 \(result.replaced)，跳过 \(result.skipped)，文件内重复 \(result.duplicates)。当前共 \(result.records.filter{$0.kind == .book}.count) 条书源、\(result.records.filter{$0.kind == .rss}.count) 条订阅源；尚未验证在线可用性。"
    }
    private struct EditorTarget:Identifiable { let id=UUID();let original:SourceDocument? }
}

@MainActor private struct SourceDetailView:View {
    let sourceID:String
    @Binding var records:[SourceDocument]
    let repository:SourceRepository
    let loginRegistry:LoginRegistry
    var transport:AnonymousSearchTransport?=nil
    @State private var editing=false
    @State private var fieldEditing=false
    @State private var busy=false
    @State private var error:String?
    @State private var name=""
    @State private var groups=""
    @State private var priority=0
    var body:some View {
        Group {
            if let source=records.first(where:{$0.id==sourceID}) {
                Form {
                    Section("基本信息") {
                        TextField("名称",text:$name)
                        TextField("分组",text:$groups)
                        TextField("优先级（越小越靠前）",value:$priority,format:.number).keyboardType(.numbersAndPunctuation)
                        Text(source.url).font(.caption).textSelection(.enabled)
                        Button("保存基本信息"){patch(SourceMetadataPatch(name:name,groups:groups,priority:priority))}
                    }
                    Section("启用设置") {
                        Toggle("启用来源",isOn:Binding(get:{source.enabled},set:{patch(SourceMetadataPatch(enabled:$0))}))
                        if source.kind == .book { Toggle("启用发现",isOn:Binding(get:{source.discoveryEnabled},set:{patch(SourceMetadataPatch(discoveryEnabled:$0))})) }
                    }
                    if source.kind == .book,source.enabled,let transport{
                        Section("搜索与检测"){
                            if let type=source.bookType,type != .file{NavigationLink("搜索此书源"){BookSearchView(records:[source],repository:repository,transport:transport,initialSourceID:source.id)}}
                            if source.bookType == .text{NavigationLink("检测此书源"){SourceCheckView(records:[source],transport:transport,initialSourceID:source.id)}}
                            NavigationLink("离线规则调试"){RuleDebugView()}
                        }
                    }
                    Section("高级") {
                        Button("分组字段编辑"){fieldEditing=true}
                        Button("编辑完整 JSON"){editing=true}
                        if !(source.fields["loginUi"]?.string ?? "").isEmpty { NavigationLink("登录表单兼容预览"){SourceLoginFormView(source:source)} }
                        if source.enabled,LoginFormContract.supportsScriptLogin(source),let policy=try? LoginPolicy.session(for:source){NavigationLink("脚本登录（同源 Cookie）"){ScriptLoginView(source:source,policy:policy,registry:loginRegistry)}}
                        if let policy=try? LoginPolicy(source:source) { NavigationLink("手动登录 / 清除本地会话"){WebLoginView(policy:policy,registry:loginRegistry)} }
                        if source.enabled,let policy=try? LoginPolicy.session(for:source){NavigationLink("手动认证令牌"){ManualSourceCredentialView(policy:policy,registry:loginRegistry)}}
                        Button("撤销当前联网授权",role:.destructive){
                            do{try loginRegistry.authorizationStore.revoke(sourceKey:sourceID)}
                            catch{self.error="授权撤销失败"}
                        }
                        Text("启用仅表示本地管理状态，不会自动访问网站或执行脚本。").font(.footnote)
                    }
                }.disabled(busy)
                .task(id:source.id){ name=source.name;groups=source.groups.joined(separator:",");priority=source.priority }
                .onChange(of:source){_,updated in name=updated.name;groups=updated.groups.joined(separator:",");priority=updated.priority}
                .sheet(isPresented:$fieldEditing){SourceFieldEditor(kind:source.kind,original:source,repository:repository){records=$0}}
                .sheet(isPresented:$editing){SourceJSONEditor(kind:source.kind,original:source,repository:repository){records=$0}}
            } else {ContentUnavailableView("来源已删除",systemImage:"trash")}
        }.navigationTitle("来源详情").readerThemedNavigation()
        .alert("保存失败",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
    }
    private func patch(_ value:SourceMetadataPatch) {
        guard !busy else{return};busy=true
        Task { @MainActor in
            defer{busy=false}
            do{
                if value.enabled == false{try loginRegistry.authorizationStore.revoke(sourceKey:sourceID)}
                records=try await repository.patch(ids:[sourceID],patch:value)
            }catch{self.error=error.localizedDescription}
        }
    }
}

@MainActor private struct SourceJSONEditor:View {
    let kind:SourceKind
    let original:SourceDocument?
    let repository:SourceRepository
    let onSave:([SourceDocument])->Void
    @Environment(\.dismiss) private var dismiss
    @State private var raw=""
    @State private var busy=false
    @State private var error:String?
    var body:some View {
        NavigationStack {
            Form {
                Section("原始 JSON（保留全部字段）"){
                    TextEditor(text:$raw).font(.system(.body,design:.monospaced)).frame(minHeight:250).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Text("只验证 JSON 和来源标识，不执行任何规则。已有来源的地址不能直接修改。").font(.caption)
                }
            }.navigationTitle(original == nil ? "新建来源":"编辑 JSON").readerThemedNavigation().toolbar{
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(busy)}
                ToolbarItem(placement:.confirmationAction){Button("保存"){save()}.disabled(busy)}
            }.task{
                if let original {do{raw=try original.editableJSON()}catch{self.error="无法读取源定义"}}
                else{raw=kind == .book ? "{\n  \"bookSourceUrl\": \"\",\n  \"bookSourceName\": \"\",\n  \"enabled\": false\n}" : "{\n  \"sourceUrl\": \"\",\n  \"sourceName\": \"\",\n  \"enabled\": false\n}"}
            }
            .alert("保存失败",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        }.interactiveDismissDisabled(busy)
    }
    private func save(){
        let text=raw;busy=true
        Task { @MainActor in
            defer{busy=false}
            do{
                let targetKind=kind, expectedID=original?.id
                let doc=try await Task.detached{try SourceDocument.parseSingle(text,kind:targetKind,expectedID:expectedID)}.value
                onSave(try await repository.save(doc,expected:original));dismiss()
            }catch{self.error=error.localizedDescription}
        }
    }
}

@MainActor private struct SourceTextImportView:View {
    let repository:SourceRepository
    let onSave:(ManagedImportResult)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var text=""
    @State private var preview:ImportPreviewTarget?
    @State private var completed:ManagedImportResult?
    @State private var busy=false
    @State private var error:String?
    var body:some View{
        NavigationStack{
            Form{
                Section("粘贴单个对象或 JSON 数组"){TextEditor(text:$text).frame(minHeight:220).autocorrectionDisabled().textInputAutocapitalization(.never)}
                Text("预览后选择新增、更新或已有来源。支持同时导入书源和订阅源；不会自动执行脚本。").font(.caption)
            }.navigationTitle("粘贴导入").readerThemedNavigation().toolbar{
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(busy)}
                ToolbarItem(placement:.confirmationAction){Button("预览"){
                    busy=true
                    Task { @MainActor in
                        defer{busy=false}
                        do{
                            let bytes=Data(text.utf8)
                            let payload=try await Task.detached{try SourceImportPayload.decode(bytes)}.value
                            guard case .documents(let docs)=payload else{throw SourceEditError.invalid}
                            preview=ImportPreviewTarget(preview:try await repository.previewSourceDocuments(docs,kind:nil))
                        }catch{self.error=error.localizedDescription}
                    }
                }.disabled(busy || text.isEmpty)}
            }.sheet(item:$preview,onDismiss:{
                if let result=completed{completed=nil;onSave(result);dismiss()}
            }){target in OriginalSourceImportView(preview:target.preview,repository:repository){completed=$0}}
            .alert("导入失败",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        }.interactiveDismissDisabled(busy)
    }
}

@MainActor private struct OriginalSourceGroupManager:View{
    let kind:SourceKind
    @Binding var records:[SourceDocument]
    let repository:SourceRepository
    @Environment(\.dismiss) private var dismiss
    @State private var selected:String?
    @State private var rename=false
    @State private var remove=false
    @State private var name=""
    @State private var busy=false
    @State private var error:String?
    var body:some View{
        NavigationStack{
            List(SourceQuery.groups(in:records,kind:kind),id:\.self){group in
                HStack{
                    Text(group);Spacer()
                    Text("\(records.filter{$0.kind==kind && $0.groups.contains(group)}.count)").foregroundStyle(.secondary)
                    Menu{
                        Button("重命名"){selected=group;name=group;rename=true}
                        Button("删除",role:.destructive){selected=group;remove=true}
                    }label:{Image(systemName:"ellipsis")}
                }
            }.listStyle(.plain).navigationTitle("分组管理").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("关闭"){dismiss()}}}
                .alert("重命名分组",isPresented:$rename){TextField("分组名称",text:$name);Button("确定"){if !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{apply(.rename(name))}};Button("取消",role:.cancel){}}
                .confirmationDialog("删除分组？",isPresented:$remove,titleVisibility:.visible){Button("删除",role:.destructive){apply(.remove)};Button("取消",role:.cancel){}}message:{Text("仅移除分组，不删除书源。")}
                .alert("操作失败",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
                .disabled(busy)
        }.interactiveDismissDisabled(busy)
    }
    private func apply(_ change:SourceGroupChange){
        guard let selected else{return}
        let ids=Set(records.filter{$0.kind==kind && $0.groups.contains(selected)}.map(\.id))
        busy=true
        Task{@MainActor in
            defer{busy=false}
            do{records=try await repository.changeGroups(ids:ids,groups:selected,change:change)}
            catch{self.error=error.localizedDescription}
        }
    }
}
