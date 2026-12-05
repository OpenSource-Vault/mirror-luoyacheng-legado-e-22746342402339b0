import SwiftUI
import WebKit
import WebLoginCore

@MainActor struct WebLoginView:View {
    let policy:LoginPolicy
    let registry:LoginRegistry
    @State private var session:WebLoginSession?
    @State private var approved=false
    @State private var error:String?
    @State private var busy=false
    var body:some View {
        Group {
            if let session { BrowserPanel(session:session) }
            else {
                Form {
                    Section("登录来源") {
                        Text(policy.origin.display).textSelection(.enabled)
                        Text("仅在你确认这是可信书源时打开。登录在独立网页中进行，不自动填写密码，不执行导入脚本。跨站登录、第三方资源可能被阻止。").font(.footnote)
                        Toggle("我确认此网站可信",isOn:$approved)
                        Button("打开独立登录网页",action:openLogin).disabled(!approved || busy)
                    }
                    Section {
                        Button("清除本地登录会话",role:.destructive) {
                            busy=true
                            Task { @MainActor in
                                defer{busy=false}
                                do { try await registry.clear(policy);error="已清除本地会话；不代表网站服务器退出登录。" }
                                catch { self.error="清除失败" }
                            }
                        }.disabled(busy)
                    }
                }
            }
        }.navigationTitle("书源登录").navigationBarTitleDisplayMode(.inline)
        .onDisappear { session?.close();session=nil;approved=false }
        .alert("书源登录",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})) { Button("确定"){error=nil} } message:{Text(error ?? "")}
    }
    private func openLogin(){
        guard approved,!busy,session==nil else{return}
        do{
            let approvedPolicy=try registry.authorize(policy)
            session=WebLoginSession(policy:approvedPolicy,registry:registry)
        }catch{
            self.error="授权失败"
        }
    }
}
@MainActor private struct BrowserPanel:View {
    @ObservedObject var session:WebLoginSession
    @State private var persist=false
    @State private var busy=false
    @State private var message=""
    var body:some View {
        VStack(spacing:0) {
            VStack(alignment:.leading,spacing:6) {
                Text(session.policy.origin.display).font(.subheadline).fontWeight(.medium)
                Text(session.status).font(.caption).foregroundStyle(.secondary)
                if session.loading { ProgressView() }
            }.frame(maxWidth:.infinity,alignment:.leading).padding()
            WebSurface(webView:session.webView)
            VStack(alignment:.leading,spacing:8) {
                Toggle("将未过期的持久 Cookie 保存至 Keychain",isOn:$persist).font(.footnote)
                Text("默认仅保留本次应用会话；关闭持久化会清除旧的本地持久 Cookie。").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("确认并保存会话") {
                        busy=true
                        Task { @MainActor in
                            defer{busy=false}
                            do { try await session.saveLogin(persist:persist);message="本地会话已保存" }
                            catch { message="保存失败：请确认网站已经登录且存在符合范围的 Cookie。" }
                        }
                    }.buttonStyle(.borderedProminent)
                    Button("检测渲染内容") {
                        busy=true
                        Task { @MainActor in
                            defer{busy=false}
                            do { let html=try await session.snapshotHTML();message="已提取 \(html.utf8.count) 字节 HTML（不显示登录页面内容）" }
                            catch { message="提取失败或内容超出限制" }
                        }
                    }.buttonStyle(.bordered)
                }.disabled(!session.ready || busy)
                if !message.isEmpty { Text(message).font(.caption) }
            }.padding()
        }.task {
            do { try await session.start() }
            catch { message="独立会话初始化失败，请返回后重试。" }
        }
    }
}
private struct WebSurface:UIViewRepresentable {
    let webView:WKWebView
    func makeUIView(context:Context)->WKWebView { webView }
    func updateUIView(_ uiView:WKWebView,context:Context) {}
}
