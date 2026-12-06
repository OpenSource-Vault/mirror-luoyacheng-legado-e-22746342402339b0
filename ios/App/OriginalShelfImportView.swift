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


/// Select two extracted original backup files locally. Never upload the
/// library, execute source rules, or replace unmatched iOS records.
@MainActor struct AndroidShelfGroupImportView:View{
    let repository:SourceRepository
    let onApplied:([OriginalShelfGroupDefinition])->Bool
    @Environment(\.dismiss) private var dismiss
    @State private var groupBytes:Data?
    @State private var bookBytes:Data?
    @State private var selectingGroups=false
    @State private var picking=false
    @State private var plan:OriginalShelfGroupImportPlan?
    @State private var expected:[LibraryRecord]=[]
    @State private var busy=false
    @State private var confirm=false
    @State private var status=""
    var body:some View{
        NavigationStack{
            List{
                Section("原版备份文件"){
                    Button(groupBytes==nil ? "选择 bookGroup.json":"重新选择 bookGroup.json"){selectingGroups=true;picking=true}.disabled(busy)
                    Button(bookBytes==nil ? "选择 bookshelf.json":"重新选择 bookshelf.json"){selectingGroups=false;picking=true}.disabled(busy)
                    Text("先从 Android 备份中解压这两个 JSON 文件。仅导入分组名称和已在 iOS 书架中的书籍归属，不恢复整份数据库。").font(.caption).foregroundStyle(.secondary)
                    Button("预览分组"){preview()}.disabled(groupBytes==nil || bookBytes==nil || busy)
                }
                if let plan{
                    Section("导入预览"){
                        LabeledContent("自定义分组",value:String(plan.groups.count))
                        LabeledContent("已匹配书籍",value:String(expected.filter{plan.memberships[$0.id] != nil}.count))
                        LabeledContent("可合并归属",value:String(expected.filter{!(plan.memberships[$0.id] ?? []).isEmpty}.count))
                        LabeledContent("未识别分组位的书籍",value:String(plan.unknownMaskBooks))
                        ForEach(plan.groups,id:\.id){group in Text(group.name)}
                        Button("合并分组"){confirm=true}.disabled(busy || plan.groups.isEmpty)
                    }
                }
                if busy{ProgressView()}
                if !status.isEmpty{Text(status).font(.caption)}
            }.navigationTitle("导入原版分组").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(busy)}}
            .fileImporter(isPresented:$picking,allowedContentTypes:[.json,.plainText]){result in
                do{
                    let bytes=try readFile(result.get(),limit:selectingGroups ? 2*1024*1024:16*1024*1024)
                    if selectingGroups{groupBytes=bytes}else{bookBytes=bytes}
                    plan=nil;expected=[];status="文件已读取，请预览"
                }catch{status="读取失败："+error.localizedDescription}
            }
            .confirmationDialog("合并这些分组？",isPresented:$confirm,titleVisibility:.visible){
                Button("确认合并"){apply()}
            }message:{Text("仅按完全相同的书籍 URL 合并现有归属，保留当前分组、阅读进度、书籍内容及书源。未匹配书籍不会新增。")}
            .interactiveDismissDisabled(busy)
        }
    }
    private func readFile(_ url:URL,limit:Int)throws->Data{
        let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
        var coordinationError:NSError?
        var result:Result<Data,Error>?
        NSFileCoordinator().coordinate(readingItemAt:url,options:[],error:&coordinationError){file in
            result=Result{
                let handle=try FileHandle(forReadingFrom:file);defer{try? handle.close()}
                let bytes=try handle.read(upToCount:limit+1) ?? Data()
                guard bytes.count<=limit else{throw CocoaError(.fileReadTooLarge)}
                return bytes
            }
        }
        if let coordinationError{throw coordinationError}
        guard let result else{throw CocoaError(.fileReadUnknown)}
        return try result.get()
    }
    private func preview(){
        guard !busy,let groupBytes,let bookBytes else{return}
        busy=true;plan=nil;expected=[];status=""
        Task{@MainActor in
            defer{busy=false}
            do{
                let decoded=try OriginalShelfGroupImportPlan.decode(groupData:groupBytes,bookData:bookBytes)
                expected=try await repository.libraryBooks();plan=decoded
                status="预览完成；不会联网"
            }catch{status="文件格式、分组 ID 或书籍标识无效："+error.localizedDescription}
        }
    }
    private func apply(){
        guard !busy,let plan else{return}
        let baseline=expected;busy=true
        Task{@MainActor in
            defer{busy=false}
            do{
                let count=try await repository.mergeOriginalShelfGroups(plan,expected:baseline)
                let saved=onApplied(plan.groups)
                status=saved ? "已合并 \(count) 本书的归属及分组设置":"已合并 \(count) 本书的归属；分组显示设置未保存（超过配置限制）"
                self.plan=nil;expected=[]
            }catch{status="书架已变化或分组超过限制；未完成合并，请重新预览。"}
        }
    }
}
