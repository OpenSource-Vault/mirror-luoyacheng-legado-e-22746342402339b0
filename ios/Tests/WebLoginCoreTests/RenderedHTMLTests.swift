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
    @MainActor func testOfflineDOMWaitsForReturnedPromise()async throws{
        let html="<html><body><p id='content'>before</p></body></html>"
        let script="new Promise(resolve => setTimeout(() => { document.getElementById('content').textContent='after'; resolve(); }, 150))"
        let rendered=try await OfflineDOMRenderer.render(html:html,script:script)
        XCTAssertTrue(rendered.contains(">after</p>"))
    }
    @MainActor func testOfflineDOMRejectsInvalidInput() async throws {
        for (html,script) in [("",""),("<p>text</p>","\0"),(String(repeating:"a",count:512*1024+1),""),("<p>text</p>",String(repeating:"a",count:32*1024+1))] {
            do {
                _=try await OfflineDOMRenderer.render(html:html,script:script)
                XCTFail("Invalid offline DOM input accepted")
            } catch { }
        }
    }
    @MainActor func testOfflineDOMCancellation() async throws {
        let task=Task { try await OfflineDOMRenderer.render(html:"<p>text</p>",script:"") }
        task.cancel()
        do { _=try await task.value; XCTFail("Cancelled renderer completed") }
        catch is CancellationError { }
        catch { XCTFail("Expected cancellation, got \(error)") }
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
