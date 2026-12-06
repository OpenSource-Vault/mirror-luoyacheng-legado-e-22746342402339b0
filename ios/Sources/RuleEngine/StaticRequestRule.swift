// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore
import SigmaCore
import JavaCompat

/// Compiles a conservative subset of the Android AnalyzeUrl options into a request.
/// No network calls, no JS, and no silent fallback for unsupported options.
public enum StaticRequestRule {
    public static func compile(_ rule: String, key: String, page: Int, baseURL: URL? = nil) throws -> SourceRequest {
        guard rule.utf8.count <= 8192, key.utf8.count <= 4096, page > 0 else { throw RuleError.limitExceeded }
        let marker = try NSRegularExpression(pattern: #",\s*\{"#)
        let range = NSRange(rule.startIndex..., in: rule)
        let match = marker.firstMatch(in: rule, range: range).flatMap { Range($0.range, in: rule) }
        let urlPart = match.map { String(rule[..<$0.lowerBound]) } ?? rule
        var fields: [String: JSONValue] = [:]
        if let match {
            let options = "{" + rule[match.upperBound...]
            fields = try RequestOptions.decode(options)
        }
        let supported: Set<String> = ["method","headers","body","charset","webView","retry"]
        for name in fields.keys where !supported.contains(name) { throw RuleError.unsupported("URL option \(name)") }
        if let web = fields["webView"], web != .null, web != .bool(false), web != .string("false"), web != .string("") {
            throw RuleError.unsupported("webView")
        }
        let retry:Int
        switch fields["retry"] ?? .null{
        case .null:retry=0
        case .integer(let n):
            guard (0...2).contains(n) else{throw RuleError.unsupported("retry limit")}
            retry=Int(n)
        case .string(let s):
            guard let n=Int(s),(0...2).contains(n) else{throw RuleError.unsupported("retry limit")}
            retry=n
        default:throw RuleError.unsupported("retry")
        }
        let charset = fields["charset"]?.string
        let requestCharset=charset.flatMap{$0.isEmpty ? nil:$0} ?? "UTF-8"
        guard ["utf-8","utf8","gbk","gb2312","gb18030"].contains(requestCharset.lowercased()) else{throw RuleError.unsupported("请求编码")}
        let encodedKey=try JavaUtilities.bytes(key,charset:requestCharset).map{byte -> String in
            if (65...90).contains(byte)||(97...122).contains(byte)||(48...57).contains(byte)||[45,46,95,126].contains(byte){return String(UnicodeScalar(byte))}
            return String(format:"%%%02X",byte)
        }.joined()
        let selected = try selectPage(urlPart, page: page)
        let encodedURL=try encodeLegacyQuery(selected,charset:requestCharset)
        let url = try URLTemplate.resolve(encodedURL, key: key, page: page, baseURL: baseURL,encodedKey:encodedKey)
        let methodName = fields["method"]?.string?.uppercased() ?? "GET"
        guard let method = RequestMethod(rawValue: methodName) else { throw RuleError.unsupported("HTTP \(methodName)") }
        guard retry==0 || method == .get else{throw RuleError.unsupported("retry method")}
        var headers: [String:String] = [:]
        if let value = fields["headers"], value != .null {
            let headerFields: [String:JSONValue]
            switch value {
            case .object(let object): headerFields = object
            case .string(let json): headerFields = try RequestOptions.decode(json)
            default: throw RuleError.malformed("headers")
            }
            for (name,value) in headerFields {
                guard !name.isEmpty, let text = value.string else { throw RuleError.malformed("header \(name)") }
                let result = try substitute(text, key: key, page: page)
                guard !name.contains("\r"), !name.contains("\n"), !result.contains("\r"), !result.contains("\n") else { throw RuleError.malformed("header newline") }
                guard !["host","content-length","transfer-encoding","connection"].contains(name.lowercased()) else { throw RuleError.unsupported("header \(name)") }
                guard !headers.keys.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { throw RuleError.malformed("duplicate header \(name)") }
                headers[name] = result
            }
        }
        var body: Data?
        if let value = fields["body"], value != .null {
            guard method == .post else { throw RuleError.unsupported("非 POST 请求体") }
            let contentType = headers.first { $0.key.lowercased() == "content-type" }?.value.lowercased()
            switch value {
            case .object, .array:
                let transformed = try transform(value, key: key, page: page, depth: 0)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                body = try encoder.encode(transformed)
                if contentType == nil { headers["Content-Type"] = "application/json; charset=utf-8" }
            case .string(let text):
                if contentType == nil || contentType?.hasPrefix("application/x-www-form-urlencoded") == true {
                    let rawKey = try JavaUtilities.formEncode(key,charset:requestCharset)
                    let prepared = try substitute(text, key: rawKey, page: page)
                    // Form templates must be literal fields or pre-escaped values.
                    guard !prepared.contains("\r"), !prepared.contains("\n") else { throw RuleError.malformed("form") }
                    body = Data(try encodeLegacyLiteral(prepared,charset:requestCharset,spaceAsPlus:true).utf8)
                    if contentType == nil { headers["Content-Type"] = "application/x-www-form-urlencoded" }
                } else {
                    guard !text.contains("{{") else { throw RuleError.unsupported("字符串请求体动态变量，请使用 JSON 对象或表单") }
                    body = Data(text.utf8)
                }
            default: throw RuleError.malformed("body")
            }
        }
        return SourceRequest(url: url, method: method, headers: headers, body: body, charset: nil,retry:retry)
    }
    private static func encodeLegacyQuery(_ raw:String,charset:String)throws->String{
        guard !["utf-8","utf8"].contains(charset.lowercased()),let q=raw.firstIndex(of:"?") else{return raw}
        let tail=raw[raw.index(after:q)...]
        let end=tail.firstIndex(of:"#") ?? tail.endIndex
        return String(raw[...q]) + (try encodeLegacyLiteral(String(tail[..<end]),charset:charset,spaceAsPlus:false)) + String(tail[end...])
    }
    // Keep existing ASCII separators and already escaped bytes. Encode
    // non-ASCII literal query/form text with the selected legacy charset.
    private static func encodeLegacyLiteral(_ raw:String,charset:String,spaceAsPlus:Bool)throws->String{
        if ["utf-8","utf8"].contains(charset.lowercased()){return raw}
        var result=""
        for scalar in raw.unicodeScalars{
            if scalar.isASCII{
                result += scalar.value==32 ? (spaceAsPlus ? "+":"%20"):String(scalar)
            }else{
                result += try JavaUtilities.bytes(String(scalar),charset:charset).map{String(format:"%%%02X",$0)}.joined()
            }
            guard result.utf8.count<=64*1024 else{throw RuleError.limitExceeded}
        }
        return result
    }
    private static func formEncode(_ value: String) throws -> String {
        guard let result = value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) else { throw RuleError.malformed("form encoding") }
        return result.replacingOccurrences(of: "%20", with: "+")
    }
    private static func substitute(_ value: String, key: String, page: Int) throws -> String {
        let result = value.replacingOccurrences(of: "{{key}}", with: key).replacingOccurrences(of: "{{page}}", with: String(page))
        guard !result.contains("{{"), !result.contains("}}"), !result.lowercased().contains("@js:"), !result.lowercased().contains("<js>") else { throw RuleError.unsupported("动态变量") }
        return result
    }
    private static func selectPage(_ raw: String, page: Int) throws -> String {
        let rx = try NSRegularExpression(pattern: #"<([^<>]+)>"#)
        var result = raw
        for match in rx.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)).reversed() {
            guard let group = Range(match.range(at: 1), in: raw) else { throw RuleError.malformed("page") }
            let options = raw[group].split(separator: ",", omittingEmptySubsequences: false)
            guard !options.isEmpty, let full = Range(match.range, in: result) else { throw RuleError.malformed("page") }
            result.replaceSubrange(full, with: options[min(page-1,options.count-1)].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result
    }
    private static func transform(_ value: JSONValue, key: String, page: Int, depth: Int) throws -> JSONValue {
        guard depth < 32 else { throw RuleError.limitExceeded }
        switch value {
        case .string(let s): return .string(try substitute(s,key:key,page:page))
        case .array(let items): return .array(try items.map { try transform($0,key:key,page:page,depth:depth+1) })
        case .object(let fields): return .object(try fields.mapValues { try transform($0,key:key,page:page,depth:depth+1) })
        default: return value
        }
    }
}
