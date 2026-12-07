// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore
import SourceCore
import StorageCore
import NetworkCore
import BookSearchCore

@MainActor struct ShelfBatchRefreshView:View{
    let books:[LibraryRecord]
    let records:[SourceDocument]
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    @Environment(\.dismiss) private var dismiss
    @State private var results:[String]=[]
    @State private var work:Task<Void,Never>?
    @State private var allowScript=false
    @State private var allowPOST=false
    @State private var confirm=false
    @State private var status=""
    private var eligible:[LibraryRecord]{books.filter{book in
        !book.isLocalBook && book.fields["canUpdate"] != .bool(false) && records.contains{$0.kind == .book && $0.enabled && $0.url==book.origin}
    }}
    var body:some View{
        NavigationStack{
            List{
                Section("更新范围"){
                    Text("可更新 \(eligible.count) 本，本次最多 20 本，按顺序执行。仅匿名同源访问，失败不覆盖旧数据。")
                    Toggle("允许 JS 规则",isOn:$allowScript).disabled(work != nil)
                    Toggle("允许所选来源使用 POST",isOn:$allowPOST).disabled(work != nil)
                    if work != nil{Button("停止",role:.cancel){work?.cancel()}}
                    else{Button("更新目录"){confirm=true}.disabled(eligible.isEmpty || eligible.count>20)}
                    if eligible.count>20{Text("请在书架选择不超过20本后重试。").font(.caption)}
                    Text(status).font(.caption)
                }
                Section("结果"){ForEach(Array(results.enumerated()),id:\.offset){item in Text(item.element)}}
            }.navigationTitle("批量更新").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
                .confirmationDialog("允许访问所选书源？",isPresented:$confirm,titleVisibility:.visible){Button("开始更新"){start()}}
        }.onDisappear{work?.cancel()}
    }
    private func start(){
        guard work==nil,!eligible.isEmpty,eligible.count<=20 else{return}
        let selected=eligible,script=allowScript,post=allowPOST
        results=[];status="更新中"
        work=Task{@MainActor in
            defer{work=nil}
            var success=0,failed=0
            for book in selected{
                if Task.isCancelled{status="已停止 · 成功 \(success) · 失败 \(failed)";return}
                var attempted:LibraryRecord?,attemptedSource:SourceDocument?
                do{
                    guard let current=try await repository.libraryBook(id:book.id),let source=records.first(where:{$0.kind == .book && $0.enabled && $0.url==current.origin}),
                          let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw SearchFailure.permission}
                    let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:post,purpose:.detail)
                    let plan=try BookDetailPlan(source:source,book:current,permission:SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowScript:script,authorization:lease))
                    attempted=current;attemptedSource=source
                    let detail=try await plan.load(using:transport)
                    try Task.checkCancellation()
                    try await repository.refreshAuthorizedBook(expected:current,refreshed:detail.book,chapters:detail.chapters,source:source,lease:lease,issuer:transport.authorizationStore)
                    success+=1;results.append("\(book.title) · \(detail.chapters.count) 章")
                }catch is CancellationError{status="已停止 · 成功 \(success) · 失败 \(failed)";return}
                catch{failed+=1;if !Task.isCancelled,let attempted,let attemptedSource{try? await repository.markShelfRefreshFailure(expected:attempted,source:attemptedSource)};results.append("\(book.title) · 更新失败，保留旧目录")}
            }
            status="已完成 · 成功 \(success) · 失败 \(failed)"
        }
    }
}
