// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import WebKit
import Combine
import NetworkCore

/// WebKit is used only for explicit user-initiated browsing. No imported
/// JavaScript, native message handlers, file access, or automatic credential entry.
@MainActor public final class WebLoginSession:NSObject,ObservableObject,WKNavigationDelegate,WKUIDelegate {
    public let policy:LoginPolicy
    public let webView:WKWebView
    private let registry:LoginRegistry
    @Published public private(set) var ready=false
    @Published public private(set) var loading=false
    @Published public private(set) var status="等待授权"
    private var closed=false
    private var started=false
    private var generation=0
    private let ruleID="reader-login-"+UUID().uuidString
    public init(policy:LoginPolicy,registry:LoginRegistry) {
        self.policy=policy;self.registry=registry
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically=false
        config.defaultWebpagePreferences.allowsContentJavaScript=true
        webView=WKWebView(frame:.zero,configuration:config)
        super.init()
        webView.navigationDelegate=self
        webView.uiDelegate=self
    }
    public func start() async throws {
        guard !closed,!started else { throw WebLoginError.closed }
        started=true;loading=true;status="初始化独立会话"
        do {
            let rules=try policy.contentRules()
            let compiled:WKContentRuleList=try await withCheckedThrowingContinuation { continuation in
                WKContentRuleListStore.default().compileContentRuleList(forIdentifier:ruleID,encodedContentRuleList:rules) { list,error in
                    if let list { continuation.resume(returning:list) }
                    else { continuation.resume(throwing:error ?? WebLoginError.ruleCompilation) }
                }
            }
            try Task.checkCancellation()
            guard !closed else { throw WebLoginError.closed }
            webView.configuration.userContentController.add(compiled)
            let cookies=try await registry.cookies(for:policy)
            for cookie in cookies {
                guard !closed else { throw WebLoginError.closed }
                await webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
            }
            guard !closed else { throw WebLoginError.closed }
            try Task.checkCancellation()
            webView.load(URLRequest(url:policy.loginURL))
        } catch {
            loading=false;status="初始化失败"
            throw error
        }
    }
    public func snapshotHTML() async throws->String {
        let current=generation
        guard !closed,ready,!webView.isLoading,policy.permits(webView.url,hasTargetFrame:true) else { throw WebLoginError.notReady }
        // Fixed bundled expression in isolated content world. No caller-provided JS.
        let value=try await webView.evaluateJavaScript("""
        (() => { const html=document.documentElement?.outerHTML ?? "";
          return html.length <= 524288 ? html : null; })()
        """,in:nil,contentWorld:.defaultClient)
        guard !closed,ready,current==generation,policy.permits(webView.url,hasTargetFrame:true) else { throw WebLoginError.notReady }
        guard let html=value as? String,html.utf8.count<=512*1024 else { throw WebLoginError.limit }
        return html
    }
    public func saveLogin(persist:Bool) async throws {
        let current=generation
        guard !closed,ready,!webView.isLoading,policy.permits(webView.url,hasTargetFrame:true) else { throw WebLoginError.notReady }
        let cookies=await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        guard !closed,ready,current==generation,policy.permits(webView.url,hasTargetFrame:true) else { throw WebLoginError.notReady }
        let filtered=try policy.validatedCookies(cookies)
        guard !filtered.isEmpty else { throw WebLoginError.notReady }
        try await registry.save(filtered,for:policy,persist:persist)
        status="已保存本地会话，网站登录状态由用户确认"
    }
    public func close() {
        guard !closed else { return }
        closed=true;generation+=1;ready=false;loading=false
        webView.stopLoading()
        webView.navigationDelegate=nil;webView.uiDelegate=nil
        webView.configuration.userContentController.removeAllContentRuleLists()
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier:ruleID) { _ in }
        status="会话已关闭"
    }
    public func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        guard !closed,policy.permits(navigationAction.request.url,hasTargetFrame:navigationAction.targetFrame != nil),
              !navigationAction.shouldPerformDownload else {
            status="已阻止未授权的导航或下载";decisionHandler(.cancel);return
        }
        if navigationAction.targetFrame?.isMainFrame==true { generation+=1;ready=false }
        decisionHandler(.allow)
    }
    public func webView(_ webView:WKWebView,decidePolicyFor navigationResponse:WKNavigationResponse,decisionHandler:@escaping (WKNavigationResponsePolicy)->Void) {
        decisionHandler(!closed && policy.permits(navigationResponse.response.url,hasTargetFrame:true) && navigationResponse.canShowMIMEType ? .allow : .cancel)
    }
    public func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!) { generation+=1;ready=false;loading=true;status="网页加载中" }
    public func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) { loading=false;ready = !closed && policy.permits(webView.url,hasTargetFrame:true);status=ready ? "网页已加载，请确认网站状态" : "网页来源不受支持" }
    public func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) { ready=false;loading=false;status="网页加载失败" }
    public func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) { ready=false;loading=false;status="网页加载失败或导航被阻止" }
    public func webViewWebContentProcessDidTerminate(_ webView:WKWebView) { generation+=1;ready=false;loading=false;status="网页进程已结束，请重新打开" }
    public func webView(_ webView:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,for navigationAction:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView? { nil }
}
