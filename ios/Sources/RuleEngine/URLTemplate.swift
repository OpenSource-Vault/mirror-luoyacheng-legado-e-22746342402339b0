// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Literal key/page substitution only. No JavaScript or arbitrary request options.
public enum URLTemplate {
    public static func resolve(_ template: String, key: String, page: Int, baseURL: URL? = nil,encodedKey:String?=nil) throws -> URL {
        guard page > 0, template.utf8.count <= 8192, key.utf8.count <= 4096 else { throw RuleError.limitExceeded }
        var allowed = CharacterSet.alphanumerics
        allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let encoded = key.addingPercentEncoding(withAllowedCharacters: allowed) else { throw RuleError.malformed("key encoding") }
        let value = template.replacingOccurrences(of: "{{key}}", with: encodedKey ?? encoded).replacingOccurrences(of: "{{page}}", with: String(page))
        guard !value.contains("{{"), !value.contains("}}"), !value.contains(",{"), !value.lowercased().contains("@js:") else { throw RuleError.unsupported("动态 URL / 请求选项") }
        guard let url = URL(string: value, relativeTo: baseURL)?.absoluteURL, let scheme = url.scheme?.lowercased(),
              ["https","http"].contains(scheme), url.host != nil, url.user == nil, url.password == nil else { throw RuleError.malformed("HTTP(S) URL") }
        return url
    }
}
