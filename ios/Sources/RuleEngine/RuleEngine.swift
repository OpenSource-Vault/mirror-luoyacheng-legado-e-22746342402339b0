// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import Kanna

public enum RuleError: Error, LocalizedError, Equatable {
    case unsupported(String), malformed(String), limitExceeded
    public var errorDescription: String? {
        switch self {
        case .unsupported(let value): return "暂不支持的规则：\(value)"
        case .malformed(let value): return "规则格式错误：\(value)"
        case .limitExceeded: return "规则或输入超过限制"
        }
    }
}

public enum RuleMode: String, Sendable { case automatic, css, xpath, jsonPath, regex }

/// Initial offline evaluator; never executes JS or performs network requests.
public struct RuleEngine: Sendable {
    public init() {}
    public func strings(_ rule: String, in input: String, mode: RuleMode = .automatic, baseURL: URL? = nil, resolveURLs: Bool = false) throws -> [String] {
        guard input.utf8.count <= 2 * 1024 * 1024, rule.utf8.count <= 8192 else { throw RuleError.limitExceeded }
        let trimmed = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        // Script/template/variable evaluation is explicitly deferred.
        let lower = trimmed.lowercased()
        guard !lower.contains("@js:"), !lower.contains("<js>"), !lower.contains("@get:"), !lower.contains("@put:"), !lower.contains("{{") else {
            throw RuleError.unsupported("JavaScript / 变量")
        }
        let pieces = try RuleSyntax.split(trimmed, tokens: ["##"])
        guard pieces.parts.count <= 3 else { throw RuleError.unsupported("首次匹配替换 ###") }
        let expression = pieces.parts[0]
        let (selectedMode, body) = identify(expression, mode: mode, input: input)
        let split = selectedMode == .regex ? (parts: [body], separator: Optional<String>.none) : try RuleSyntax.split(body, tokens: ["&&", "||", "%%"])
        var lists: [[String]] = []
        for branch in split.parts {
            guard !branch.isEmpty || pieces.parts.count > 1 else { throw RuleError.malformed("空规则分支") }
            let (branchMode, content) = identify(branch, mode: selectedMode, input: input)
            let values = branch.isEmpty ? [input] : try evaluate(content, in: input, mode: branchMode)
            if !values.isEmpty {
                lists.append(values)
                if split.separator == "||" { break }
            }
        }
        var values: [String] = []
        if split.separator == "%%", let first = lists.first {
            for index in first.indices { for list in lists where index < list.count { values.append(list[index]) } }
        } else { values = lists.flatMap { $0 } }
        guard values.count <= 10000 else { throw RuleError.limitExceeded }
        if pieces.parts.count > 1 {
            guard !pieces.parts[1].isEmpty else { throw RuleError.malformed("空替换正则") }
            let rx = try NSRegularExpression(pattern: pieces.parts[1])
            let replacement = pieces.parts.count == 3 ? pieces.parts[2] : ""
            values = values.map { rx.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: replacement) }
        }
        if resolveURLs {
            var seen = Set<String>()
            values = values.compactMap { value in
                let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty, let url = URL(string: raw, relativeTo: baseURL)?.absoluteURL,
                      let scheme = url.scheme?.lowercased(), ["https","http"].contains(scheme), url.host != nil,
                      url.user == nil, url.password == nil, seen.insert(url.absoluteString).inserted else { return nil }
                return url.absoluteString
            }
        }
        return values
    }
    private func identify(_ text: String, mode: RuleMode, input: String) -> (RuleMode, String) {
        for (prefix, value) in [("@css:", RuleMode.css),("@xpath:", .xpath),("@json:", .jsonPath),("@regex:", .regex)] where text.lowercased().hasPrefix(prefix) {
            return (value, String(text.dropFirst(prefix.count)))
        }
        if mode != .automatic { return (mode, text) }
        if text.hasPrefix(":") { return (.regex, String(text.dropFirst())) }
        if text.hasPrefix("//") || text.hasPrefix("./") { return (.xpath, text) }
        if text.hasPrefix("$") { return (.jsonPath, text) }
        return (.css, text)
    }
    private func evaluate(_ rule: String, in input: String, mode: RuleMode) throws -> [String] {
        switch mode {
        case .regex:
            let rx = try NSRegularExpression(pattern: rule)
            let results = rx.matches(in: input, range: NSRange(input.startIndex..., in: input))
            return try results.prefix(10001).map { result in
                guard let range = Range(result.range, in: input) else { throw RuleError.malformed("regex range") }
                return String(input[range])
            }
        case .jsonPath: return try JSONPathSubset.evaluate(rule, input: input)
        case .css, .xpath:
            // Never load external XML resources or expand DTD entities.
            let doc: any Kanna.XMLDocument
            if input.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<?xml") {
                guard !input.lowercased().contains("<!doctype"), !input.lowercased().contains("<!entity") else { throw RuleError.unsupported("XML DTD") }
                doc = try Kanna.XML(xml: input, encoding: .utf8, option: .xmlParseUseLibxml([.NONET, .NOERROR, .NOWARNING]))
            } else {
                doc = try Kanna.HTML(html: input, encoding: .utf8, option: .htmlParseUseLibxml([.RECOVER, .NONET, .NOERROR, .NOWARNING]))
            }
            if mode == .xpath {
                let result = doc.xpath(rule)
                switch result {
                case .String(let text): return [text]
                case .Bool(let value): return [String(value)]
                case .Number(let value): return [String(value)]
                case .NodeSet(let nodes): return nodes.compactMap { $0.text }
                case .none: return []
                }
            }
            let (selector, field) = try CSSRule.parse(rule)
            let nodes = doc.css(selector)
            return nodes.compactMap { node in
                switch field {
                case "text": return node.text?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                case "html": return node.innerHTML
                case "outerHtml": return node.toHTML
                default: return node[field]
                }
            }
        case .automatic: throw RuleError.malformed("未识别类型")
        }
    }
}

