// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SigmaCore
import SourceCore
import StorageCore
import NetworkCore
import BookSearchCore

private actor ShelfHitCollector{
    var hits:[SearchHit]=[]
    func add(_ value:[SearchHit]){hits.append(contentsOf:value)}
    func all()->[SearchHit]{hits}
}
@MainActor struct OriginalShelfImportView:View{
    let records:[SourceDocument]
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    let group:String?
    @Environment(\.dismiss) private var dismiss
    @State private var entries:[OriginalShelfEntry]=[]
    @State private var selected=Set<String>()
    @State private var importing=false
    @State private var address=""
    @State private var confirm=false
    @State private var work:Task<Void,Never>?
    @State private var status=""
    @State private var results:[String]=[]
    private var eligible:[SourceDocument]{records.filter{$0.kind == .book && $0.enabled && $0.bookType == .text && URL(string:$0.url).flatMap{HTTPSOrigin($0)} != nil}}
    var body:some View{
        NavigationStack{
            List{
                Button("本地导入"){importing=true}.disabled(work != nil)
                TextField("网络地址或书架 JSON",text:$address).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(work != nil)
                Button("读取"){readAddress()}.disabled(work != nil || address.isEmpty)
                if !entries.isEmpty{
                    Button(selected.count==entries.count ? "取消全选":"全选"){selected=selected.count==entries.count ? []:Set(entries.map(\.id))}.disabled(work != nil)
                    ForEach(entries){entry in
                        Button{if selected.contains(entry.id){selected.remove(entry.id)}else{selected.insert(entry.id)}}label:{
                            HStack{Image(systemName:selected.contains(entry.id) ? "checkmark.square.fill":"square");VStack(alignment:.leading){Text(entry.name);Text(entry.author ?? "").font(.caption).foregroundStyle(.secondary)};Spacer()}
                        }.buttonStyle(.plain).disabled(work != nil)
                    }
                    Button("导入选中"){confirm=true}.disabled(selected.isEmpty || eligible.isEmpty || work != nil)
                }
                if work != nil{ProgressView();Button("取消",role:.cancel){work?.cancel()}}
                if !status.isEmpty{Text(status).font(.caption)}
                ForEach(Array(results.enumerated()),id:\.offset){item in Text(item.element).font(.caption)}
            }.navigationTitle("导入书架").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){work?.cancel();dismiss()}}}
            .fileImporter(isPresented:$importing,allowedContentTypes:[.json,.plainText]){result in
                do{let url=try result.get(),access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
                    let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
                    try prepare(handle.read(upToCount:4*1024*1024+1) ?? Data())
                }catch{status=error.localizedDescription}
            }
            .confirmationDialog("通过启用的书源精确查找选中书籍？",isPresented:$confirm,titleVisibility:.visible){
                Button("开始导入"){start()}
            }message:{Text("将向 \(eligible.count) 个启用的 HTTPS 文本书源发送所选书名。按批次搜索，找到匹配书名与作者后读取目录并加入书架；不会覆盖已有书籍。")}
            .onDisappear{work?.cancel()}
        }
    }
    private func prepare(_ bytes:Data)throws{
        entries=try OriginalShelfEntry.decode(bytes);selected=Set(entries.map(\.id));status="已读取 \(entries.count) 本";results=[]
    }
    private func readAddress(){
        let raw=address.trimmingCharacters(in:.whitespacesAndNewlines)
        if raw.hasPrefix("["){do{try prepare(Data(raw.utf8))}catch{status=error.localizedDescription};return}
        guard work==nil,let url=URL(string:raw),let origin=HTTPSOrigin(url) else{status="请输入 HTTPS 地址或 JSON";return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let grants=SourceAuthorizationStore(maxRequests:1,maxConcurrent:1)
                let lease=try grants.grant(sourceKey:"shelf-import:"+UUID().uuidString,origin:origin,expiresAt:Date().addingTimeInterval(120))
                let response=try await SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:4*1024*1024,loginOrigin:origin).performAuthorized(SourceRequest(url:url),authorization:lease)
                try Task.checkCancellation();try prepare(response.data)
            }catch is CancellationError{}catch{status=error.localizedDescription}
        }
    }
    private func start(){
        let list=entries.filter{selected.contains($0.id)},sources=eligible
        guard work==nil,!sources.isEmpty else{return}
        work=Task{@MainActor in
            defer{work=nil}
            results=[]
            do{
                var known=try await repository.libraryBooks()
                let coordinator=SearchCoordinator(transport:transport)
                // One confirmed operation per source, not a fresh lease per book.
                let permissions=Dictionary(uniqueKeysWithValues:sources.compactMap{source -> (String,SearchPermission)? in
                    guard let url=URL(string:source.url),let origin=HTTPSOrigin(url),
                          let lease=try? transport.authorize(sourceID:source.id,origin:origin,purpose:.search) else{return nil}
                    return (source.id,SearchPermission(sourceID:source.id,origin:origin,authorization:lease))
                })
                for (index,entry) in list.enumerated(){
                    try Task.checkCancellation();status="\(index+1)/\(list.count) · \(entry.name)"
                    if known.contains(where:{$0.title==entry.name && (entry.author ?? "").isEmpty || ($0.title==entry.name && $0.author==entry.author)}){results.append(entry.name+"：已存在");continue}
                    var added=false
                    for offset in stride(from:0,to:sources.count,by:12){
                        try Task.checkCancellation()
                        let batch=Array(sources.dropFirst(offset).prefix(12))
                        let collector=ShelfHitCollector()
                        try await coordinator.search(sources:batch,keyword:entry.name,permissions:permissions){outcome in await collector.add(outcome.hits)}
                        for hit in await collector.all() where hit.name==entry.name && ((entry.author ?? "").isEmpty || hit.author==entry.author){
                            guard let source=batch.first(where:{$0.id==hit.sourceID}),let permission=permissions[source.id] else{continue}
                            do{
                                let detail=try await BookDetailPlan(source:source,hit:hit,permission:permission).load(using:transport)
                                var book=detail.book
                                if let group,!group.isEmpty{book=try ShelfQuery.updatingGroups(book,groups:[group],change:.replace)}
                                try Task.checkCancellation();try await repository.addBook(book,chapters:detail.chapters)
                                known.append(book);added=true;break
                            }catch is CancellationError{throw CancellationError()}catch{continue}
                        }
                        if added{break}
                    }
                    results.append(entry.name+(added ? "：已导入":"：未找到兼容书源"))
                }
                status="导入结束"
            }catch is CancellationError{status="已取消，保留成功记录"}catch{status=error.localizedDescription}
        }
    }
}
