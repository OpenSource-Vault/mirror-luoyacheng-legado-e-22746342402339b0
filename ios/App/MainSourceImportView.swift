// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SourceCore
import StorageCore
import BookSearchCore
import NetworkCore

@MainActor struct MainSourceImportView:View{
    let repository:SourceRepository
    let onSave:(ManagedImportResult)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var raw=""
    @State private var address=""
    @State private var preview:SourceDocument?
    @State private var picking=false
    @State private var confirm=false
    @State private var busy=false
    @State private var replace=false
    @State private var error:String?
    var body:some View{
        NavigationStack{
            Form{
                Section("独立 JavaScript 书源"){
                    Button("选择 .js 文件"){picking=true}.disabled(busy)
                    TextField("HTTPS JS 文件地址",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
                    Button("下载源码（不执行）"){download()}.disabled(busy || address.isEmpty)
                    TextEditor(text:$raw).font(.system(.body,design:.monospaced)).frame(minHeight:200).autocorrectionDisabled().textInputAutocapitalization(.never).disabled(busy)
                    Text("仅在确认后离线执行配置提取，不能联网或访问文件、Cookie。当前仅支持小说 JS 源，导入默认停用。").font(.caption)
                    Button("解析并预览"){confirm=true}.disabled(busy || raw.isEmpty)
                }
                if let preview{
                    Section("导入预览"){
                        Text(preview.name);Text(preview.url).font(.caption)
                        Toggle("覆盖同地址书源",isOn:$replace).disabled(busy)
                        Button("确认保存（停用）"){save(preview)}.disabled(busy)
                    }
                }
            }.navigationTitle("导入 JS 书源")
                .onChange(of:raw){_,_ in preview=nil}
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(busy)}}
                .fileImporter(isPresented:$picking,allowedContentTypes:[UTType(filenameExtension:"js") ?? .plainText]){result in
                    do{
                        let url=try result.get()
                        let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
                        let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max
                        guard size<=128*1024 else{throw SourceEditError.invalid}
                        let data=try Data(contentsOf:url)
                        guard data.count<=128*1024,let text=String(data:data,encoding:.utf8) else{throw SourceEditError.invalid}
                        raw=text
                    }catch{self.error="无法读取 UTF-8 JS 文件或超过 128 KiB"}
                }
                .confirmationDialog("离线执行脚本以读取配置？",isPresented:$confirm,titleVisibility:.visible){Button("允许解析"){inspect()}}
                .alert("JS 书源",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        }.interactiveDismissDisabled(busy)
    }
    private func download(){
        let text=address.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.utf8.count<=8192,let url=URL(string:text),let origin=HTTPSOrigin(url) else{error="请输入有效 HTTPS 地址";return}
        busy=true;preview=nil
        Task{@MainActor in
            defer{busy=false}
            do{
                let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:128*1024,loginOrigin:origin)
                let response=try await client.perform(SourceRequest(url:url))
                guard origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=128*1024,let script=String(data:response.data,encoding:.utf8),!script.isEmpty,!script.contains("\0") else{throw SourceEditError.invalid}
                raw=script
            }catch{self.error="下载失败：仅支持同源 HTTPS 与 128 KiB 内 UTF-8 源码"}
        }
    }
    private func inspect(){
        let text=raw;preview=nil;busy=true
        Task{@MainActor in
            defer{busy=false}
            do{preview=try await MainSourceEngine.inspect(text)}
            catch{self.error="配置或必要函数无效，或使用了尚不支持的接口"}
        }
    }
    private func save(_ document:SourceDocument){
        busy=true;let mode:SourceImportMode=replace ? .replaceExisting:.keepExisting
        Task{@MainActor in
            defer{busy=false}
            do{onSave(try await repository.importPreview([document],mode:mode));dismiss()}
            catch{self.error="保存失败"}
        }
    }
}
