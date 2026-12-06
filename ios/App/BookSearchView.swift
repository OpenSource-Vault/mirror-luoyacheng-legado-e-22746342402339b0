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
    @State private var showLog=false
    private var history:[String]{(try? JSONDecoder().decode([String].self,from:historyData)) ?? []}
    private func remember(_ key:String){let value=key.trimmingCharacters(in:.whitespacesAndNewlines);if !value.isEmpty{historyData=(try? JSONEncoder().encode(Array(([value]+history.filter{$0 != value}).prefix(100)))) ?? Data()}}
    @State private var selected=Set<String>()
    @State private var allowPOST=false
    @State private var allowScript=false
    @State private var allowLogin=false
    @State private var allowScriptNetwork=false
    @State private var persistVariables=false
    @State private var exact=false
    @State private var confirming=false
    @State private var work:Task<Void,Never>?
    @State private var hits:[SearchHit]=[]
    @State private var outcomes:[SearchOutcome]=[]
    @State private var total=0
    @State private var status=""
    @StateObject private var covers=ReaderResultCoverCache()
    @State private var coverConfirm=false
    @Environment(\.readerChrome) private var chrome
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
    var body:some View {
        List {
            if hits.isEmpty && work==nil && executedQuery.isEmpty && switchFrom==nil{
                Section{HStack{Text("搜索历史");Spacer();Button("清空"){historyData=Data()}};ForEach(history,id:\.self){term in Button{query=term;if canStart{confirming=true}else{scopeSheet=true}}label:{Label(term,systemImage:"clock")}}}
            }
            if scopeSheet{Section("分组或书源") {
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
                    }.navigationTitle("选择书源")
                }.disabled(work != nil)
                Toggle("精确匹配书名或作者",isOn:$exact)
                Toggle("允许已选来源使用 POST",isOn:$allowPOST).disabled(work != nil)
                Toggle("允许 JS 书源规则",isOn:$allowScript).disabled(work != nil)
                Toggle("保存书源脚本变量",isOn:$persistVariables).disabled(work != nil || !allowScript)
                Toggle("允许 JS 规则访问同源网络",isOn:$allowScriptNetwork).disabled(work != nil || !allowScript)
                Toggle("使用已选来源的登录会话",isOn:$allowLogin).disabled(work != nil)
                if work != nil { Button("取消搜索",role:.cancel){work?.cancel()} }
                else {Button("搜索"){confirming=true}.disabled(!canStart)}
                Text("仅访问你明确选择的同源 HTTPS 网站；默认匿名；开启登录会话后仅对声明登录地址的来源使用已有 Cookie。不自动请求封面。JS 默认离线；另行开启网络才允许 JS 规则发送同源匿名请求，不提供文件或登录凭证。").font(.caption).foregroundStyle(.secondary)
            }
            }
            if total>0 {
                Section{
                    ProgressView(value:Double(outcomes.count),total:Double(total))
                    Text(status).font(.caption)

                }
            }
            if !executedQuery.isEmpty{Section{
                Picker("排序",selection:$sort){Text("相关度").tag(SearchResultSort.relevance);Text("来源数").tag(SearchResultSort.sourceCount);Text("书名").tag(SearchResultSort.title)}
                if groups.isEmpty{Text(work==nil ? "暂无结果":"正在搜索").foregroundStyle(.secondary)}
                if !groups.isEmpty{
                    HStack{
                        Button("加载封面"){coverConfirm=true}
                            .disabled(!covers.canLoad(primaryHits,sources:records) || work != nil)
                        Spacer()
                        if covers.busy{Button("取消"){covers.cancel()}.buttonStyle(.borderless)}
                        else if !covers.status.isEmpty{Text(covers.status).font(.caption).foregroundStyle(.secondary)}
                    }.buttonStyle(.borderless)
                }
                ForEach(groups){group in
                    NavigationLink {
                        if let primary=records.first(where:{$0.id==group.primary.sourceID && $0.enabled}),switchFrom==nil{
                            BookDetailView(hit:group.primary,source:primary,transport:transport,repository:repository)
                        }else{List(group.editions){hit in
                            if let source=records.first(where:{$0.id==hit.sourceID && $0.enabled}) {
                                NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository,switchFrom:switchFrom,onSwitched:onSwitched)}label:{
                                    VStack(alignment:.leading){Text(hit.sourceName);Text(hit.lastChapter).font(.caption)}
                                }
                            }else{Text("来源已停用或删除")}
                        }.navigationTitle(group.primary.name)}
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
                    }
                }
            }
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.principal){ReaderHeaderSearch(placeholder:"输入书名或作者",text:$query).onSubmit{if canStart{confirming=true}else{scopeSheet=true}}.disabled(work != nil)}
            ToolbarItem(placement:.topBarTrailing){
                Button{if work != nil{work?.cancel()}else if canStart{confirming=true}else{scopeSheet=true}}label:{ReaderHeaderIcon(name:work != nil ? "stop.circle":"magnifyingglass")}
            }
            ToolbarItem(placement:.topBarTrailing){Menu{
                Toggle("精确搜索",isOn:$exact)
                Button("分组或书源"){scopeSheet.toggle()}
                Button("日志"){showLog=true}
            }label:{ReaderHeaderIcon(name:"ellipsis")}}
        }
        .sheet(isPresented:$showLog){NavigationStack{List(outcomes.filter{$0.error != nil},id:\.sourceID){item in Text(item.sourceName+"："+(item.error ?? ""))}.navigationTitle("日志")}}
        .task {if let old=switchFrom,query.isEmpty{query=old.title}}
        .task{
            guard !initialized else{return};initialized=true
            if let id=initialSourceID{if eligible.contains(where:{$0.id==id}){selected.insert(id)}}
            else{selected=Set(eligible.map(\.id))}
        }
        .confirmationDialog("向所选可信书源发送关键词？",isPresented:$confirming,titleVisibility:.visible) {
            Button("开始搜索"){start()}
        }message:{Text("关键词将发送至 \(chosen.count) 个你选择的网站。仅在你确认来源可信且有权访问时继续。")}
        .confirmationDialog("加载搜索结果封面？",isPresented:$coverConfirm,titleVisibility:.visible){
            Button("加载（最多 24 张）"){covers.load(primaryHits,sources:records,repository:repository,transport:transport)}
        }message:{Text("仅匿名访问对应书源的同源 HTTPS 图片，不使用登录 Cookie、脚本或跨域地址。")}
        .onChange(of:mediaType){_,_ in selected=Set(eligible.map(\.id));hits=[];outcomes=[];total=0;status="";executedQuery="";covers.reset()}
        .onChange(of:eligible.map(\.id)){_,ids in selected.formIntersection(Set(ids));covers.reset()}
        .onDisappear{work?.cancel();covers.cancel()}
    }
    private var canStart:Bool { work==nil && !chosen.isEmpty && !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && query.utf8.count<=512 }
    private func start(){
        guard canStart else{return}
        let sources=chosen,keyword=query,post=allowPOST,script=allowScript,login=allowLogin,scriptNetwork=allowScript && allowScriptNetwork
        let permissions=Dictionary(uniqueKeysWithValues:sources.compactMap{source -> (String,SearchPermission)? in
            guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{return nil}
            let authenticated=login && ((try? LoginPolicy.session(for:source)) != nil)
            guard let lease=try? transport.authorize(sourceID:source.id,origin:origin,allowPOST:post,allowScriptNetwork:scriptNetwork,allowLogin:authenticated) else{return nil}
            return (source.id,SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowLogin:authenticated,allowScriptNetwork:scriptNetwork,scriptStorage:script && persistVariables ? repository.scriptStorage:nil,authorization:lease))
        })
        remember(keyword);scopeSheet=false;covers.reset()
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
                    }
                }
                }
                status="搜索结束 · \(hits.count) 条结果 · \(outcomes.filter{$0.error != nil}.count) 个书源失败"
            }catch is CancellationError{status="搜索已取消，保留已完成结果"}
            catch{status="搜索未完成"}
        }
    }
}
