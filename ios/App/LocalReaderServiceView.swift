// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Network
import Security
import SourceCore
import StorageCore
import SigmaCore

@MainActor private final class LocalReaderService:ObservableObject{
    @Published var token=""
    @Published var status="未启动"
    private var listener:NWListener?
    private var connections:[UUID:NWConnection]=[:]
    private let queue=DispatchQueue(label:"reader.local.api")
    private var snapshot=LocalReaderSnapshot(sources:0,feeds:0,books:0)
    private var generation=UUID()
    func start(_ value:LocalReaderSnapshot){
        stop();snapshot=value
        var bytes=Data(count:32)
        guard bytes.withUnsafeMutableBytes({SecRandomCopyBytes(kSecRandomDefault,32,$0.baseAddress!)})==errSecSuccess else{status="无法生成令牌";return}
        token=bytes.map{String(format:"%02x",$0)}.joined()
        let params=NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:18765)
        let identity=UUID();generation=identity
        do{
            let instance=try NWListener(using:params)
            listener=instance
            instance.stateUpdateHandler={[weak self] state in
                Task{@MainActor in
                    guard let self,self.generation==identity else{return}
                    switch state{
                    case .ready:self.status="已启动：127.0.0.1:18765"
                    case .failed:self.stop();self.status="启动失败"
                    default:break
                    }
                }
            }
            instance.newConnectionHandler={[weak self] connection in
                Task{@MainActor in
                    guard let self,self.generation==identity,self.connections.count<4 else{connection.cancel();return}
                    self.accept(connection)
                }
            }
            status="启动中";instance.start(queue:queue)
        }catch{stop();status="启动失败"}
    }
    func stop(){
        generation=UUID();listener?.cancel();listener=nil
        for connection in connections.values{connection.cancel()};connections.removeAll()
        snapshot=LocalReaderSnapshot(sources:0,feeds:0,books:0)
        token="";status="未启动"
    }
    private func accept(_ connection:NWConnection){
        let id=UUID();connections[id]=connection;connection.start(queue:queue)
        Task{@MainActor [weak self] in
            try? await Task.sleep(nanoseconds:5_000_000_000)
            self?.close(id)
        }
        receive(id,buffer:Data())
    }
    private func close(_ id:UUID){connections.removeValue(forKey:id)?.cancel()}
    private func receive(_ id:UUID,buffer:Data){
        guard let connection=connections[id] else{return}
        connection.receive(minimumIncompleteLength:1,maximumLength:4096){[weak self] data,_,complete,error in
            Task{@MainActor in
                guard let self,self.connections[id] != nil else{return}
                var next=buffer;next.append(data ?? Data())
                if let reply=LocalReaderAPI.reply(to:next,token:self.token,snapshot:self.snapshot){
                    connection.send(content:reply,completion:.contentProcessed{_ in Task{@MainActor in self.close(id)}})
                }else if complete || error != nil || next.count>=LocalReaderAPI.maxRequest{self.close(id)}
                else{self.receive(id,buffer:next)}
            }
        }
    }
}
@MainActor struct LocalReaderServiceView:View{
    let repository:SourceRepository
    @StateObject private var service=LocalReaderService()
    @Environment(\.scenePhase) private var scene
    @State private var confirm=false
    @State private var loading=false
    @State private var candidates:[SourceDocument]=[]
    @State private var selected=Set<String>()
    @State private var books:[LibraryRecord]=[]
    @State private var selectedBooks=Set<String>()
    @State private var shareContent=false
    @State private var visible=false
    @State private var route:PermissionRoute?
    private enum PermissionRoute:String,Identifiable{case sources,feeds,books,help;var id:String{rawValue}}
    var body:some View{
        Form{
            Section("本机 Web / MCP"){
                Label(service.status,systemImage:service.token.isEmpty ? "network":"checkmark.circle")
                if service.token.isEmpty{
                    Button{confirm=true}label:{ReaderActionRow(title:"启动只读服务",symbol:"play.circle")}.disabled(loading)
                }else{
                    Text("http://127.0.0.1:18765/mcp").textSelection(.enabled)
                    Text("Bearer "+service.token).font(.caption.monospaced()).textSelection(.enabled)
                    Button("停止服务",role:.destructive){service.stop()}
                }
            }
            Section{
                permissionLink("书源授权",symbol:"books.vertical",detail:"\(selectedCount(.book)) 项",route:.sources)
                permissionLink("订阅授权",symbol:"dot.radiowaves.left.and.right",detail:"\(selectedCount(.rss)) 项",route:.feeds)
                permissionLink("书架授权",symbol:"book.closed",detail:"\(selectedBooks.count) 本",route:.books)
            }header:{Text("访问权限")}footer:{Text(service.token.isEmpty ? "未选择的资料不会共享。启动前可在下一层选择授权范围。":"停止服务后可以修改本次授权范围。")}
                .disabled(!service.token.isEmpty || loading)
            Section{
                Button{route = .help}label:{ReaderSettingsActionLabel(symbol:"questionmark.circle",title:"使用说明")}
            }
        }.navigationTitle("Web 服务").readerThemedNavigation()
        .navigationDestination(item:$route){destination in
            switch destination{
            case .sources:sourcePermissions(.book)
            case .feeds:sourcePermissions(.rss)
            case .books:bookPermissions
            case .help:serviceHelp
            }
        }
        .confirmationDialog("启动本机只读服务？",isPresented:$confirm){Button("启动"){start()}}message:{Text("本次共享 \(selected.count) 条来源、\(selectedBooks.count) 本书籍。当前章正文：\(shareContent ? "允许":"不允许")。持有临时令牌的本机客户端可读取。")}
        .task{
            visible=true
            if let docs=try? await repository.load(){candidates=Array(docs.prefix(500));selected.formIntersection(Set(candidates.map(\.id)))}
            if let values=try? await repository.libraryBooks(){books=Array(values.prefix(500));selectedBooks.formIntersection(Set(books.map(\.id)))}
        }
        .onAppear{visible=true}
        .onChange(of:scene){_,value in if value != .active{service.stop()}}
        .onDisappear{
            visible=false;service.stop()
            // Moving into an authorization page must not erase its selection.
            if route==nil{selected=[];selectedBooks=[]}
        }
    }
    private func permissionLink(_ title:String,symbol:String,detail:String,route:PermissionRoute)->some View{
        Button{self.route=route}label:{
            HStack(spacing:12){
                ReaderActionRow(title:title,symbol:symbol)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }.buttonStyle(.plain)
    }
    private func selectedCount(_ kind:SourceKind)->Int{candidates.filter{$0.kind==kind && selected.contains($0.id)}.count}
    private func sourcePermissions(_ kind:SourceKind)->some View{
        List{
            Section{
                if candidates.filter({$0.kind==kind}).isEmpty{ContentUnavailableView("暂无可选来源",systemImage:kind == .book ? "books.vertical":"dot.radiowaves.left.and.right")}
                ForEach(candidates.filter{$0.kind==kind}){source in
                    Button{
                        if selected.contains(source.id){selected.remove(source.id)}else if selected.count<50{selected.insert(source.id)}
                    }label:{ReaderChoiceRow(title:source.name,symbol:kind == .book ? "book.closed":"dot.radiowaves.left.and.right",selected:selected.contains(source.id))}
                        .buttonStyle(.plain).disabled(!selected.contains(source.id) && selected.count>=50)
                }
            }header:{Text("已选 \(selectedCount(kind)) 项 · 来源合计 \(selected.count)/50")}footer:{Text("选中后会共享来源的完整配置。登录会话不会共享。")}
        }.navigationTitle(kind == .book ? "书源授权":"订阅授权").readerThemedNavigation()
    }
    private var bookPermissions:some View{
        List{
            Section{
                Toggle("共享已保存的当前章正文",isOn:$shareContent)
            }footer:{Text("默认只共享书籍资料和目录，不共享正文。")}
            Section("已选 \(selectedBooks.count)/20 本"){
                if books.isEmpty{ContentUnavailableView("书架暂无书籍",systemImage:"book.closed")}
                ForEach(books){book in
                    Button{
                        if selectedBooks.contains(book.id){selectedBooks.remove(book.id)}else if selectedBooks.count<20{selectedBooks.insert(book.id)}
                    }label:{ReaderChoiceRow(title:book.title,symbol:"book.closed",selected:selectedBooks.contains(book.id),subtitle:book.author)}
                        .buttonStyle(.plain).disabled(!selectedBooks.contains(book.id) && selectedBooks.count>=20)
                }
            }
        }.navigationTitle("书架授权").readerThemedNavigation()
    }
    private var serviceHelp:some View{
        List{
            Section("连接"){
                Text("服务只允许本机客户端连接。启动后使用显示的地址和临时令牌；离开页面或切到后台时停止。")
                Text("没有选择资料时，只提供聚合数量；不提供写入操作。")
            }
            Section("授权内容"){
                Text("书源与订阅的完整配置可能含有私密字段，只选择可以分享的项目。不会读取 Keychain 登录会话。")
                Text("书架资料包含目录、阅读进度、笔记与书籍地址。正文需要单独开启共享。")
            }
            Section("接口"){
                Text("GET /getBookSources · /getBookshelf · /getChapterList · /getBookContent · POST /mcp").font(.footnote.monospaced()).textSelection(.enabled)
            }
        }.navigationTitle("使用说明").readerThemedNavigation()
    }
    private func start(){
        guard !loading else{return};loading=true
        Task{@MainActor in
            defer{loading=false}
            do{
                let docs=try await repository.load(),allBooks=try await repository.libraryBooks()
                guard scene == .active,visible else{return}
                let shared=docs.filter{doc in selected.contains(doc.id) && candidates.contains(doc)}
                guard shared.count==selected.count else{service.status="来源已变更，请重新选择授权";return}
                let sharedBooks=allBooks.filter{selectedBooks.contains($0.id) && books.contains($0)}
                guard sharedBooks.count==selectedBooks.count else{service.status="书籍已变更，请重新选择授权";return}
                var chapters:[String:[ChapterRecord]]=[:]
                var content:[String:[Int:String]]=[:]
                for book in sharedBooks{
                    let list=try await repository.libraryChapters(bookID:book.id);guard list.count<=5000 else{service.status="目录过大，无法共享此书";return};chapters[book.id]=list
                    if shareContent,let chapter=list.first(where:{$0.index==book.chapterIndex}){
                        let text:String?
                        if let edit=book.chapterEdits[chapter.url]{text=edit.text}
                        else if book.isLocalBook{text=try await repository.localChapterText(bookID:book.id,url:chapter.url)}
                        else{text=try await repository.offlineChapter(bookID:book.id,url:chapter.url)?.text}
                        if let text,text.utf8.count<=128*1024{content[book.id]=[chapter.index:text]}
                    }
                }
                guard scene == .active,visible else{return}
                service.start(LocalReaderSnapshot(sources:docs.filter{$0.kind == .book}.count,feeds:docs.filter{$0.kind == .rss}.count,books:allBooks.count,sharedSources:shared,sharedBooks:sharedBooks,sharedChapters:chapters,sharedContent:content))
            }catch{service.stop();service.status="读取授权资料失败，请重试"}
        }
    }
}
