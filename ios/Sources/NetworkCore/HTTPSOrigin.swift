// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Conservative login scope: DNS names, HTTPS default port, exact host only.
/// This is an authorization boundary, not a DNS resolution / IP firewall.
public struct HTTPSOrigin: Hashable, Sendable {
    public let host:String
    public init?(_ url:URL) {
        guard url.scheme?.lowercased()=="https",url.user==nil,url.password==nil,
              url.port==nil || url.port==443,let host=url.host?.lowercased(),host.utf8.count<=253 else { return nil }
        let labels=host.split(separator:".",omittingEmptySubsequences:false)
        let ascii=Set("abcdefghijklmnopqrstuvwxyz0123456789-".utf8)
        guard labels.count>=2,labels.allSatisfy({ !$0.isEmpty && $0.utf8.count<=63 && $0.first != "-" && $0.last != "-" && $0.utf8.allSatisfy{ascii.contains($0)} }),
              let last=labels.last,last != "local",last != "localhost",last.utf8.contains(where:{(97...122).contains($0)}) else { return nil }
        self.host=host
    }
    public var display:String { "https://"+host }
    public func allows(_ url:URL)->Bool { HTTPSOrigin(url)==self }
    public func accepts(_ cookie:HTTPCookie,now:Date=Date())->Bool {
        // Reject parent-domain and non-secure cookies rather than broadening their scope.
        cookie.domain.lowercased()==host && cookie.isSecure &&
        cookie.path.hasPrefix("/") && (cookie.expiresDate.map{$0>now} ?? true) &&
        cookie.name.utf8.count<=256 && cookie.value.utf8.count<=8192
    }
    public func filtered(_ cookies:[HTTPCookie],now:Date=Date())->[HTTPCookie] {
        cookies.filter{accepts($0,now:now)}
    }
}