enum RuleSyntax {
    static func split(_ text: String, tokens: [String]) throws -> (parts: [String], separator: String?) {
        var index = text.startIndex
        var start = index
        var stack: [Character] = []
        var quote: Character?
        var escaped = false
        var separator: String?
        var parts: [String] = []
        while index < text.endIndex {
            let c = text[index]
            if escaped { escaped = false }
            else if c == "\\" { escaped = true }
            else if let active = quote { if c == active { quote = nil } }
            else if !stack.isEmpty && (c == "'" || c == "\"") { quote = c }
            else if c == "[" || c == "(" || c == "{" { stack.append(c == "[" ? "]" : c == "(" ? ")" : "}") }
            else if c == stack.last { stack.removeLast() }
            else if stack.isEmpty, let token = tokens.first(where: { text[index...].hasPrefix($0) }) {
                if let separator, separator != token { throw RuleError.unsupported("混合组合操作符") }
                separator = token
                parts.append(String(text[start..<index]))
                index = text.index(index, offsetBy: token.count)
                start = index
                continue
            }
            index = text.index(after: index)
        }
        guard quote == nil, stack.isEmpty else { throw RuleError.malformed("未闭合括号或引号") }
        parts.append(String(text[start...]))
        return (parts, separator)
    }
}

enum CSSRule {
    static func parse(_ rule: String) throws -> (String, String) {
        let components = try RuleSyntax.split(rule, tokens: ["@"]).parts
        if components.count == 1 {
            if components[0] == "text" || components[0] == "html" { return ("body", components[0]) }
            return (try legacySelector(components[0]), "text")
        }
        guard let field = components.last, !field.isEmpty else { throw RuleError.malformed("CSS 输出字段") }
        guard field != "ownText", field != "all" else { throw RuleError.unsupported(field) }
        let selector = try components.dropLast().map { try legacySelector($0) }.joined(separator: " ")
        return (selector, field)
    }
    private static func legacySelector(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw RuleError.malformed("空 CSS 选择器") }
        if value.hasPrefix("class.") { return "." + value.dropFirst(6) }
        if value.hasPrefix("id.") { return "#" + value.dropFirst(3) }
        if value.hasPrefix("tag.") { return String(value.dropFirst(4)) }
        if value.hasPrefix("text.") || value.hasPrefix("children") { throw RuleError.unsupported(value) }
        return value
    }
}
