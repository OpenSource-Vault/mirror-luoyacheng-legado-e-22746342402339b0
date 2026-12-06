// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import NetworkCore

/// Explicit, anonymous, origin-locked download. Parsing and saving remain in
/// the normal TXT/EPUB import previews; no automatic file execution.
@MainActor struct RemoteBookFileSection:View{
    let extensionName:String
    let maxBytes:Int
    let onDownloaded:(Data,String)async->Void
    @State private var address=""
    @State private var confirm=false
    @State private var work:Task<Void,Never>?
    @State private var message=""
    var body:some View{
        Section("网络文件"){
            TextField("HTTPS "+extensionName.uppercased()+" 文件链接",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(work != nil)
            if work != nil{Button("取消下载",role:.cancel){work?.cancel()};ProgressView()}
            else{Button("下载并预览"){confirm=true}.disabled(address.isEmpty)}
            Text("仅下载你有权访问的同源 HTTPS 文件，不发送登录凭据，不自动导入。最大 \(maxBytes/1024/1024) MiB。").font(.caption)
            if !message.isEmpty{Text(message).font(.caption)}
        }
        .confirmationDialog("下载该网络文件？",isPresented:$confirm){Button("下载"){download()}}
        .onDisappear{work?.cancel()}
    }
    private func download(){
        guard work==nil else{return}
        let raw=address.trimmingCharacters(in:.whitespacesAndNewlines)
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard raw.utf8.count<=8192,let url=URL(string:raw),let origin=HTTPSOrigin(url),
                      url.fragment==nil,url.pathExtension.lowercased()==extensionName else{throw NetworkError.invalidURL}
                let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:maxBytes,loginOrigin:origin)
                let grants=SourceAuthorizationStore(maxRequests:1,maxConcurrent:1)
                let sourceID="file:"+UUID().uuidString
                let lease=try grants.grant(sourceKey:sourceID,origin:origin,expiresAt:Date().addingTimeInterval(120))
                let context=try AuthorizedRequestContext(sourceID:sourceID,origin:origin,lease:lease,issuer:grants,capability:.page)
                let response=try await SourceRequestExecutor.execute(SourceRequest(url:url),context:context,client:client)
                guard origin.allows(response.url),response.status==200,!response.data.isEmpty,response.data.count<=maxBytes else{throw NetworkError.invalidResponse}
                let mime=response.contentType?.lowercased() ?? ""
                if extensionName=="txt",mime.contains("text/html") || mime.contains("application/json"){throw NetworkError.invalidResponse}
                if extensionName=="epub",!response.data.starts(with:[0x50,0x4b,0x03,0x04]){throw NetworkError.invalidResponse}
                try Task.checkCancellation()
                await onDownloaded(response.data,url.deletingPathExtension().lastPathComponent)
                message="文件已交给导入预览，请检查内容"
            }catch is CancellationError{message="已取消"}catch{message="下载失败：地址、文件类型或容量不支持"}
        }
    }
}
