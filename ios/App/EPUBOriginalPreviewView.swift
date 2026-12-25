// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Combine
import WebKit
import LocalBookCore
import StorageCore

@MainActor struct EPUBOriginalPreviewView:View{
    let bookID:String
    let repository:SourceRepository
    @State private var preview:EPUBOriginalPreview?
    @StateObject private var navigation=EPUBPreviewNavigation()
    @State private var error=""
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            VStack(spacing:8){
                if let preview,let url=preview.url(for:navigation.index){
                    HStack{
                        Button{navigation.web?.goBack()}label:{Image(systemName:"arrow.uturn.backward").frame(width:44,height:44)}
                            .accessibilityLabel("返回上次浏览位置").accessibilityIdentifier("epub.back")
                            .disabled(!navigation.canGoBack)
                        Button("上一节"){navigation.index-=1}.disabled(navigation.index==0)
                        Spacer()
                        Text("\(navigation.index+1) / \(preview.pages.count)").font(.caption.monospacedDigit())
                        Spacer()
                        Button("下一节"){navigation.index+=1}.disabled(navigation.index+1>=preview.pages.count)
                    }.padding(.horizontal)
                    if let warning=navigation.warning{Text(warning).font(.caption).foregroundStyle(.secondary)}
                    OriginalEPUBWebView(preview:preview,url:url,navigation:navigation)
                        .overlay {
                            if navigation.loading && navigation.warning == nil {
                                ProgressView("正在排版").allowsHitTesting(false)
                            }
                        }
                }else if !error.isEmpty{ContentUnavailableView(error,systemImage:"book.closed")}
                else{ProgressView("读取原 EPUB")}
            }.navigationTitle("原版排版预览").readerThemedNavigation().toolbar(.hidden,for:.tabBar).toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}.accessibilityIdentifier("epub.done")}}
        }.task{
            do{
                guard let data=try await repository.originalEPUB(bookID:bookID) else{throw EPUBError.invalid}
                let result=try await Task.detached(priority:.userInitiated){try EPUBOriginalPreview(data:data)}.value
                try Task.checkCancellation();preview=result
            }catch{self.error="原文件不存在、格式不支持或超限"}
        }
    }
}
@MainActor private final class EPUBPreviewNavigation:ObservableObject {
    @Published var index=0
    @Published var canGoBack=false
    @Published var loading=true
    @Published var warning:String?
    weak var web:WKWebView?
}
private struct OriginalEPUBWebView:UIViewRepresentable{
    let preview:EPUBOriginalPreview
    let url:URL
    let navigation:EPUBPreviewNavigation
    func makeCoordinator()->Coordinator{Coordinator(preview:preview,navigation:navigation)}
    func makeUIView(context:Context)->WKWebView{
        let cfg=WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript=false
        cfg.preferences.javaScriptCanOpenWindowsAutomatically=false
        cfg.setURLSchemeHandler(context.coordinator,forURLScheme:EPUBOriginalPreview.scheme)
        let web=WKWebView(frame:.zero,configuration:cfg);web.navigationDelegate=context.coordinator
        context.coordinator.observe(web)
        return web
    }
    func updateUIView(_ web:WKWebView,context:Context){
        guard context.coordinator.requested != url else{return}
        context.coordinator.requested=url
        // Fail closed until external request blocking has compiled.
        let c=context.coordinator
        if c.ready{web.load(URLRequest(url:url));return}
        guard !c.compiling else{return};c.compiling=true
        let rules=["http","https","file","ftp","ws","wss"].map{["trigger":["url-filter":"^"+$0+":"],"action":["type":"block"]]}
        guard let data=try? JSONSerialization.data(withJSONObject:rules),let json=String(data:data,encoding:.utf8) else{
            Task{@MainActor in c.navigation.warning="无法启用离线限制，未加载原书"}
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier:c.ruleID,encodedContentRuleList:json){list,_ in
            guard c.requested != nil else{return}
            guard let list else{c.navigation.warning="无法启用离线限制，未加载原书";return}
            web.configuration.userContentController.add(list);c.ready=true
            if let requested=c.requested{web.load(URLRequest(url:requested))}
        }
    }
    static func dismantleUIView(_ web:WKWebView,coordinator:Coordinator){
        coordinator.observers.removeAll()
        web.stopLoading();web.navigationDelegate=nil;coordinator.requested=nil
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier:coordinator.ruleID){_ in}
    }
    @MainActor final class Coordinator:NSObject,WKNavigationDelegate,WKURLSchemeHandler{
        let preview:EPUBOriginalPreview
        let navigation:EPUBPreviewNavigation
        var observers=Set<AnyCancellable>()
        let ruleID="reader-epub-preview-"+UUID().uuidString
        var requested:URL?
        var ready=false,compiling=false
        init(preview:EPUBOriginalPreview,navigation:EPUBPreviewNavigation){self.preview=preview;self.navigation=navigation}
        func observe(_ web:WKWebView){
            navigation.web=web
            // Same-document fragment changes need not produce didFinish.
            web.publisher(for:\.canGoBack).receive(on:DispatchQueue.main).sink{[weak self] value in
                self?.navigation.canGoBack=value
            }.store(in:&observers)
            web.publisher(for:\.url).receive(on:DispatchQueue.main).sink{[weak self,weak web] url in
                guard let self,let url,web?.url==url,let index=preview.pageIndex(for:url) else{return}
                // Keep the fragment in WebKit. Reloading the bare section here
                // would lose both its target and native back-scroll restoration.
                requested=preview.url(for:index)
                navigation.index=index
                navigation.warning=nil
            }.store(in:&observers)
        }
        func webView(_ webView:WKWebView,start urlSchemeTask:any WKURLSchemeTask){
            guard let url=urlSchemeTask.request.url,let resource=preview.resource(url) else{urlSchemeTask.didFailWithError(URLError(.resourceUnavailable));return}
            let response=URLResponse(url:url,mimeType:resource.mime,expectedContentLength:resource.data.count,textEncodingName:resource.mime.hasPrefix("text/") ? "utf-8":nil)
            urlSchemeTask.didReceive(response);urlSchemeTask.didReceive(resource.data);urlSchemeTask.didFinish()
        }
        func webView(_ webView:WKWebView,stop urlSchemeTask:any WKURLSchemeTask){}
        func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!){
            self.navigation.loading=true
        }
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
            self.navigation.loading=false
        }
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView){
            navigation.loading=false
            navigation.warning="排版进程已停止，请重新打开原书"
        }
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
            guard ready,action.targetFrame?.isMainFrame==true,!action.shouldPerformDownload,
                  let destination=action.request.url,preview.pageIndex(for:destination) != nil,
                  action.navigationType == .linkActivated || action.navigationType == .backForward || destination==requested
            else{
                if action.navigationType == .linkActivated {navigation.warning="仅可打开本书目录内的页面和注释"}
                decisionHandler(.cancel);return
            }
            navigation.warning=nil
            decisionHandler(.allow)
        }
        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){
            self.navigation.loading=webView.isLoading
            if (error as NSError).code != NSURLErrorCancelled {self.navigation.warning="无法显示本节排版，请尝试其他章节"}
        }
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){
            self.navigation.loading=webView.isLoading
            if (error as NSError).code != NSURLErrorCancelled {self.navigation.warning="无法读取本节资源，请尝试其他章节"}
        }
    }
}
