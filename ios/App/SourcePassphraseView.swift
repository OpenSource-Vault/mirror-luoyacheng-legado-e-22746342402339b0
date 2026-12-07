// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SourceCore
import StorageCore
import NetworkCore

@MainActor struct SourcePassphraseView:View{
    let repository:SourceRepository
    let kind:SourceKind
    let onSave:(ManagedImportResult)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var raw=""
    @State private var decoded:SourceSharePassphrase.Value?
    @State private var address=""
    @State private var days=0
    @State private var output=""
    @State private var message=""
    var body:some View{
        NavigationStack{
            Form{
                Section("导入口令"){
                    TextEditor(text:$raw).frame(minHeight:100).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("解析口令"){decode()}.disabled(raw.isEmpty)
                    if let decoded{preview(decoded)}
                    Text("只在手动确认后下载 HTTPS JSON，不自动读取剪贴板或运行脚本。").font(.caption)
                }
                Section("生成分享口令"){
                    TextField("已有公开 JSON 地址",text:$address).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Picker("有效期",selection:$days){Text("不限").tag(0);Text("1 天").tag(1);Text("7 天").tag(7);Text("30 天").tag(30);Text("365 天").tag(365)}
                    Button("生成 \(kind == .book ? "书源":"订阅源")口令"){encode()}
                    if !output.isEmpty{Text(output).textSelection(.enabled);ShareLink(item:output)}
                    Text("口令仅编码已存在的链接，不上传本地书源，不加密地址；有效期不是服务器访问控制。请勿分享含私密令牌的链接。").font(.caption)
                }
                if !message.isEmpty{Text(message).font(.caption)}
            }.navigationTitle("分享口令").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
                .onChange(of:raw){_,_ in decoded=nil}
                .onChange(of:address){_,_ in output=""}
                .onChange(of:days){_,_ in output=""}
        }
    }
    @ViewBuilder private func preview(_ value:SourceSharePassphrase.Value)->some View{
        LabeledContent("类型",value:value.kind.title)
        Text(value.url).font(.caption).textSelection(.enabled)
        if value.expiresAt==0{Text("长期有效").font(.caption)}
        else{Text(Date(timeIntervalSince1970:Double(value.expiresAt)/1000),style:.date).font(.caption)}
        if value.kind.sourceKind != nil,let url=URL(string:value.url),HTTPSOrigin(url) != nil{
            NavigationLink("获取并预览网络来源"){
                NetworkSourceImportView(repository:repository,initialAddress:value.url,passphrase:value){result in onSave(result);dismiss()}
            }
        }else{Text("此类型或非 HTTPS 地址暂不支持下载导入").font(.caption)}
    }
    private func decode(){
        decoded=nil;message=""
        do{decoded=try SourceSharePassphrase.decode(raw)}
        catch SourceSharePassphrase.Failure.expired{message="口令已过期"}
        catch{message="口令格式无效"}
    }
    private func encode(){
        output="";message=""
        let url=address.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let parsed=URL(string:url),HTTPSOrigin(parsed) != nil else{message="请输入有效 HTTPS 地址";return}
        do{output=try SourceSharePassphrase.encode(url:url,kind:kind == .book ? .book:.rss,expiryDays:days)}
        catch{message="地址包含不能安全编码的字符"}
    }
}
