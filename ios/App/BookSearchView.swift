// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SourceCore
import NetworkCore
import BookSearchCore
import WebLoginCore
import StorageCore
import SigmaCore

@MainActor struct BookSearchView:View {
    let records:[SourceDocument]
    @State private var managedRecords:[SourceDocument]?
    @State private var showSourceManager=false
    private var effectiveRecords:[SourceDocument]{managedRecords ?? records}
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    var rootNavigation=false
    var switchFrom:LibraryRecord?=nil
    var initialSourceID:String?=nil
    var onSwitched:((LibraryRecord,[ChapterRecord],SourceDocument,SearchPermission)->Void)?=nil
    @State private var initialized=false
    @State private var mediaType:BookSourceType = .text
    @State private var sort:SearchResultSort = .relevance
    @State private var executedQuery=""
    @State private var query=""
    @AppStorage("reader.ccssne.searchHistory") private var historyData=Data()
    @State private var scopeSheet=false
    @State private var advancedSheet=false
    @State private var scopeMode=0
    @State private var draftGroups=Set<String>()
    @State private var draftSource:String?
    @State private var sourceFilter=""
    @State private var showLog=false
    private var history:[String]{(try? JSONDecoder().decode([String].self,from:historyData)) ?? []}
    private func remember(_ key:String){let value=key.trimmingCharacters(in:.whitespacesAndNewlines);if !value.isEmpty{historyData=(try? JSONEncoder().encode(Array(([value]+history.filter{$0 != value}).prefix(100)))) ?? Data()}}
    @State private var scope:BookSearchScope = .all
    @State private var stopped=false
    @State private var allowPOST=true
    @State private var allowScript=true
    @State private var allowLogin=false
    @State private var allowScriptNetwork=true
    @State private var persistVariables=false
    @State private var exact=false
    @State private var work:Task<Void,Never>?
    @State private var requestID=UUID()
    @State private var showSort=false
    @State private var showTypes=false
    @State private var hits:[SearchHit]=[]
    @State private var searchPermissions:[String:SearchPermission]=[:]
    @State private var pageActive=false
    @State private var stopCoverLoading=false
    @State private var editionGroup:SearchGroup?
    @State private var outcomes:[SearchOutcome]=[]
    @State private var total=0
    @State private var status=""
    @StateObject private var covers=ReaderResultCoverCache()
    @Environment(\.readerChrome) private var chrome
    private var primaryHits:[SearchHit]{groups.map(\.primary)}
    private var groups:[SearchGroup] {
        let candidates=hits.filter{hit in
            guard let old=switchFrom else{return true}
            return hit.bookURL.absoluteString != old.id && effectiveRecords.first(where:{$0.id==hit.sourceID})?.url != old.origin && (SourceSwitch.matchesBook(title:old.title,author:old.author,otherTitle:hit.name,otherAuthor:hit.author)
                || SourceSwitch.requiresAuthorConfirmation(title:old.title,author:old.author,otherTitle:hit.name,otherAuthor:hit.author))
        }
        let filtered=exact ? candidates.filter{$0.name.trimmingCharacters(in:.whitespacesAndNewlines).localizedCaseInsensitiveCompare(executedQuery.trimmingCharacters(in:.whitespacesAndNewlines)) == .orderedSame || $0.author.trimmingCharacters(in:.whitespacesAndNewlines).localizedCaseInsensitiveCompare(executedQuery.trimmingCharacters(in:.whitespacesAndNewlines)) == .orderedSame} : candidates
        return SearchGrouping.groups(filtered,keyword:executedQuery,sort:sort,priorities:Dictionary(uniqueKeysWithValues:effectiveRecords.map{($0.id,$0.priority)}))
    }
    private var activeMediaType:BookSourceType{initialSourceID.flatMap{id in effectiveRecords.first(where:{$0.id==id})?.bookType} ?? mediaType}
    private var eligible:[SourceDocument] {
        effectiveRecords.filter{ source in source.kind == .book && source.enabled && source.bookType == activeMediaType && URL(string:source.url).flatMap{HTTPSOrigin($0)} != nil && (switchFrom == nil || source.url != switchFrom?.origin) }
    }
    private var chosen:[SourceDocument] { eligible.filter{scope.includes($0)} }
    private var failedEligibleIDs:Set<String>{Set(outcomes.filter{$0.error != nil}.map(\.sourceID)).intersection(Set(eligible.map(\.id)))}
    var body:some View {
        List {
            if eligible.isEmpty && work==nil{
                Section{ContentUnavailableView("暂无可搜索书源",systemImage:"books.vertical",description:Text("请在设置 → 书源管理中导入并启用书源。"))}
            }
            if hits.isEmpty && work==nil && executedQuery.isEmpty && switchFrom==nil{
                Section{HStack{Text("搜索历史");Spacer();Button("清空"){historyData=Data()}.disabled(history.isEmpty)};ForEach(history,id:\.self){term in Button{query=term;if canStart{start()}else{openScope()}}label:{Label(term,systemImage:"clock")}}}
            }
            if !executedQuery.isEmpty{Section{
                if groups.isEmpty{
                    if work != nil { Text("正在搜索…").foregroundStyle(.secondary) }
                    else if !hits.isEmpty {
                        Text(switchFrom == nil ? "请调整精确搜索或筛选条件" : "未找到书名和作者相符的其他版本，请调整搜索范围。")
                    } else if stopped {
                        Text("可以重新搜索，或换个关键词。")
                    } else if !outcomes.isEmpty, outcomes.allSatisfy({ $0.error != nil }) {
                        Text("所选书源均未能完成搜索")
                        if let reason = outcomes.first?.error { Text(reason).font(.caption).foregroundStyle(.secondary) }
                    } else if outcomes.count == total {
                        Text("没有找到相关书籍，请换个关键词或扩大搜索范围。")
                    }
                }
                ForEach(groups){group in
                    NavigationLink {
                        if switchFrom==nil{
                            ReaderSearchEditionDestination(group:group,records:effectiveRecords,permissions:searchPermissions,transport:transport,repository:repository)
                        }else if group.editions.count==1,let hit=group.editions.first,let source=effectiveRecords.first(where:{$0.id==hit.sourceID && $0.enabled}){
                            BookDetailView(hit:hit,source:source,transport:transport,repository:repository,switchFrom:switchFrom,onSwitched:onSwitched,initialPermission:searchPermissions[source.id])
                        }else{List(group.editions){hit in
                            if let source=effectiveRecords.first(where:{$0.id==hit.sourceID && $0.enabled}) {
                                NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository,switchFrom:switchFrom,onSwitched:onSwitched,initialPermission:searchPermissions[source.id])}label:{
                                    VStack(alignment:.leading){Text(hit.sourceName);Text(hit.lastChapter).font(.caption)}
                                }
                            }else{Text("来源已停用或删除")}
                        }.navigationTitle(group.primary.name).readerThemedNavigation()}
                    }label:{
                        HStack(alignment:.top,spacing:12){
                            ReaderResultBookCover(title:group.primary.name,image:covers.image(for:group.primary,source:effectiveRecords.first{$0.id==group.primary.sourceID})).frame(width:66,height:90)
                            VStack(alignment:.leading,spacing:5){
                                Text(group.primary.name).font(.system(size:16*chrome.fontScale,weight:.medium)).foregroundStyle(.primary)
                                Text(group.primary.author).font(.caption)
                                Text(group.primary.lastChapter).font(.caption).lineLimit(1)
                                Text(group.primary.intro).font(.caption).lineLimit(2)
                                Text("来源：\(Set(group.editions.map(\.sourceID)).count)").font(.caption2)
                            }.foregroundStyle(.secondary)
                        }
                    }.contextMenu{
                        if group.editions.count>1{Button("其他书源（\(group.editions.count)）"){editionGroup=group}}
                    }
                }
            }
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationTitle("搜索")
        .readerThemedNavigation(root:rootNavigation)
        .safeAreaInset(edge:.top,spacing:0){if !executedQuery.isEmpty{searchProgress}}
        .searchable(text:Binding(get:{query},set:{value in
            // Invalidate before a submit in the same UI update sees stale work.
            if work != nil,value.trimmingCharacters(in:.whitespacesAndNewlines) != executedQuery{cancelSearch()}
            query=value
        }),placement:.navigationBarDrawer(displayMode:.always),prompt:"书名、作者")
        .onSubmit(of:.search){if canStart{start()}else if work==nil && !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{openScope()}}
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){
                if work != nil{
                    Button{cancelSearch()}label:{ProgressView(value:Double(outcomes.count),total:Double(max(1,total))).progressViewStyle(.circular).tint(chrome.headerInk)}
                        .accessibilityLabel("停止搜索")
                }else{
                    Button{if canStart{start()}else{openScope()}}label:{ReaderHeaderIcon(name:"magnifyingglass")}
                        .accessibilityLabel("搜索 \(chosen.count) 个已选书源")
                }
            }
            ToolbarItem(placement:.topBarTrailing){
                ReaderAnchoredMenu(title:"搜索选项",symbol:"ellipsis"){searchMenuItems}
            }
        }
        .sheet(item:$editionGroup){group in
            NavigationStack{
                List(group.editions){hit in
                    if let source=effectiveRecords.first(where:{$0.id==hit.sourceID && $0.enabled}){
                        NavigationLink{
                            BookDetailView(hit:hit,source:source,transport:transport,repository:repository,switchFrom:switchFrom,onSwitched:onSwitched,initialPermission:searchPermissions[source.id])
                        }label:{VStack(alignment:.leading){Text(hit.sourceName);Text(hit.lastChapter).font(.caption).foregroundStyle(.secondary)}}
                    }
                }.navigationTitle("选择书源").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("关闭"){editionGroup=nil}}}
            }
        }
        .sheet(isPresented:$showLog){NavigationStack{List{
            Section("搜索概况"){LabeledContent("已完成",value:"\(outcomes.count)/\(total)");LabeledContent("失败书源",value:"\(outcomes.filter{$0.error != nil}.count)");LabeledContent("结果数",value:"\(hits.count)")}
            if work==nil,!failedEligibleIDs.isEmpty{Button("选择失败书源以便重试"){scope = .sources(failedEligibleIDs);query=executedQuery;showLog=false}}
            Section("失败详情"){if !outcomes.contains(where:{$0.error != nil}){Text("暂无失败记录").foregroundStyle(.secondary)};ForEach(outcomes.filter{$0.error != nil},id:\.sourceID){item in Text(item.sourceName+"："+(item.error ?? ""))}}
        }.navigationTitle("搜索日志").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("关闭"){showLog=false}}}}}
        .task{
            guard !initialized else{return};initialized=true
            if let id=initialSourceID{scope = .sources([id])}
            if let old=switchFrom{query=old.title;if canStart{start()}}
        }
        .navigationDestination(isPresented:$scopeSheet){scopePicker}
        .navigationDestination(isPresented:$showSort){sortSelector}
        .navigationDestination(isPresented:$showTypes){typeSelector}
        .navigationDestination(isPresented:$advancedSheet){advancedSettings}
        .navigationDestination(isPresented:$showSourceManager){
            SourceManagerView(kind:.book,records:Binding(get:{effectiveRecords},set:{managedRecords=$0}),repository:repository,loginRegistry:LoginRegistry(vault:KeychainCookieVault(),authorizationStore:transport.authorizationStore),transport:transport)
        }
        .onChange(of:records){_,_ in managedRecords=nil}
        .onChange(of:showSourceManager){_,open in
            if !open{NotificationCenter.default.post(name:Notification.Name("ReaderSourcesChanged"),object:nil)}
        }
        .onChange(of:mediaType){_,_ in cancelSearch();scope = .all;hits=[];outcomes=[];searchPermissions=[:];total=0;status="";executedQuery="";covers.reset()}
        .onChange(of:eligible){old,current in
            let live=Dictionary(uniqueKeysWithValues:current.map{($0.id,$0)})
            let changed=Set(old.filter{live[$0.id] != $0}.map(\.id))
            guard !changed.isEmpty else{return}
            cancelSearch();hits.removeAll{changed.contains($0.sourceID)};outcomes.removeAll{changed.contains($0.sourceID)}
            searchPermissions=searchPermissions.filter{!changed.contains($0.key)};covers.reset()
            if !executedQuery.isEmpty{status="书源已更新，请重新搜索"}
        }
        .onAppear{pageActive=true;loadAvailableCovers()}
        .onChange(of:covers.busy){_,busy in if !busy{loadAvailableCovers()}}
        .onDisappear{pageActive=false;if work != nil{cancelSearch()};covers.cancel()}
    }
    @ViewBuilder private var searchMenuItems:some View{
        ReaderMenuButton(title:"结果排序",symbol:"arrow.up.arrow.down",value:sort == .title ? "书名":sort == .sourceCount ? "来源数":"相关度"){showSort=true}
        ReaderMenuButton(title:"精准搜索",symbol:"scope",selected:exact){exact.toggle()}
        ReaderMenuButton(title:"书源管理",symbol:"books.vertical"){showSourceManager=true}.disabled(work != nil)
        ReaderMenuButton(title:"分组筛选",symbol:"rectangle.3.group",value:groupSummary){openScope(mode:0)}.disabled(work != nil)
        if switchFrom==nil && initialSourceID==nil{
            ReaderMenuButton(title:"书籍类型",symbol:"text.book.closed",value:mediaType == .text ? "小说":mediaType == .image ? "漫画":mediaType == .audio ? "听书":"视频"){showTypes=true}.disabled(work != nil)
        }
        ReaderMenuButton(title:"书源范围",symbol:"list.bullet",value:scope == .all ? "全部":"\(chosen.count) 个"){openScope(mode:1)}.disabled(work != nil)
        Divider()
        ReaderMenuButton(title:"高级设置",symbol:"slider.horizontal.3"){advancedSheet=true}.disabled(work != nil)
        if !failedEligibleIDs.isEmpty{ReaderMenuButton(title:"重试失败书源",symbol:"arrow.clockwise"){scope = .sources(failedEligibleIDs);query=executedQuery;start()}.disabled(work != nil)}
    }
    private var groupSummary:String{
        if case .groups(let groups)=scope{return groups.sorted().joined(separator:"、")}
        return "不限"
    }
    private var searchProgress:some View{
        VStack(alignment:.leading,spacing:6){
            HStack{
                Label("已完成 \(outcomes.count) / \(total) 个书源",systemImage:work != nil ? "arrow.triangle.2.circlepath":stopped ? "stop.circle":failedEligibleIDs.isEmpty ? "checkmark.circle":"exclamationmark.circle").font(.subheadline.monospacedDigit())
                Spacer()
                if work != nil{Button("停止"){cancelSearch()}.accessibilityIdentifier("reader.search.stop")}
                else if !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,query.trimmingCharacters(in:.whitespacesAndNewlines) != executedQuery{
                    Button("搜索"){start()}.disabled(!canStart)
                }
                else{Button("重试"){query=executedQuery;start()}.disabled(chosen.isEmpty)}
                if outcomes.contains(where:{$0.error != nil}){Button{showLog=true}label:{Image(systemName:"exclamationmark.circle")}.accessibilityLabel("查看失败原因")}
            }
            if work != nil{
                ProgressView(value:Double(outcomes.count),total:Double(max(1,total)))
                Text("已找到 \(hits.count) 条结果 · \(outcomes.filter{$0.error != nil}.count) 个书源失败").font(.caption).foregroundStyle(.secondary)
            }
            else if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)}
        }.padding(.horizontal,16).padding(.vertical,10).background(chrome.background)
    }
    private var sortSelector:some View{
        List{
            Button{sort = .relevance;showSort=false}label:{ReaderChoiceRow(title:"相关度",symbol:"sparkle.magnifyingglass",selected:sort == .relevance)}
            Button{sort = .sourceCount;showSort=false}label:{ReaderChoiceRow(title:"来源数",symbol:"books.vertical",selected:sort == .sourceCount)}
            Button{sort = .title;showSort=false}label:{ReaderChoiceRow(title:"书名",symbol:"textformat.abc",selected:sort == .title)}
        }.buttonStyle(.plain).navigationTitle("结果排序").readerThemedNavigation()
    }
    private var typeSelector:some View{
        List{
            Button{mediaType = .text;showTypes=false}label:{ReaderChoiceRow(title:"小说",symbol:"book.closed",selected:mediaType == .text)}
            Button{mediaType = .image;showTypes=false}label:{ReaderChoiceRow(title:"漫画",symbol:"photo.on.rectangle",selected:mediaType == .image)}
            Button{mediaType = .audio;showTypes=false}label:{ReaderChoiceRow(title:"听书",symbol:"headphones",selected:mediaType == .audio)}
            Button{mediaType = .video;showTypes=false}label:{ReaderChoiceRow(title:"视频",symbol:"play.rectangle",selected:mediaType == .video)}
        }.buttonStyle(.plain).navigationTitle("书籍类型").readerThemedNavigation()
    }
    private var availableGroups:[String]{SourceQuery.groups(in:eligible,kind:.book)}
    private var filteredSources:[SourceDocument]{eligible.filter{sourceFilter.isEmpty || $0.name.localizedCaseInsensitiveContains(sourceFilter) || $0.url.localizedCaseInsensitiveContains(sourceFilter) || $0.groups.contains(where:{$0.localizedCaseInsensitiveContains(sourceFilter)})}}
    private func openScope(mode:Int?=nil){
        guard work==nil else{return}
        draftSource=nil;draftGroups=[]
        switch scope{
        case .all:break
        case .groups(let names):draftGroups=names.intersection(availableGroups)
        case .sources(let ids):draftSource=ids.count==1 ? ids.first:nil
        }
        scopeMode=mode ?? (draftSource==nil ? 0:1);sourceFilter="";scopeSheet=true
    }
    private var scopePicker:some View{
        Group{
            List{
                Section{Picker("搜索范围",selection:$scopeMode){Text("分组").tag(0);Text("书源").tag(1)}.pickerStyle(.segmented)}
                Section{Button{draftGroups=[];draftSource=nil;scope = .all;scopeSheet=false}label:{ReaderChoiceRow(title:"全部书源",symbol:"books.vertical",selected:scope == .all)}}
                if scopeMode==0{
                    Section{
                        ForEach(availableGroups,id:\.self){name in
                            Button{if draftGroups.contains(name){draftGroups.remove(name)}else{draftGroups.insert(name)}}label:{HStack{Text(name).foregroundStyle(.primary);Spacer();Image(systemName:draftGroups.contains(name) ? "checkmark.square.fill":"square")}}.buttonStyle(.plain).accessibilityAddTraits(draftGroups.contains(name) ? .isSelected:[])
                        }
                        if availableGroups.isEmpty{Text("暂无分组").foregroundStyle(.secondary)}
                    }
                }else{
                    Section{
                        ForEach(filteredSources){source in
                            Button{draftSource=source.id}label:{
                                HStack{VStack(alignment:.leading){Text(source.name).foregroundStyle(.primary);Text(source.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)};Spacer();Image(systemName:draftSource==source.id ? "checkmark.circle.fill":"circle")}
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.listStyle(.insetGrouped).navigationTitle(scopeMode==0 ? "分组筛选":"书源范围").readerThemedNavigation()
                .modifier(ReaderScopeSearch(enabled:scopeMode==1,keyword:$sourceFilter))
                .toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("取消"){scopeSheet=false}}
                    ToolbarItem(placement:.confirmationAction){Button("确定"){applyScope()}}
                }
        }
    }
    private func applyScope(){
        if scopeMode==0{scope=draftGroups.isEmpty ? .all:.groups(draftGroups)}
        else if let draftSource{scope = .sources([draftSource])}
        else{scope = .all}
        scopeSheet=false
    }
    private var advancedSettings:some View{
        Group{
            List{
                Section{
                    if switchFrom==nil && initialSourceID==nil{Picker("类型",selection:$mediaType){Text("小说").tag(BookSourceType.text);Text("漫画").tag(BookSourceType.image);Text("听书").tag(BookSourceType.audio);Text("视频").tag(BookSourceType.video)}.disabled(work != nil)}
                    Toggle("精确匹配书名或作者",isOn:$exact)
                    Toggle("允许已选来源使用 POST",isOn:$allowPOST).disabled(work != nil)
                    Toggle("允许 JS 书源规则",isOn:$allowScript).disabled(work != nil)
                    Toggle("保存书源脚本变量",isOn:$persistVariables).disabled(work != nil || !allowScript)
                    Toggle("允许 JS 规则访问同源网络",isOn:$allowScriptNetwork).disabled(work != nil || !allowScript)
                    Toggle("使用已选来源的登录会话",isOn:$allowLogin).disabled(work != nil)
                    if work != nil{Button("取消搜索",role:.cancel){cancelSearch()}}
                    else{Button("搜索"){advancedSheet=false;start()}.disabled(!canStart)}
                    DisclosureGroup("访问与权限说明"){Text("搜索会访问所选书源。登录、脚本联网和变量保存使用各来源已有授权。").font(.caption).foregroundStyle(.secondary)}
                }
            }.listStyle(.insetGrouped).navigationTitle("高级设置").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){advancedSheet=false}}}
        }
    }
    private func cancelSearch(){
        stopCoverLoading=true;requestID=UUID();work?.cancel();work=nil;covers.cancel()
        if !executedQuery.isEmpty{stopped=true;status="搜索已停止，保留已完成结果"}
    }
    private func loadAvailableCovers(){
        guard pageActive,!stopCoverLoading,!executedQuery.isEmpty else{return}
        covers.load(primaryHits,sources:effectiveRecords,repository:repository,transport:transport,permissions:searchPermissions)
    }
    private var canStart:Bool { work==nil && !chosen.isEmpty && !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && query.utf8.count<=512 }
    private func start(){
        guard canStart else{return}
        let sources=chosen,keyword=query.trimmingCharacters(in:.whitespacesAndNewlines),post=allowPOST,script=allowScript,login=allowLogin,scriptNetwork=allowScript && allowScriptNetwork
        let permissions=Dictionary(uniqueKeysWithValues:sources.compactMap{source -> (String,SearchPermission)? in
            guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{return nil}
            let authenticated=login && ((try? LoginPolicy.session(for:source)) != nil)
            let network=scriptNetwork && MainSourceEngine.needsNetwork(source) && !authenticated
            guard let lease=try? transport.authorize(sourceID:source.id,origin:origin,allowPOST:post,allowScriptNetwork:network,allowLogin:authenticated,approvedImageCDN:origin) else{return nil}
            return (source.id,SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowScript:script,allowLogin:authenticated,allowScriptNetwork:network,scriptStorage:script && persistVariables ? repository.scriptStorage:nil,authorization:lease))
        })
        searchPermissions=permissions
        remember(keyword);scopeSheet=false;stopCoverLoading=false;covers.reset()
        stopped=false;hits=[];outcomes=[];total=sources.count;executedQuery=keyword;status="正在搜索"
        var searchTransport:any BookSearchTransport=transport
        #if DEBUG && targetEnvironment(simulator)
        if let fixture=ReaderSimulatorLibrary.searchFixture{searchTransport=fixture}
        #endif
        let coordinator=SearchCoordinator(transport:searchTransport)
        let currentRequest=UUID();requestID=currentRequest
        work=Task { @MainActor in
            defer{if requestID==currentRequest{work=nil}}
            do {
                for offset in stride(from:0,to:sources.count,by:12){
                    try Task.checkCancellation()
                    let batch=Array(sources.dropFirst(offset).prefix(12))
                    try await coordinator.search(sources:batch,keyword:keyword,permissions:permissions,allowScript:script){result in
                    await MainActor.run {
                        guard requestID==currentRequest,!Task.isCancelled,eligible.contains(where:{current in sources.contains(where:{$0.id==result.sourceID && $0==current})}) else { return }
                        outcomes.append(result)
                        hits.append(contentsOf:result.hits)
                        status="已完成 \(outcomes.count)/\(total) 个书源"
                        loadAvailableCovers()
                    }
                }
                }
                try Task.checkCancellation()
                guard requestID==currentRequest else{return}
                status="搜索结束 · \(hits.count) 条结果 · \(outcomes.filter{$0.error != nil}.count) 个书源失败"
                if !Task.isCancelled{loadAvailableCovers()}
            }catch is CancellationError{if requestID==currentRequest{status="搜索已取消，保留已完成结果"}}
            catch{if requestID==currentRequest{status="搜索未完成："+SearchDiagnostic.message(error)}}
        }
    }
}


