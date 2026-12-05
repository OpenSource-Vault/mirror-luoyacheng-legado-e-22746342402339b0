import XCTest
import WebKit
import WebLoginCore

@MainActor private final class OfflineNavigation:NSObject,WKNavigationDelegate {
    let completion:XCTestExpectation
    var failure:Error?
    init(_ completion:XCTestExpectation){self.completion=completion}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){completion.fulfill()}
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){failure=error;completion.fulfill()}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){failure=error;completion.fulfill()}
}
final class RenderedHTMLTests:XCTestCase {
    @MainActor func testIsolatedDOMRenderer()async throws{
        let html="<html><body><div id='content'>before</div><script>document.getElementById('content').textContent='inline';</script></body></html>"
        let result=try await OfflineDOMRenderer.render(html:html,script:"document.getElementById('content').textContent += '-rule';")
        XCTAssertTrue(result.contains(">inline-rule</div>"))
        XCTAssertFalse(result.contains(">before</div>"))
    }
    @MainActor func testLocalDynamicDOM() async throws {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view=WKWebView(frame:.zero,configuration:config)
        let finished=expectation(description:"Offline WebKit load")
        let delegate=OfflineNavigation(finished)
        view.navigationDelegate=delegate
        defer{view.stopLoading();view.navigationDelegate=nil}
        view.loadHTMLString("<html><body><div id='content'>before</div><script>document.getElementById('content').textContent='dynamic-result';</script></body></html>",baseURL:nil)
        await fulfillment(of:[finished],timeout:15)
        if let error=delegate.failure { throw error }
        let html=try await RenderedHTMLExtractor.extract(from:view)
        XCTAssertTrue(html.contains(">dynamic-result</div>"))
        XCTAssertFalse(html.contains(">before</div>"))
    }
}
