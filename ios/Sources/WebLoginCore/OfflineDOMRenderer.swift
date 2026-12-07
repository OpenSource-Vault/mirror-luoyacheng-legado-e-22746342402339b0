// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import WebKit

/// Render only a previously authorized HTTP response. No second page request,
/// shared cookies, native message handlers, external resources or challenge bypass.
/// The caller must explicitly grant imported JavaScript execution.
@MainActor public final class OfflineDOMRenderer:NSObject,WKNavigationDelegate,WKUIDelegate{
    private let view:WKWebView
    private let ruleID="reader-offline-dom-"+UUID().uuidString
    private var continuation:CheckedContinuation<String,Error>?
    private var timeout:Task<Void,Never>?
    private var capture:Task<Void,Never>?
    private var navigation:WKNavigation?
    private var script=""
    private var started=false
    private var completed=false
    private override init(){
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically=false
        config.defaultWebpagePreferences.allowsContentJavaScript=true
        view=WKWebView(frame:CGRect(x:0,y:0,width:800,height:600),configuration:config)
        super.init()
        view.navigationDelegate=self;view.uiDelegate=self
    }
    public static func render(html:String,script:String)async throws->String{
        guard !html.isEmpty,html.utf8.count<=512*1024,script.utf8.count<=32*1024,!script.contains("\0") else{throw WebLoginError.limit}
        let renderer=OfflineDOMRenderer()
        return try await renderer.run(html:html,script:script)
    }
    private func run(html:String,script:String)async throws->String{
        try Task.checkCancellation()
        self.script=script
        // Block every external URL at the WebKit request layer; CSP also
        // denies fetch, XHR, workers, form submission, frames and media.
        // WebKit supports a restricted regex grammar (no alternation).
        // Compile one anchored scheme per rule; keep the deny policy intact.
        let rules = try String(decoding: JSONSerialization.data(withJSONObject:
            ["http","https","file","ftp","ws","wss"].map { scheme in
                ["trigger":["url-filter":"^"+scheme+":"],"action":["type":"block"]]
            }), as: UTF8.self)
        let list:WKContentRuleList=try await withCheckedThrowingContinuation{continuation in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier:ruleID,encodedContentRuleList:rules){list,error in
                if let list{continuation.resume(returning:list)}
                else{continuation.resume(throwing:error ?? WebLoginError.ruleCompilation)}
            }
        }
        defer{WKContentRuleListStore.default().removeContentRuleList(forIdentifier:ruleID){_ in}}
        try Task.checkCancellation()
        view.configuration.userContentController.add(list)
        // Place policy before all untrusted markup; never provide a network base
        // URL. In-document JavaScript is allowed only in this isolated renderer.
        let csp="<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'; frame-src 'none'; object-src 'none'; worker-src 'none'\">"
        return try await withTaskCancellationHandler(operation:{
            try await withCheckedThrowingContinuation{continuation in
                self.continuation=continuation
                if Task.isCancelled{finish(.failure(CancellationError()));return}
                timeout=Task{[weak self] in
                    do{try await Task.sleep(nanoseconds:8_000_000_000)}catch{return}
                    self?.finish(.failure(WebLoginError.notReady))
                }
                started=true
                navigation=view.loadHTMLString(csp+html,baseURL:nil)
                if navigation==nil{finish(.failure(WebLoginError.notReady))}
            }
        },onCancel:{
            Task{@MainActor [weak self] in self?.finish(.failure(CancellationError()))}
        })
    }
    private func finish(_ result:Result<String,Error>){
        guard !completed else{return}
        completed=true;timeout?.cancel();capture?.cancel()
        view.stopLoading()
        view.navigationDelegate=nil;view.uiDelegate=nil
        let waiter=continuation;continuation=nil
        waiter?.resume(with:result)
    }
    public func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        // The initial loadHTMLString uses about:blank. No other navigation,
        // target=_blank, custom schemes, or downloadable payloads are allowed.
        let allowed=started && !completed && action.targetFrame?.isMainFrame==true &&
            action.request.url?.absoluteString=="about:blank" && !action.shouldPerformDownload
        decisionHandler(allowed ? .allow:.cancel)
    }
    public func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
        guard !completed,navigation===self.navigation,capture==nil else{return}
        capture=Task{[weak self] in
            guard let self else{return}
            do{
                try await Task.sleep(nanoseconds:100_000_000)
                try Task.checkCancellation()
                if !self.script.isEmpty{
                    // Separate client world: no app/native bridges or credentials.
                    // The result is ignored; extract the resulting DOM only.
                    _=try await self.view.callAsyncJavaScript("await Promise.resolve(eval(code)); return null;",arguments:["code":self.script],in:nil,contentWorld:.defaultClient)
                }
                let html=try await RenderedHTMLExtractor.extract(from:self.view)
                try Task.checkCancellation()
                guard !html.isEmpty else{throw WebLoginError.notReady}
                self.finish(.success(html))
            }catch is CancellationError{self.finish(.failure(CancellationError()))}catch{self.finish(.failure(WebLoginError.notReady))}
        }
    }
    public func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){if navigation===self.navigation{finish(.failure(WebLoginError.notReady))}}
    public func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){if navigation===self.navigation{finish(.failure(WebLoginError.notReady))}}
    public func webViewWebContentProcessDidTerminate(_ webView:WKWebView){finish(.failure(WebLoginError.notReady))}
    public func webView(_ webView:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,for navigationAction:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView?{nil}
}