/// Only already searched, source-bound editions are eligible for an automatic
/// fallback. Explicit user selection can still choose another edition later.
@MainActor private struct ReaderSearchEditionDestination:View{
    let group:SearchGroup
    let records:[SourceDocument]
    let permissions:[String:SearchPermission]
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    @State private var candidates:[SearchHit]=[]
    @State private var index=0
    @State private var initialized=false
    var body:some View{
        Group{
            if candidates.indices.contains(index),let source=records.first(where:{$0.id==candidates[index].sourceID}){
                let hit=candidates[index]
                BookDetailView(hit:hit,source:source,transport:transport,repository:repository,
                    initialPermission:permissions[source.id],onInitialFailure:{
                        if index+1<candidates.count{index+=1}
                    }).id(hit.id)
            }else if initialized{
                ContentUnavailableView("书源暂不可用",systemImage:"book.closed",description:Text("请返回搜索结果重新搜索或手动选择其他来源。"))
            }else{ProgressView()}
        }.readerThemedNavigation()
        .task{
            guard !initialized else{return}
            candidates=SearchGrouping.readableEditions(group,sources:records,permissions:permissions,issuer:transport.authorizationStore)
            initialized=true
        }
    }
}

private struct ReaderScopeSearch:ViewModifier{
    let enabled:Bool
    @Binding var keyword:String
    @ViewBuilder func body(content:Content)->some View{
        if enabled{content.searchable(text:$keyword,prompt:"搜索书源")}
        else{content}
    }
}
