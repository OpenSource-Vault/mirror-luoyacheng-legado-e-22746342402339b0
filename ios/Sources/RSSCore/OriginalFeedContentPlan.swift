// SPDX-License-Identifier: GPL-3.0-only
// Rss.getContentAwait: evaluate ruleContent against article link response, not list item.
import Foundation
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import RuleEngine
import ContentCore

public struct OriginalFeedContentPlan:Sendable{
    let source:SourceDocument
    let article:FeedArticle
    let permission:SearchPermission
    let request:SourceRequest
    let rule:String
    public init(source:SourceDocument,article:FeedArticle,allowScript:Bool=false,authorization:SourceAuthorizationLease?=nil)throws{
        guard source.kind == .rss,source.enabled,source.id==article.sourceID,let base=URL(string:source.url),let origin=HTTPSOrigin(base),let link=article.link.flatMap(FeedArticle.externalURL),origin.allows(link),let rule=source.fields["ruleContent"]?.string,!rule.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw SearchFailure.permission}
        // Never ignore source-specific URL filters or injection rules.
        for key in ["contentWhitelist","contentBlacklist","injectJs","shouldOverrideUrlLoading","loginUrl","loginCheckJs"]{
            if let value=source.fields[key],value != .null,value != .string(""){throw SearchFailure.unsupported}
        }
        let grant=SearchPermission(sourceID:source.id,origin:origin,authorization:authorization).grantingScript(allowScript)
        try OnlineRuleSession.validate(rule,list:false,permission:grant)
        self.source=source;self.article=article;self.rule=rule;self.permission=grant
        request=try StaticPageRequest.validate(SourceRequest(url:link),source:source,permission:grant)
    }
    public func load(using transport:any BookPageTransport)async throws->String{
        guard permission.allows(request) else{throw SearchFailure.permission}
        let response=try await transport.fetchPage(request,source:source,permission:permission)
        guard permission.allows(request) else{throw SearchFailure.permission}
        try Task.checkCancellation()
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let text=try response.text()
        guard text.utf8.count<=512*1024,!text.contains("\0"),!text.uppercased().contains("<!ENTITY") else{throw SearchFailure.limit}
        let values=try await OnlineRuleSession(source:source,permission:permission).strings(rule,in:text,baseURL:response.url)
        let raw=values.joined(separator:"\n")
        let body=raw.contains("<") && raw.contains(">") ? try PlainChapterText.fromHTML(raw):PlainChapterText.normalize(raw)
        guard !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,body.utf8.count<=64*1024 else{throw SearchFailure.limit}
        guard permission.allows(request) else{throw SearchFailure.permission}
        return body
    }
}
