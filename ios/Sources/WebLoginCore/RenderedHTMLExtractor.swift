// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import WebKit

/// The caller owns the trusted WebView; this only reads its rendered DOM.
@MainActor public enum RenderedHTMLExtractor {
    public static func extract(from webView:WKWebView) async throws->String {
        let value=try await webView.evaluateJavaScript("""
        (() => { const html=document.documentElement?.outerHTML ?? "";
          return html.length <= 524288 ? html : null; })()
        """,in:nil,contentWorld:.defaultClient)
        guard let html=value as? String,html.utf8.count<=512*1024 else { throw WebLoginError.limit }
        return html
    }
}
