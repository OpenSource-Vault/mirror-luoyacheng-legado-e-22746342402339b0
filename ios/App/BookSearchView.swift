// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SourceCore
import NetworkCore
import BookSearchCore

@MainActor struct BookSearchView:View {
    let records:[SourceDocument]
    let repository:SourceRepository
    @State private var query=""
    @State private var selected=Set<String>()
    @State private var allowPOST=false
    @State private var confirming=false
    @State private var work:Task<Void,Never>?
    @State private var hits:[SearchHit]=[]
    @State private var outcomes:[SearchOutcome]=[]
    @State private var total=0
    @State private var status=""
    @State private var transport=AnonymousSearchTransport()
    private var eligible:[SourceDocument] {
        records.filter{ $0.kind == .book && $0.enabled && $0.bookType == .text && URL(string:$0.url).flatMap{HTTPSOrigin($0)} != nil }
    }
    private var chosen:[SourceDocument] { eligible.filter{selected.contains($0.id)} }
    var body:some View {
        List {
            Section { NavigationLink("发现分类") { ExploreView(records:records,transport:transport,repository:repository) } }
            Section("在线搜索（静态规则试验版）") {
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
                Toggle("允许已选来源使用 POST",isOn:$allowPOST).disabled(work != nil)
                if work != nil { Button("取消搜索",role:.cancel){work?.cancel()} }
                else {Button("搜索"){confirming=true}.disabled(!canStart)}
                Text("仅访问你明确选择的同源 HTTPS 网站；不使用登录 Cookie，不执行脚本，不自动请求封面。暂支持基础 CSS / JSONPath 列表。").font(.caption).foregroundStyle(.secondary)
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
            Section("搜索结果（\(hits.count)）") {
                if hits.isEmpty{Text("暂无结果").foregroundStyle(.secondary)}
                ForEach(hits){hit in
                    NavigationLink{
                        if let source=records.first(where:{$0.id==hit.sourceID && $0.enabled}) {
                            BookDetailView(hit:hit,source:source,transport:transport,repository:repository)
                        } else { ContentUnavailableView("书源已停用或删除",systemImage:"exclamationmark.circle") }
                    }label:{
                        VStack(alignment:.leading,spacing:4){
                            Text(hit.name).font(.headline)
                            Text([hit.author,hit.sourceName].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                            if !hit.lastChapter.isEmpty{Text(hit.lastChapter).font(.caption)}
                        }
                    }
                }
            }
        }.navigationTitle("发现")
        .confirmationDialog("向所选可信书源发送关键词？",isPresented:$confirming,titleVisibility:.visible) {
            Button("开始搜索"){start()}
        }message:{Text("关键词将发送至 \(chosen.count) 个你选择的网站。仅在你确认来源可信且有权访问时继续。")}
        .onChange(of:eligible.map(\.id)){_,ids in selected.formIntersection(Set(ids))}
        .onDisappear{work?.cancel()}
    }
    private var canStart:Bool { work==nil && !chosen.isEmpty && !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && query.utf8.count<=512 }
    private func start(){
        guard canStart else{return}
        let sources=chosen,keyword=query,post=allowPOST
        let permissions=Dictionary(uniqueKeysWithValues:sources.compactMap{source -> (String,SearchPermission)? in
            guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{return nil}
            return (source.id,SearchPermission(sourceID:source.id,origin:origin,allowPOST:post))
        })
        hits=[];outcomes=[];total=sources.count;status="正在搜索"
        let coordinator=SearchCoordinator(transport:transport)
        work=Task { @MainActor in
            defer{work=nil}
            do {
                try await coordinator.search(sources:sources,keyword:keyword,permissions:permissions){result in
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
