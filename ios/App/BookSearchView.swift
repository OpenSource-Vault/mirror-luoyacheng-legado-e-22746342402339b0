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
    @State private var initialized=false
    @State private var mediaType:BookSourceType = .text
    @State private var sort:SearchResultSort = .relevance
    @State private var executedQuery=""
    @State private var query=""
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
            if switchFrom==nil { Section { NavigationLink("批量书源检测"){SourceCheckView(records:records,transport:transport)} } }
            Section("在线搜索") {
                if switchFrom==nil && initialSourceID==nil{Picker("类型",selection:$mediaType){Text("小说").tag(BookSourceType.text);Text("漫画").tag(BookSourceType.image);Text("听书").tag(BookSourceType.audio);Text("视频").tag(BookSourceType.video)}.disabled(work != nil)}
                TextField("输入书名或作者",text:$query).submitLabel(.search).onSubmit{if canStart{confirming=true}}.disabled(work != nil)
                NavigationLink("选择可信书源（\(chosen.count)/12）") {
                    List(eligible){source in
                        Button {
                            if selected.contains(source.id){selected.remove(source.id)}
                            else if selected.count<12{selected.insert(source.id)}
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
            if total>0 {
                Section("搜索进度") {
                    ProgressView(value:Double(outcomes.count),total:Double(total))
                    Text(status).font(.caption)
                    ForEach(outcomes.filter{$0.error != nil},id:\.sourceID){ result in
                        VStack(alignment:.leading){Text(result.sourceName);Text(result.error ?? "").font(.caption).foregroundStyle(.secondary)}
                    }
                }
            }
            Section("搜索结果（\(groups.count) 本 / \(hits.count) 条原始结果）") {
                Picker("排序",selection:$sort){Text("相关度").tag(SearchResultSort.relevance);Text("来源数").tag(SearchResultSort.sourceCount);Text("书名").tag(SearchResultSort.title)}
                if hits.isEmpty{Text("暂无结果").foregroundStyle(.secondary)}
                ForEach(groups){group in
                    NavigationLink {
                        List(group.editions){hit in
                            if let source=records.first(where:{$0.id==hit.sourceID && $0.enabled}) {
                                NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository,switchFrom:switchFrom)}label:{
                                    VStack(alignment:.leading){Text(hit.sourceName);Text(hit.lastChapter).font(.caption)}
                                }
                            }else{Text("来源已停用或删除")}
                        }.navigationTitle(group.primary.name)
                    }label:{
                        VStack(alignment:.leading,spacing:4){
                            Text(group.primary.name).font(.headline)
                            Text(group.primary.author).font(.caption).foregroundStyle(.secondary)
                            Text("\(Set(group.editions.map(\.sourceID)).count) 个来源 · \(group.editions.count) 条版本").font(.caption)
                        }
                    }
                }
            }
        }.navigationTitle(switchFrom == nil ? "搜索":"查找其他书源")
        .task {if let old=switchFrom,query.isEmpty{query=old.title}}
        .task{if !initialized{initialized=true;if let id=initialSourceID,eligible.contains(where:{$0.id==id}){selected.insert(id)}}}
        .confirmationDialog("向所选可信书源发送关键词？",isPresented:$confirming,titleVisibility:.visible) {
            Button("开始搜索"){start()}
        }message:{Text("关键词将发送至 \(chosen.count) 个你选择的网站。仅在你确认来源可信且有权访问时继续。")}
        .onChange(of:mediaType){_,_ in selected.removeAll();hits=[];outcomes=[];total=0;status=""}
        .onChange(of:eligible.map(\.id)){_,ids in selected.formIntersection(Set(ids))}
        .onDisappear{work?.cancel()}
    }
    private var canStart:Bool { work==nil && !chosen.isEmpty && !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && query.utf8.count<=512 }
    private func start(){
        guard canStart else{return}
        let sources=chosen,keyword=query,post=allowPOST,script=allowScript,login=allowLogin,scriptNetwork=allowScript && allowScriptNetwork
        let permissions=Dictionary(uniqueKeysWithValues:sources.compactMap{source -> (String,SearchPermission)? in
            guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{return nil}
            return (source.id,SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowLogin:login && ((try? LoginPolicy.session(for:source)) != nil),allowScriptNetwork:scriptNetwork,scriptStorage:script && persistVariables ? repository.scriptStorage:nil))
        })
        hits=[];outcomes=[];total=sources.count;executedQuery=keyword;status="正在搜索"
        let coordinator=SearchCoordinator(transport:transport)
        work=Task { @MainActor in
            defer{work=nil}
            do {
                try await coordinator.search(sources:sources,keyword:keyword,permissions:permissions,allowScript:script){result in
                    await MainActor.run {
                        guard !Task.isCancelled else { return }
                        outcomes.append(result)
                        hits.append(contentsOf:result.hits)
                        status="已完成 \(outcomes.count)/\(total) 个书源"
                    }
                }
                status="搜索结束 · \(hits.count) 条结果"
            }catch is CancellationError{status="搜索已取消，保留已完成结果"}
            catch{status="搜索未完成"}
        }
    }
}
