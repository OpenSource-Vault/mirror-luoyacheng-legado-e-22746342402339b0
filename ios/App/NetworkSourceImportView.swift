// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SourceCore
import StorageCore
import NetworkCore

/// Download and inspect JSON before any persistent write. Only the user-entered
/// HTTPS origin, no cookies, auth headers, script execution or cross-origin redirects.
@MainActor struct NetworkSourceImportView:View {
    let repository:SourceRepository
    var initialAddress:String=""
    var passphrase:SourceSharePassphrase.Value?=nil
    var originalKind:SourceKind?=nil
    var initialManifest:[String]=[]
    let onSave:(ManagedImportResult)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var address=""
    @State private var preview:[SourceDocument]=[]
    @State private var originalPreview:ImportPreviewTarget?
    @State private var completedPreview:ManagedImportResult?
    @State private var initialized=false
    @State private var pendingManifest:[String]=[]
    @State private var confirmManifest=false
    @State private var replace=false
    @State private var work:Task<Void,Never>?
    @State private var saving=false
    @State private var error:String?
    var body:some View{
        NavigationStack{
            Form{
                Section("在线书源 JSON 地址"){
                    TextEditor(text:$address).frame(minHeight:80).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .disabled(work != nil || saving || passphrase != nil)
                        .onChange(of:address){_,_ in preview=[];originalPreview=nil;pendingManifest=[]}
                    Button("获取并预览"){load()}.disabled(work != nil || saving || address.isEmpty)
                    if work != nil{Button("取消请求",role:.cancel){work?.cancel()}}
                    if let passphrase{Text("口令类型："+passphrase.kind.title+"；只导入匹配类型的 JSON。").font(.caption)}
                    Text("支持书源 JSON 和 sourceUrls 集合；集合地址确认后获取，不执行脚本。单文件及集合累计上限 32 MiB。").font(.caption)
                }
                
                if originalKind == nil,!preview.isEmpty{
                    Section("预览 · \(preview.count) 条"){
                        ForEach(Array(preview.prefix(50).enumerated()),id:\.offset){item in
                            VStack(alignment:.leading){Text(item.element.name);Text(item.element.url).font(.caption).lineLimit(1)}
                        }
                        if preview.count>50{Text("其余 \(preview.count-50) 条将在确认后一并导入").font(.caption)}
                    }
                    Toggle("覆盖已有同地址来源",isOn:$replace)
                    Button("确认导入 \(preview.count) 条"){save()}.disabled(saving || work != nil)
                }
            }.navigationTitle("网络导入")
                .sheet(item:$originalPreview,onDismiss:{
                    if let result=completedPreview{completedPreview=nil;onSave(result);dismiss()}
                }){target in OriginalSourceImportView(preview:target.preview,repository:repository){result in completedPreview=result}}
                .confirmationDialog("获取集合中的 \(pendingManifest.count) 个书源地址？",isPresented:$confirmManifest,titleVisibility:.visible){
                    Button("确定"){loadManifest()}
                    Button("取消",role:.cancel){pendingManifest=[]}
                }message:{Text("将依次访问集合列出的 HTTPS 地址，不发送 Cookie 或登录信息。")}
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(saving)}}
                .alert("导入失败",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        }.interactiveDismissDisabled(saving).onDisappear{work?.cancel()}
            .task{
                guard !initialized else{return};initialized=true
                if address.isEmpty{address=initialAddress}
                if !initialManifest.isEmpty{
                    do{
                        for url in initialManifest{_ = try importRequest(url)}
                        pendingManifest=initialManifest;confirmManifest=true
                    }catch{self.error="集合包含不支持的地址："+error.localizedDescription}
                }
            }
    }
    private func load(){
        let raw=address.trimmingCharacters(in:.whitespacesAndNewlines)
        if let passphrase,passphrase.isExpired() || passphrase.url != raw || passphrase.kind.sourceKind==nil{error="口令已过期、地址改变或类型暂不支持";return}
        guard !raw.isEmpty,raw.utf8.count<=32*1024*1024 else{error="请输入书源 JSON 或有效 HTTPS 地址";return}
        preview=[];originalPreview=nil
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let data:Data
                if raw.hasPrefix("{") || raw.hasPrefix("["){data=Data(raw.utf8)}
                else{data=try await download(raw)}
                let payload=try await Task.detached{try SourceImportPayload.decode(data)}.value
                let documents:[SourceDocument]
                switch payload{
                case .manifest(let urls):
                    guard passphrase==nil else{throw SourceEditError.invalid}
                    for url in urls{_ = try importRequest(url)}
                    pendingManifest=urls;confirmManifest=true;return
                case .documents(let rows):documents=rows
                }
                try Task.checkCancellation()
                let filtered=passphrase?.kind.sourceKind.map{kind in documents.filter{$0.kind==kind}} ?? documents
                guard !filtered.isEmpty else{throw SourceEditError.invalid}
                if let kind=originalKind{
                    originalPreview=ImportPreviewTarget(preview:try OriginalSourceImport(incoming:filtered,current:try await repository.load(),kind:kind))
                }else{preview=filtered}
            }catch is CancellationError{}catch{self.error="导入失败：\(error.localizedDescription)"}
        }
    }
    private func importRequest(_ raw:String)throws->SourceRequest{
        let marker="#requestWithoutUA"
        let noUA=raw.hasSuffix(marker)
        let address=noUA ? String(raw.dropLast(marker.count)):raw
        guard let url=URL(string:address),HTTPSOrigin(url) != nil else{throw NetworkError.invalidURL}
        return SourceRequest(url:url,headers:noUA ? ["User-Agent":"null"]:[:])
    }
    private func download(_ raw:String,limit:Int=32*1024*1024)async throws->Data{
        let request=try importRequest(raw)
        guard let origin=HTTPSOrigin(request.url),limit>0 else{throw NetworkError.invalidURL}
        let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:limit,loginOrigin:origin)
        let grants=SourceAuthorizationStore(maxRequests:1,maxConcurrent:1,maxReceivedBytes:limit)
        let sourceID="import:"+UUID().uuidString
        let lease=try grants.grant(sourceKey:sourceID,origin:origin,expiresAt:Date().addingTimeInterval(120))
        let context=try AuthorizedRequestContext(sourceID:sourceID,origin:origin,lease:lease,issuer:grants,capability:.page)
        let response=try await SourceRequestExecutor.execute(request,context:context,client:client,responseLimit:limit)
        guard origin.allows(response.url) else{throw NetworkError.invalidURL}
        return response.data
    }
    private func loadManifest(){
        let addresses=pendingManifest;pendingManifest=[]
        guard !addresses.isEmpty,work == nil else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                var documents:[SourceDocument]=[]
                var remaining=32*1024*1024
                for address in addresses{
                    try Task.checkCancellation()
                    let data=try await download(address,limit:remaining)
                    remaining-=data.count
                    let batch=try await Task.detached{try SourceCodec.decode(data)}.value
                    documents.append(contentsOf:batch)
                }
                try Task.checkCancellation()
                let kind=originalKind ?? .book
                originalPreview=ImportPreviewTarget(preview:try OriginalSourceImport(incoming:documents,current:try await repository.load(),kind:kind))
            }catch is CancellationError{}catch{self.error="集合导入失败：\(error.localizedDescription)"}
        }
    }
    private func save(){
        guard !preview.isEmpty,!saving else{return}
        if let passphrase,passphrase.isExpired(){error="分享口令已过期";return}
        let docs=preview,mode:SourceImportMode=replace ? .replaceExisting:.keepExisting
        saving=true
        Task{@MainActor in
            defer{saving=false}
            do{onSave(try await repository.importPreview(docs,mode:mode));dismiss()}
            catch{self.error="保存失败，未确认导入成功。"}
        }
    }
}
