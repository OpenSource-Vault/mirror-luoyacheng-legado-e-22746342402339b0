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
    private var invalidationTask:Task<Void,Never>?
    private var expiryTask:Task<Void,Never>?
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
        guard let lease=policy.authorization,lease.isIssued(by:registry.authorizationStore),policy.isAuthorized else{throw WebLoginError.denied}
        let events=lease.generationInvalidations()
        invalidationTask=Task{@MainActor [weak self] in
            for await _ in events{
                guard !Task.isCancelled else{return}
                self?.close();return
            }
        }
        expiryTask=Task{@MainActor [weak self] in
            do{try await Task.sleep(nanoseconds:UInt64(max(0,lease.expiresAt.timeIntervalSinceNow)*1_000_000_000))}
            catch{return}
            self?.close()
        }
        started=true;loading=true;status="初始化独立会话"
        do {
            let rules=try policy.contentRules()
            let compiled:WKContentRuleList=try await withCheckedThrowingContinuation { continuation in
                WKContentRuleListStore.default().compileContentRuleList(forIdentifier:ruleID,encodedContentRuleList:rules) { list,error in
                    if let list { continuation.resume(returning:list) }
                    else { continuation.resume(throwing:error ?? WebLoginError.ruleCompilation) }
                }
            }
            if closed || Task.isCancelled {
                WKContentRuleListStore.default().removeContentRuleList(forIdentifier:ruleID) { _ in }
                throw WebLoginError.closed
            }
            webView.configuration.userContentController.add(compiled)
            let cookies=try await registry.cookies(for:policy)
            for cookie in cookies {
                guard !closed else { throw WebLoginError.closed }
                guard policy.isAuthorized else{throw WebLoginError.denied}
                let store=webView.configuration.websiteDataStore.httpCookieStore
                await store.setCookie(cookie)
                // The asynchronous write may finish after close() cleared the jar.
                if closed || !policy.isAuthorized || Task.isCancelled{
                    await store.deleteCookie(cookie)
                    throw WebLoginError.denied
                }
            }
            guard !closed else { throw WebLoginError.closed }
            try Task.checkCancellation()
            guard policy.isAuthorized else{throw WebLoginError.denied}
            webView.load(URLRequest(url:policy.loginURL))
        } catch {
            close()
            status="初始化失败或授权失效"
            throw error
        }
    }
    public func snapshotHTML() async throws->String {
        let current=generation
        guard !closed,ready,!webView.isLoading,policy.permits(webView.url,hasTargetFrame:true) else { throw WebLoginError.notReady }
        // Fixed bundled expression in isolated content world. No caller-provided JS.
        let html=try await RenderedHTMLExtractor.extract(from:webView)
        guard !closed,ready,current==generation,policy.permits(webView.url,hasTargetFrame:true) else { throw WebLoginError.notReady }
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
        guard !closed,policy.isAuthorized else{throw WebLoginError.denied}
        status="已保存本地会话，网站登录状态由用户确认"
    }
    public func close() {
        guard !closed else { return }
        closed=true;generation+=1;ready=false;loading=false
        invalidationTask?.cancel();invalidationTask=nil
        expiryTask?.cancel();expiryTask=nil
        webView.stopLoading()
        // Keep delegates and content rules attached until the view is released.
        // Replace the page with a blank document, instead of removing restrictions
        // while its script could still run.
        webView.loadHTMLString("",baseURL:nil)
        let dataStore=webView.configuration.websiteDataStore
        // Non-persistent data store belongs exclusively to this session.
        dataStore.removeData(ofTypes:WKWebsiteDataStore.allWebsiteDataTypes(),modifiedSince:.distantPast){}
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier:ruleID) { _ in }
        status="会话已关闭"
    }
    public func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        if closed {
            decisionHandler(navigationAction.targetFrame?.isMainFrame==true && navigationAction.request.url?.absoluteString=="about:blank" ? .allow : .cancel)
            return
        }
        guard policy.permits(navigationAction.request.url,hasTargetFrame:navigationAction.targetFrame != nil),
              !navigationAction.shouldPerformDownload else {
            status="已阻止未授权的导航或下载";decisionHandler(.cancel);return
        }
        if navigationAction.targetFrame?.isMainFrame==true { generation+=1;ready=false }
        decisionHandler(.allow)
    }
    public func webView(_ webView:WKWebView,decidePolicyFor navigationResponse:WKNavigationResponse,decisionHandler:@escaping (WKNavigationResponsePolicy)->Void) {
        if closed {
            decisionHandler(navigationResponse.isForMainFrame && navigationResponse.response.url?.absoluteString=="about:blank" ? .allow : .cancel)
            return
        }
        decisionHandler(policy.permits(navigationResponse.response.url,hasTargetFrame:true) && navigationResponse.canShowMIMEType ? .allow : .cancel)
    }
    public func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!) { guard !closed else { return };generation+=1;ready=false;loading=true;status="网页加载中" }
    public func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) { guard !closed else { return };loading=false;ready = !closed && policy.permits(webView.url,hasTargetFrame:true);status=ready ? "网页已加载，请确认网站状态" : "网页来源不受支持" }
    public func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) { guard !closed else { return };ready=false;loading=false;status="网页加载失败" }
    public func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) { guard !closed else{return};ready=false;loading=false;status="网页加载失败或导航被阻止" }
    public func webViewWebContentProcessDidTerminate(_ webView:WKWebView) { guard !closed else { return };generation+=1;ready=false;loading=false;status="网页进程已结束，请重新打开" }
    public func webView(_ webView:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,for navigationAction:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView? { nil }
}
