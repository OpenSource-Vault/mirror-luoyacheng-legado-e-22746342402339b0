// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import WebKit
import LocalBookCore
import StorageCore

@MainActor struct EPUBOriginalPreviewView:View{
    let bookID:String
    let repository:SourceRepository
    @State private var preview:EPUBOriginalPreview?
    @State private var index=0
    @State private var error=""
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            VStack(spacing:8){
                if let preview,let url=preview.url(for:index){
                    HStack{Button("上一节"){index-=1}.disabled(index==0);Spacer();Text("\(index+1) / \(preview.pages.count)").font(.caption);Spacer();Button("下一节"){index+=1}.disabled(index+1>=preview.pages.count)}.padding(.horizontal)
                    OriginalEPUBWebView(preview:preview,url:url)
                }else if !error.isEmpty{ContentUnavailableView(error,systemImage:"book.closed")}
                else{ProgressView("读取原 EPUB")}
            }.navigationTitle("原版排版预览").readerThemedNavigation().toolbar(.hidden,for:.tabBar).toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }.task{
            do{
                guard let data=try await repository.originalEPUB(bookID:bookID) else{throw EPUBError.invalid}
                let result=try await Task.detached(priority:.userInitiated){try EPUBOriginalPreview(data:data)}.value
                try Task.checkCancellation();preview=result
            }catch{self.error="原文件不存在、格式不支持或超限"}
        }
    }
}
private struct OriginalEPUBWebView:UIViewRepresentable{
    let preview:EPUBOriginalPreview
    let url:URL
    func makeCoordinator()->Coordinator{Coordinator(preview:preview)}
    func makeUIView(context:Context)->WKWebView{
        let cfg=WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript=false
        cfg.preferences.javaScriptCanOpenWindowsAutomatically=false
        cfg.setURLSchemeHandler(context.coordinator,forURLScheme:EPUBOriginalPreview.scheme)
        let web=WKWebView(frame:.zero,configuration:cfg);web.navigationDelegate=context.coordinator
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
        guard let data=try? JSONSerialization.data(withJSONObject:rules),let json=String(data:data,encoding:.utf8) else{return}
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier:c.ruleID,encodedContentRuleList:json){list,_ in
            guard let list else{return}
            web.configuration.userContentController.add(list);c.ready=true
            if let requested=c.requested{web.load(URLRequest(url:requested))}
        }
    }
    static func dismantleUIView(_ web:WKWebView,coordinator:Coordinator){
        web.stopLoading();web.navigationDelegate=nil;coordinator.requested=nil
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier:coordinator.ruleID){_ in}
    }
    final class Coordinator:NSObject,WKNavigationDelegate,WKURLSchemeHandler{
        let preview:EPUBOriginalPreview
        let ruleID="reader-epub-preview-"+UUID().uuidString
        var requested:URL?
        var ready=false,compiling=false
        init(preview:EPUBOriginalPreview){self.preview=preview}
        func webView(_ webView:WKWebView,start urlSchemeTask:any WKURLSchemeTask){
            guard let url=urlSchemeTask.request.url,let resource=preview.resource(url) else{urlSchemeTask.didFailWithError(URLError(.resourceUnavailable));return}
            let response=URLResponse(url:url,mimeType:resource.mime,expectedContentLength:resource.data.count,textEncodingName:resource.mime.hasPrefix("text/") ? "utf-8":nil)
            urlSchemeTask.didReceive(response);urlSchemeTask.didReceive(resource.data);urlSchemeTask.didFinish()
        }
        func webView(_ webView:WKWebView,stop urlSchemeTask:any WKURLSchemeTask){}
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
            let allowed=action.targetFrame?.isMainFrame==true && action.request.url==requested && !action.shouldPerformDownload
            decisionHandler(allowed ? .allow:.cancel)
        }
    }
}
