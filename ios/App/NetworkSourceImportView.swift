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
    let onSave:(ManagedImportResult)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var address=""
    @State private var preview:[SourceDocument]=[]
    @State private var originalPreview:OriginalSourceImport?
    @State private var showOriginalPreview=false
    @State private var replace=false
    @State private var work:Task<Void,Never>?
    @State private var saving=false
    @State private var error:String?
    var body:some View{
        NavigationStack{
            Form{
                Section("在线书源 JSON 地址"){
                    TextField("https://",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .disabled(work != nil || saving || passphrase != nil)
                        .onChange(of:address){_,_ in preview=[]}
                    Button("获取并预览"){load()}.disabled(work != nil || saving || address.isEmpty)
                    if work != nil{Button("取消请求",role:.cancel){work?.cancel()}}
                    if let passphrase{Text("口令类型："+passphrase.kind.title+"；只导入匹配类型的 JSON。").font(.caption)}
                    Text("仅访问明确输入的 HTTPS 地址；不运行脚本，拒绝跨站重定向。单次最多 8 MiB。").font(.caption)
                }
                if originalKind != nil,let originalPreview{Button("导入书源（\(originalPreview.rows.count) 条）"){showOriginalPreview=true}}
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
                .sheet(isPresented:$showOriginalPreview){if let originalPreview{OriginalSourceImportView(preview:originalPreview,repository:repository){result in onSave(result);dismiss()}}}
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(saving)}}
                .alert("导入失败",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        }.interactiveDismissDisabled(saving).onDisappear{work?.cancel()}
            .task{if address.isEmpty{address=initialAddress}}
    }
    private func load(){
        let raw=address.trimmingCharacters(in:.whitespacesAndNewlines)
        if let passphrase,passphrase.isExpired() || passphrase.url != raw || passphrase.kind.sourceKind==nil{error="口令已过期、地址改变或类型暂不支持";return}
        guard raw.utf8.count<=8192,let url=URL(string:raw),let origin=HTTPSOrigin(url) else{error="请输入有效 HTTPS 地址";return}
        preview=[];originalPreview=nil
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:8*1024*1024,loginOrigin:origin)
                let response=try await client.perform(SourceRequest(url:url))
                guard origin.allows(response.url) else{throw NetworkError.invalidURL}
                let documents=try await Task.detached{try SourceCodec.decode(response.data)}.value
                try Task.checkCancellation()
                let filtered=passphrase?.kind.sourceKind.map{kind in documents.filter{$0.kind==kind}} ?? documents
                guard !filtered.isEmpty else{throw SourceEditError.invalid}
                if let kind=originalKind{
                    originalPreview=try OriginalSourceImport(incoming:filtered,current:try await repository.load(),kind:kind)
                    showOriginalPreview=true
                }else{preview=filtered}
            }catch is CancellationError{}catch{self.error="无法读取有效书源 JSON；请检查地址、权限和格式。"}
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
