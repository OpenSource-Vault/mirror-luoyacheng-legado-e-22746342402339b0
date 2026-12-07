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
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    var switchFrom:LibraryRecord?=nil
    var initialSourceID:String?=nil
    var onSwitched:((LibraryRecord,[ChapterRecord],SourceDocument)->Void)?=nil
    @State private var initialized=false
    @State private var mediaType:BookSourceType = .text
    @State private var sort:SearchResultSort = .relevance
    @State private var executedQuery=""
    @State private var query=""
    @AppStorage("reader.ccssne.searchHistory") private var historyData=Data()
    @State private var scopeSheet=false
    @State private var searchPopup=false
    @State private var searchSortPopup=false
    @State private var showLog=false
    private var history:[String]{(try? JSONDecoder().decode([String].self,from:historyData)) ?? []}
    private func remember(_ key:String){let value=key.trimmingCharacters(in:.whitespacesAndNewlines);if !value.isEmpty{historyData=(try? JSONEncoder().encode(Array(([value]+history.filter{$0 != value}).prefix(100)))) ?? Data()}}
    @State private var selected=Set<String>()
    @FocusState private var searchFocused:Bool
    @State private var allowPOST=false
    @State private var allowScript=true
    @State private var allowLogin=false
    @State private var allowScriptNetwork=false
    @State private var persistVariables=false
    @State private var exact=false
    @State private var work:Task<Void,Never>?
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var primaryHits:[SearchHit]{groups.map(\.primary)}
    private var groups:[SearchGroup] {
        let candidates=hits.filter{hit in
            guard let old=switchFrom else{return true}
            return hit.bookURL.absoluteString != old.id && records.first(where:{$0.id==hit.sourceID})?.url != old.origin && SearchGrouping.sameBook(title:old.title,author:old.author,otherTitle:hit.name,otherAuthor:hit.author)
        }
        let filtered=exact ? candidates.filter{$0.name.trimmingCharacters(in:.whitespacesAndNewlines).localizedCaseInsensitiveCompare(executedQuery.trimmingCharacters(in:.whitespacesAndNewlines)) == .orderedSame || $0.author.trimmingCharacters(in:.whitespacesAndNewlines).localizedCaseInsensitiveCompare(executedQuery.trimmingCharacters(in:.whitespacesAndNewlines)) == .orderedSame} : candidates
        return SearchGrouping.groups(filtered,keyword:executedQuery,sort:sort,priorities:Dictionary(uniqueKeysWithValues:records.map{($0.id,$0.priority)}))
    }
    private var activeMediaType:BookSourceType{initialSourceID.flatMap{id in records.first(where:{$0.id==id})?.bookType} ?? mediaType}
    private var eligible:[SourceDocument] {
        records.filter{ $0.kind == .book && $0.enabled && $0.bookType == activeMediaType && URL(string:$0.url).flatMap{HTTPSOrigin($0)} != nil }
    }
    private var chosen:[SourceDocument] { eligible.filter{selected.contains($0.id)} }
    private var failedEligibleIDs:Set<String>{Set(outcomes.filter{$0.error != nil}.map(\.sourceID)).intersection(Set(eligible.map(\.id)))}
    var body:some View {
        List {
            if hits.isEmpty && work==nil && executedQuery.isEmpty && switchFrom==nil{
                Section{HStack{Text("搜索历史");Spacer();Button("清空"){historyData=Data()}};ForEach(history,id:\.self){term in Button{query=term;if canStart{start()}else{scopeSheet=true}}label:{Label(term,systemImage:"clock")}}}
            }
            if !executedQuery.isEmpty{Section{
                if !status.isEmpty{
                    HStack{
                        Text(status).font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength:4)
                        if work==nil{
                            Button("重试"){query=executedQuery;start()}.font(.caption).disabled(chosen.isEmpty)
                            if outcomes.contains(where:{$0.error != nil}){Button("日志"){showLog=true}.font(.caption)}
                        }
                    }.buttonStyle(.borderless)
                }
                if groups.isEmpty{
                    Text(work==nil ? "暂无结果":"正在搜索…").foregroundStyle(.secondary)
                    if work==nil,!hits.isEmpty{Text("请调整精确搜索或筛选条件").font(.caption).foregroundStyle(.secondary)}
                }
                ForEach(groups){group in
                    NavigationLink {
                        if switchFrom==nil{
                            ReaderSearchEditionDestination(group:group,records:records,permissions:searchPermissions,transport:transport,repository:repository)
                        }else{List(group.editions){hit in
                            if let source=records.first(where:{$0.id==hit.sourceID && $0.enabled}) {
                                NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository,switchFrom:switchFrom,onSwitched:onSwitched,initialPermission:searchPermissions[source.id])}label:{
                                    VStack(alignment:.leading){Text(hit.sourceName);Text(hit.lastChapter).font(.caption)}
                                }
                            }else{Text("来源已停用或删除")}
                        }.navigationTitle(group.primary.name).readerThemedNavigation()}
                    }label:{
                        HStack(alignment:.top,spacing:12){
                            ReaderResultBookCover(title:group.primary.name,image:covers.image(for:group.primary,source:records.first{$0.id==group.primary.sourceID})).frame(width:66,height:90)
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
        }.listStyle(.plain).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationBarTitleDisplayMode(.inline)
        .readerThemedNavigation()
        .toolbar{
            ToolbarItem(placement:.principal){ReaderHeaderSearch(placeholder:"输入书名或作者",text:$query).focused($searchFocused).onSubmit{if canStart{start()}else{scopeSheet=true}}.disabled(work != nil)}
            ToolbarItem(placement:.topBarTrailing){
                if work != nil{
                    Button{cancelSearch()}label:{ProgressView(value:Double(outcomes.count),total:Double(max(1,total))).progressViewStyle(.circular).tint(chrome.headerInk)}
                        .accessibilityLabel("停止搜索")
                }else{
                    Button{if canStart{start()}else{scopeSheet=true}}label:{ReaderHeaderIcon(name:"magnifyingglass")}
                        .accessibilityLabel("搜索 \(chosen.count) 个已选书源")
                }
            }
            ToolbarItem(placement:.topBarTrailing){
                Button{searchSortPopup=false;searchPopup.toggle()}label:{ReaderHeaderIcon(name:"ellipsis").rotationEffect(.degrees(90))}.accessibilityLabel("搜索选项")
            }
        }
        .overlay{
            if searchPopup{searchMenu}
            else if searchSortPopup{sortMenu}
        }
        .animation(reduceMotion ? nil:.easeInOut(duration:0.18),value:searchPopup)
        .animation(reduceMotion ? nil:.easeInOut(duration:0.18),value:searchSortPopup)
        .sheet(item:$editionGroup){group in
            NavigationStack{
                List(group.editions){hit in
                    if let source=records.first(where:{$0.id==hit.sourceID && $0.enabled}){
                        NavigationLink{
                            BookDetailView(hit:hit,source:source,transport:transport,repository:repository,switchFrom:switchFrom,onSwitched:onSwitched,initialPermission:searchPermissions[source.id])
                        }label:{VStack(alignment:.leading){Text(hit.sourceName);Text(hit.lastChapter).font(.caption).foregroundStyle(.secondary)}}
                    }
                }.navigationTitle("选择书源").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("关闭"){editionGroup=nil}}}
            }
        }
        .sheet(isPresented:$showLog){NavigationStack{List{
            Section("搜索概况"){LabeledContent("已完成",value:"\(outcomes.count)/\(total)");LabeledContent("失败书源",value:"\(outcomes.filter{$0.error != nil}.count)");LabeledContent("结果数",value:"\(hits.count)")}
            if work==nil,!failedEligibleIDs.isEmpty{Button("选择失败书源以便重试"){selected=failedEligibleIDs;query=executedQuery;showLog=false}}
            Section("失败详情"){if !outcomes.contains(where:{$0.error != nil}){Text("暂无失败记录").foregroundStyle(.secondary)};ForEach(outcomes.filter{$0.error != nil},id:\.sourceID){item in Text(item.sourceName+"："+(item.error ?? ""))}}
        }.navigationTitle("搜索日志").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("关闭"){showLog=false}}}}}
        .task {if let old=switchFrom,query.isEmpty{query=old.title}}
        .task{
            guard !initialized else{return};initialized=true
            if let id=initialSourceID{if eligible.contains(where:{$0.id==id}){selected.insert(id)}}
            else{selected=Set(eligible.map(\.id))}
        }
        .sheet(isPresented:$scopeSheet){
            NavigationStack{
                List{
            Section("分组或书源") {
                if switchFrom==nil && initialSourceID==nil{Picker("类型",selection:$mediaType){Text("小说").tag(BookSourceType.text);Text("漫画").tag(BookSourceType.image);Text("听书").tag(BookSourceType.audio);Text("视频").tag(BookSourceType.video)}.disabled(work != nil)}
                Button("选择全部（当前类型）"){selected=Set(eligible.map(\.id))}.disabled(work != nil)
                ForEach(SourceQuery.groups(in:eligible,kind:.book),id:\.self){name in Button(name){selected=Set(eligible.filter{$0.groups.contains(name)}.map(\.id))}.disabled(work != nil)}
                NavigationLink("选择书源（\(chosen.count)）") {
                    List(eligible){source in
                        Button {
                            if selected.contains(source.id){selected.remove(source.id)}
                            else{selected.insert(source.id)}
                        }label:{
                            HStack {
                                VStack(alignment:.leading){Text(source.name);Text(URL(string:source.url).flatMap{HTTPSOrigin($0)}?.display ?? "").font(.caption).foregroundStyle(.secondary)}
                                Spacer()
                                Image(systemName:selected.contains(source.id) ? "checkmark.circle.fill" : "circle")
                            }
                        }.buttonStyle(.plain)
                    }.navigationTitle("选择书源").readerThemedNavigation()
                }.disabled(work != nil)
                Toggle("精确匹配书名或作者",isOn:$exact)
                Toggle("允许已选来源使用 POST",isOn:$allowPOST).disabled(work != nil)
                Toggle("允许 JS 书源规则",isOn:$allowScript).disabled(work != nil)
                Toggle("保存书源脚本变量",isOn:$persistVariables).disabled(work != nil || !allowScript)
                Toggle("允许 JS 规则访问同源网络",isOn:$allowScriptNetwork).disabled(work != nil || !allowScript)
                Toggle("使用已选来源的登录会话",isOn:$allowLogin).disabled(work != nil)
                if work != nil { Button("取消搜索",role:.cancel){cancelSearch()} }
                else {Button("搜索"){scopeSheet=false;start()}.disabled(!canStart)}
                Text("搜索会向已选的启用书源发送关键词并加载同源封面。默认匿名 HTTPS，JS 仅限隔离计算。POST、脚本联网、登录和变量保存为可选高级权限。仅选择可信且有权访问的来源。").font(.caption).foregroundStyle(.secondary)
            }
                }.navigationTitle("搜索范围与高级设置").readerThemedNavigation()
                    .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){scopeSheet=false}}}
            }
        }
        .onChange(of:mediaType){_,_ in selected=Set(eligible.map(\.id));hits=[];outcomes=[];total=0;status="";executedQuery="";covers.reset()}
        .onChange(of:eligible){old,current in
            let ids=Set(current.map(\.id));selected.formIntersection(ids)
            let changed=Set(old.filter{!current.contains($0)}.map(\.id))
            guard !changed.isEmpty else{return}
            cancelSearch();hits.removeAll{changed.contains($0.sourceID)};outcomes.removeAll{changed.contains($0.sourceID)}
            searchPermissions=searchPermissions.filter{!changed.contains($0.key)};covers.reset()
            if !executedQuery.isEmpty{status="书源已更新，请重新搜索"}
        }
        .onAppear{pageActive=true;loadAvailableCovers()}
        .onChange(of:covers.busy){_,busy in if !busy{loadAvailableCovers()}}
        .onDisappear{pageActive=false;work?.cancel();covers.cancel();searchPopup=false;searchSortPopup=false}
    }
    private var searchMenu:some View{
        ReaderOriginalPopup(count:6+SourceQuery.groups(in:eligible,kind:.book).count,close:{searchPopup=false}){
            Button{exact.toggle();searchPopup=false}label:{ReaderPopupRow(title:"精准搜索",checked:exact)}.buttonStyle(.plain)
            Button{scopeSheet=true;searchPopup=false}label:{ReaderPopupRow(title:"多分组/书源（\(chosen.count)）")}.buttonStyle(.plain)
            Button{selected=Set(eligible.map(\.id));searchPopup=false}label:{ReaderPopupRow(title:"全部书源",checked:!eligible.isEmpty && chosen.count==eligible.count)}.buttonStyle(.plain).disabled(work != nil)
            ForEach(SourceQuery.groups(in:eligible,kind:.book),id:\.self){name in
                let ids=Set(eligible.filter{$0.groups.contains(name)}.map(\.id))
                Button{selected=ids;searchPopup=false}label:{ReaderPopupRow(title:name,checked:!ids.isEmpty && selected==ids)}.buttonStyle(.plain).disabled(work != nil)
            }
            Button{searchPopup=false;searchSortPopup=true}label:{ReaderPopupRow(title:"排序",icon:"arrow.up.arrow.down")}.buttonStyle(.plain)
            Button{scopeSheet=true;searchPopup=false}label:{ReaderPopupRow(title:"高级设置",icon:"gearshape")}.buttonStyle(.plain)
            Button{showLog=true;searchPopup=false}label:{ReaderPopupRow(title:"日志")}.buttonStyle(.plain)
        }
    }
    private var sortMenu:some View{
        ReaderOriginalPopup(count:3,close:{searchSortPopup=false}){
            Button{sort = .relevance;searchSortPopup=false}label:{ReaderPopupRow(title:"相关度",checked:sort == .relevance)}.buttonStyle(.plain)
            Button{sort = .sourceCount;searchSortPopup=false}label:{ReaderPopupRow(title:"来源数",checked:sort == .sourceCount)}.buttonStyle(.plain)
            Button{sort = .title;searchSortPopup=false}label:{ReaderPopupRow(title:"书名",checked:sort == .title)}.buttonStyle(.plain)
        }
    }
    private func cancelSearch(){
        stopCoverLoading=true;work?.cancel();covers.cancel()
    }
    private func loadAvailableCovers(){
        guard pageActive,!stopCoverLoading,!executedQuery.isEmpty else{return}
        covers.load(primaryHits,sources:records,repository:repository,transport:transport,permissions:searchPermissions)
    }
    private var canStart:Bool { work==nil && !chosen.isEmpty && !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && query.utf8.count<=512 }
    private func start(){
        guard canStart else{return}
        let sources=chosen,keyword=query,post=allowPOST,script=allowScript,login=allowLogin,scriptNetwork=allowScript && allowScriptNetwork
        let permissions=Dictionary(uniqueKeysWithValues:sources.compactMap{source -> (String,SearchPermission)? in
            guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{return nil}
            let authenticated=login && ((try? LoginPolicy.session(for:source)) != nil)
            guard let lease=try? transport.authorize(sourceID:source.id,origin:origin,allowPOST:post,allowScriptNetwork:scriptNetwork,allowLogin:authenticated,approvedImageCDN:origin) else{return nil}
            return (source.id,SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowScript:script,allowLogin:authenticated,allowScriptNetwork:scriptNetwork,scriptStorage:script && persistVariables ? repository.scriptStorage:nil,authorization:lease))
        })
        searchPermissions=permissions
        searchFocused=false;remember(keyword);scopeSheet=false;stopCoverLoading=false;covers.reset()
        hits=[];outcomes=[];total=sources.count;executedQuery=keyword;status="正在搜索"
        let coordinator=SearchCoordinator(transport:transport)
        work=Task { @MainActor in
            defer{work=nil}
            do {
                for offset in stride(from:0,to:sources.count,by:12){
                    try Task.checkCancellation()
                    let batch=Array(sources.dropFirst(offset).prefix(12))
                    try await coordinator.search(sources:batch,keyword:keyword,permissions:permissions,allowScript:script){result in
                    await MainActor.run {
                        guard !Task.isCancelled else { return }
                        outcomes.append(result)
                        hits.append(contentsOf:result.hits)
                        status="已完成 \(outcomes.count)/\(total) 个书源"
                        loadAvailableCovers()
                    }
                }
                }
                try Task.checkCancellation()
                status="搜索结束 · \(hits.count) 条结果 · \(outcomes.filter{$0.error != nil}.count) 个书源失败"
                if !Task.isCancelled{loadAvailableCovers()}
            }catch is CancellationError{status="搜索已取消，保留已完成结果"}
            catch{status="搜索未完成："+error.localizedDescription}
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
