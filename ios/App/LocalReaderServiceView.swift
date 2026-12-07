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
    var body:some View{
        Form{
            Section("本机 Web / MCP"){
                Text(service.status)
                if service.token.isEmpty{Button("启动只读服务"){confirm=true}.disabled(loading)}
                else{
                    Text("http://127.0.0.1:18765/mcp").textSelection(.enabled)
                    Text("Bearer "+service.token).font(.caption.monospaced()).textSelection(.enabled)
                    Text("GET /getBookSources · /getBookshelf · /getChapterList · /getBookContent · POST /mcp").font(.caption)
                    Button("停止服务",role:.destructive){service.stop()}
                }
                Text("仅监听本机回环地址，临时令牌、最多4连接、请求16 KiB、连接5秒。默认仅返回聚合数量。离开页面或切后台停止，不提供局域网控制或写操作。").font(.caption)
            }
            if service.token.isEmpty{Section("可选书源及 RSS 授权（最多50条）"){
                Text("选中的书源完整 JSON 可能包含私密字段或密钥。只选择确定可以分享的书源。Keychain 登录会话不会读取。").font(.caption)
                ForEach(candidates){source in Toggle(source.name,isOn:Binding(get:{selected.contains(source.id)},set:{value in if value,selected.count<50{selected.insert(source.id)}else if !value{selected.remove(source.id)}}))}
            }
            Section("可选书架授权（最多20本）"){
                Text("允许读取所选书籍的完整书架定义与目录，可能包含阅读进度、笔记及书籍地址；不读取登录凭证。默认不读取正文；下方可单独授权已保存正文。").font(.caption)
                Toggle("同时授权已保存的当前章正文",isOn:$shareContent)
                ForEach(books){book in Toggle(book.title,isOn:Binding(get:{selectedBooks.contains(book.id)},set:{value in if value,selectedBooks.count<20{selectedBooks.insert(book.id)}else if !value{selectedBooks.remove(book.id)}}))}
            }
            }
        }.navigationTitle("Web 服务").readerThemedNavigation()
        .confirmationDialog("启动本机只读服务？",isPresented:$confirm){Button("启动"){start()}}message:{Text("本次授权 \(selected.count) 条来源、\(selectedBooks.count) 本书籍的完整定义和目录。当前章正文授权：\(shareContent ? "是":"否")。持有临时令牌的本机客户端可读取。")}
        .task{visible=true;if let docs=try? await repository.load(){candidates=Array(docs.prefix(500))};if let values=try? await repository.libraryBooks(){books=Array(values.prefix(500))}}
        .onChange(of:scene){_,value in if value != .active{service.stop()}}
        .onDisappear{visible=false;selected=[];selectedBooks=[];service.stop()}
    }
    private func start(){
        guard !loading else{return};loading=true
        Task{@MainActor in
            defer{loading=false}
            do{
                let docs=try await repository.load(),allBooks=try await repository.libraryBooks()
                guard scene == .active,visible else{return}
                let shared=docs.filter{doc in selected.contains(doc.id) && candidates.contains(doc)}
                guard shared.count==selected.count else{return}
                let sharedBooks=allBooks.filter{selectedBooks.contains($0.id) && books.contains($0)}
                guard sharedBooks.count==selectedBooks.count else{return}
                var chapters:[String:[ChapterRecord]]=[:]
                var content:[String:[Int:String]]=[:]
                for book in sharedBooks{
                    let list=try await repository.libraryChapters(bookID:book.id);guard list.count<=5000 else{return};chapters[book.id]=list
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
            }catch{service.stop()}
        }
    }
}
