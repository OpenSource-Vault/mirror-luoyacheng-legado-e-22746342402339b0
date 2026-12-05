// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore
import SourceCore

public enum WebLoginError:Error,LocalizedError {
    case invalidURL,denied,notReady,limit,closed,ruleCompilation,cookieQuota
    public var errorDescription:String? {
        switch self {
        case .invalidURL:return "登录地址不受支持"
        case .denied:return "未授权的网页来源"
        case .notReady:return "网页尚未加载完成"
        case .limit:return "网页内容超过限制"
        case .closed:return "会话已经关闭"
        case .ruleCompilation:return "网页安全规则初始化失败"
        case .cookieQuota:return "登录 Cookie 超过限制"
        }
    }
}
public struct LoginPolicy:Sendable {
    public let sourceID:String
    public let origin:HTTPSOrigin
    public let loginURL:URL
    public let rate:RatePolicy?
    public let authorization:SourceAuthorizationLease?
    public init(sourceID:String,sourceURL:URL,loginURL:URL,rate:RatePolicy?=nil,authorization:SourceAuthorizationLease?=nil)throws {
        guard !sourceID.isEmpty,sourceID.utf8.count<=8192,!sourceID.contains("\0"),
              let origin=HTTPSOrigin(sourceURL),origin.allows(loginURL) else { throw WebLoginError.denied }
        self.sourceID=sourceID;self.origin=origin;self.loginURL=loginURL;self.rate=rate ?? RatePolicy(rule:"2/1000");self.authorization=authorization
        guard isAuthorized else{throw WebLoginError.denied}
    }
    public init(source:SourceDocument)throws {
        guard let base=URL(string:source.url),let raw=source.fields["loginUrl"]?.string,
              !raw.isEmpty,raw.utf8.count<=8192,!raw.contains("{{"),!raw.contains("}}"),
              !raw.lowercased().contains("@js:"),!raw.lowercased().contains("<js>"),
              !raw.contains(","),!raw.contains(where:{$0.isWhitespace || $0.isNewline || $0=="\0"}),
              let url=URL(string:raw,relativeTo:base)?.absoluteURL else { throw WebLoginError.invalidURL }
        try self.init(sourceID:source.id,sourceURL:base,loginURL:url,rate:RatePolicy(rule:source.fields["concurrentRate"]?.string))
    }
    /// Authentication transport may use a V2 script-created cookie session.
    /// Never reinterpret an arbitrary invalid static login URL as permission.
    public static func session(for source:SourceDocument)throws->LoginPolicy{
        if let policy=try? LoginPolicy(source:source){return policy}
        guard source.enabled,LoginFormContract.supportsScriptLogin(source),let base=URL(string:source.url) else{throw WebLoginError.invalidURL}
        _=try LoginFormContract.library(source)
        return try LoginPolicy(sourceID:source.id,sourceURL:base,loginURL:base,rate:RatePolicy(rule:source.fields["concurrentRate"]?.string))
    }
    public var isAuthorized:Bool{
        authorization.map{$0.sourceKey==sourceID && $0.allows(SourceRequest(url:loginURL),capability:.login)} ?? true
    }
    public func withAuthorization(_ lease:SourceAuthorizationLease?)throws->LoginPolicy{
        try LoginPolicy(sourceID:sourceID,sourceURL:loginURL,loginURL:loginURL,rate:rate,authorization:lease ?? authorization)
    }
    public func allows(_ request:SourceRequest)->Bool{
        isAuthorized && origin.allows(request.url) && (authorization?.allows(request,capability:.login) ?? true)
    }
    public var vaultID:String { "web-login:\(sourceID.utf8.count):\(sourceID):\(origin.host)" }
    /// Top-level and frame navigations must remain on the approved origin.
    public func permits(_ url:URL?,hasTargetFrame:Bool)->Bool {
        guard isAuthorized,hasTargetFrame,let url else { return false }
        return origin.allows(url)
    }
    /// Defense in depth for WebKit resource loads, not a general network firewall.
    public func contentRules()throws->String {
        let host=origin.host.replacingOccurrences(of:".",with:"\\.")
        let rules:[[String:[String:String]]]=[
            ["trigger":["url-filter":".*"],"action":["type":"block"]],
            ["trigger":["url-filter":"^https://"+host+"(:443)?/"],"action":["type":"ignore-previous-rules"]]
        ]
        return String(decoding:try JSONEncoder().encode(rules),as:UTF8.self)
    }
    public func validatedCookies(_ cookies:[HTTPCookie])throws->[HTTPCookie] {
        guard isAuthorized else{throw WebLoginError.denied}
        let filtered=origin.filtered(cookies)
        guard filtered.count<=128,
              filtered.reduce(0,{$0+$1.name.utf8.count+$1.value.utf8.count+$1.path.utf8.count})<=128*1024 else { throw WebLoginError.cookieQuota }
        return filtered
    }
}
