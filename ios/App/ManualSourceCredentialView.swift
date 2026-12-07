// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import WebLoginCore

@MainActor struct ManualSourceCredentialView:View{
    let policy:LoginPolicy
    let registry:LoginRegistry
    @State private var kind:LoginCredentialKind = .bearer
    @State private var secret=""
    @State private var persist=false
    @State private var trusted=false
    @State private var configured=false
    @State private var busy=false
    @State private var confirm=false
    @State private var message=""
    var body:some View{
        Form{
            Section("授权来源"){
                Text(policy.origin.display).textSelection(.enabled)
                Text("仅输入你有权使用的网站令牌。启用此书源的登录会话后，令牌会发送至该 HTTPS 来源，不允许跨来源转发。不会交给书源脚本或导出。").font(.caption)
                Toggle("我确认来源可信并授权使用",isOn:$trusted)
            }
            Section("手动令牌"){
                Picker("类型",selection:$kind){
                    Text("Bearer Token").tag(LoginCredentialKind.bearer)
                    Text("X-API-Key").tag(LoginCredentialKind.apiKey)
                }
                SecureField("令牌（不含 Bearer 前缀）",text:$secret)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Toggle("存入本机 Keychain",isOn:$persist)
                Button("确认保存"){confirm=true}.disabled(!trusted || secret.isEmpty || busy)
                Text(configured ? "已配置（尚未验证服务器登录状态）":"未配置").font(.caption)
                Button("清除手动令牌",role:.destructive){clear()}.disabled(busy || !configured)
            }
            if !message.isEmpty{Section{Text(message).font(.caption)}}
        }.navigationTitle("手动认证令牌").readerThemedNavigation()
            .task{do{configured=try await registry.hasManualCredential(for:policy)}catch{message="无法读取配置状态"}}
            .confirmationDialog("允许该来源使用令牌？",isPresented:$confirm,titleVisibility:.visible){Button("保存"){save()}}
            .onDisappear{secret="";trusted=false}
    }
    private func save(){
        guard trusted,!busy else{return}
        busy=true
        let input=secret,selected=kind,keep=persist
        secret=""
        Task{@MainActor in
            defer{busy=false}
            do{try await registry.saveManualCredential(kind:selected,value:input,for:policy,persist:keep);configured=true;message="已保存；请在阅读或搜索中显式启用登录会话。"}
            catch{message="保存失败；请检查令牌格式。"}
        }
    }
    private func clear(){
        busy=true
        Task{@MainActor in
            defer{busy=false}
            do{try await registry.clearManualCredential(for:policy);configured=false;message="已清除本地令牌。"}
            catch{message="清除失败。"}
        }
    }
}
