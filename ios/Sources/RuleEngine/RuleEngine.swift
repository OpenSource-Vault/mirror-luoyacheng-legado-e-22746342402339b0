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
    public static func validateOnlineJSONPath(_ expression:String)throws{try JSONPathSubset.validateOnline(expression)}
    public static func splitOnlineComposition(_ expression:String)throws->(parts:[String],separator:String?){try RuleSyntax.split(expression,tokens:["&&","||","%%"])}
    public func strings(_ rule: String, in input: String, mode: RuleMode = .automatic, baseURL: URL? = nil, resolveURLs: Bool = false) throws -> [String] {
        guard input.utf8.count <= 2 * 1024 * 1024, rule.utf8.count <= 8192 else { throw RuleError.limitExceeded }
        let trimmed = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        // Script/template/variable evaluation is explicitly deferred.
        let lower = trimmed.lowercased()
        guard !lower.contains("@js:"), !lower.contains("<js>"), !lower.contains("@get:"), !lower.contains("@put:"), !lower.contains("{{") else {
            throw RuleError.unsupported("JavaScript / 变量")
        }
        let firstOnly = trimmed.hasSuffix("###")
        let replacementRule = firstOnly ? String(trimmed.dropLast(3)) : trimmed
        let pieces = try RuleSyntax.split(replacementRule, tokens: ["##"])
        guard pieces.parts.count <= 3, !firstOnly || pieces.parts.count == 3 else { throw RuleError.malformed("替换规则") }
        let expression = pieces.parts[0]
        let (selectedMode, body) = identify(expression, mode: mode, input: input)
        let split = selectedMode == .regex ? (parts: [body], separator: Optional<String>.none) : try RuleSyntax.split(body, tokens: ["&&", "||", "%%"])
        var lists: [[String]] = []
        for branch in split.parts {
            guard !branch.isEmpty || pieces.parts.count > 1 else { throw RuleError.malformed("空规则分支") }
            let (branchMode, content) = identify(branch, mode: selectedMode, input: input)
            let values = branch.isEmpty ? [input] : try evaluate(content.trimmingCharacters(in: .whitespacesAndNewlines), in: input, mode: branchMode)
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
            values = values.map { value in
                let range = NSRange(value.startIndex..., in: value)
                if firstOnly {
                    guard let match = rx.firstMatch(in: value, range: range) else { return "" }
                    return rx.replacementString(for: match, in: value, offset: 0, template: replacement)
                }
                return rx.stringByReplacingMatches(in: value, range: range, withTemplate: replacement)
            }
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
    /// Extract list items as independent HTML fragments or JSON values; subsequent rules
    /// can evaluate each fragment. Not equivalent to retaining a live DOM parent context.
    public func elements(_ rule: String, in input: String) throws -> [String] {
        guard rule.utf8.count <= 8192, input.utf8.count <= 2 * 1024 * 1024 else { throw RuleError.limitExceeded }
        let (mode, expression) = identify(rule, mode: .automatic, input: input)
        if mode == .css {
            let parts = try RuleSyntax.split(expression, tokens: ["&&","||","%%"])
            let selector = parts.parts.map { $0 + "@outerHtml" }.joined(separator: parts.separator ?? "")
            return try strings("@CSS:" + selector, in: input)
        }
        if mode == .jsonPath { return try strings(rule, in: input) }
        if mode == .xpath {
            guard !expression.contains("&&"), !expression.contains("||"), !expression.contains("%%") else { throw RuleError.unsupported("XPath 节点组合") }
            guard !input.lowercased().contains("<!doctype"), !input.lowercased().contains("<!entity") else { throw RuleError.unsupported("XML DTD") }
            let doc = try Kanna.HTML(html: input, encoding: .utf8, option: .htmlParseUseLibxml([.RECOVER,.NONET,.NOERROR,.NOWARNING]))
            guard case .NodeSet(let nodes) = doc.xpath(expression) else { return [] }
            guard nodes.count <= 10000 else { throw RuleError.limitExceeded }
            return nodes.compactMap { $0.toHTML }
        }
        throw RuleError.unsupported("节点类型")
    }
    /// Original all-in-one regex list convention: intermediate matches are joined,
    /// final match returns group zero and all capture groups.
    public func regexGroups(_ rule: String, in input: String) throws -> [[String]] {
        guard rule.utf8.count <= 8192, input.utf8.count <= 2 * 1024 * 1024 else { throw RuleError.limitExceeded }
        let raw = rule.hasPrefix(":") ? String(rule.dropFirst()) : rule
        let stages = try RuleSyntax.split(raw, tokens: ["&&"]).parts
        guard !stages.isEmpty, stages.count <= 16, stages.allSatisfy({ !$0.isEmpty }) else { throw RuleError.malformed("regex stages") }
        var current = input
        for (index, stage) in stages.enumerated() {
            let regex = try NSRegularExpression(pattern: stage)
            let matches = regex.matches(in: current, range: NSRange(current.startIndex..., in: current))
            guard matches.count <= 10000 else { throw RuleError.limitExceeded }
            let text = current
            if index == stages.count - 1 {
                return matches.map { match in
                    (0..<match.numberOfRanges).map { group in
                        Range(match.range(at: group), in: text).map { String(text[$0]) } ?? ""
                    }
                }
            }
            current = matches.compactMap { Range($0.range, in: text).map { String(text[$0]) } }.joined()
        }
        return []
    }
    private func legacyValues(_ rule:String,document:any Kanna.XMLDocument)throws->[String]{
        let parts=try RuleSyntax.split(rule,tokens:["@"]).parts
        guard parts.count>=2,parts.count<=8,let field=parts.last,!field.isEmpty else{throw RuleError.malformed("选择器链")}
        var nodes=Array(document.css("body"))
        if nodes.isEmpty{nodes=Array(document.css("*")).prefix(1).map{$0}}
        for (i,part) in parts.dropLast().enumerated(){
            try Task.checkCancellation()
            let stage=try OriginalLegacySelector.parse(part)
            if i==0 && !stage.children{
                if (stage.selector.contains("[") || BoundedCSSAttributePath.needsAdvanced(stage.selector)),let xpath=try? BoundedCSSAttributePath.advancedPath(stage.selector){
                    if case .NodeSet(let selected)=document.xpath(xpath){nodes=stage.apply(Array(selected))}else{nodes=[]}
                }else{nodes=stage.apply(Array(document.css(stage.selector)))}
            }
            else{
                nodes=nodes.flatMap{node in
                    if stage.children{
                        if case .NodeSet(let selected)=node.xpath("./*"){return stage.apply(Array(selected))}
                        return []
                    }
                    if (stage.selector.contains("[") || BoundedCSSAttributePath.needsAdvanced(stage.selector)),let xpath=try? BoundedCSSAttributePath.advancedPath(stage.selector,relative:true){
                        if case .NodeSet(let selected)=node.xpath(xpath){return stage.apply(Array(selected))};return []
                    }
                    return stage.apply(Array(node.css(stage.selector)))
                }
            }
            guard nodes.count<=10000 else{throw RuleError.limitExceeded}
        }
        var seen=Set<String>()
        return nodes.compactMap{node in
            switch field{
            case "text":return node.text?.split(whereSeparator:\.isWhitespace).joined(separator:" ")
            case "html":return node.innerHTML
            case "outerHtml","all":return node.toHTML
            case "ownText","textNodes":
                if case .NodeSet(let children)=node.xpath("text()"){return children.compactMap{$0.text?.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}.joined(separator:field=="ownText" ? " ":"\n")}
                return nil
            default:guard let value=node[field],!value.isEmpty,seen.insert(value).inserted else{return nil};return value
            }
        }.filter{!$0.isEmpty}
    }
    private func identify(_ text: String, mode: RuleMode, input: String) -> (RuleMode, String) {
        for (prefix, value) in [("@css:", RuleMode.css),("@xpath:", .xpath),("@json:", .jsonPath),("@regex:", .regex)] where text.lowercased().hasPrefix(prefix) {
            return (value, String(text.dropFirst(prefix.count)))
        }
        if mode != .automatic { return (mode, text) }
        if text.hasPrefix(":") { return (.regex, String(text.dropFirst())) }
        if text.hasPrefix("//") || text.hasPrefix("./") { return (.xpath, text) }
        if text.hasPrefix("$") || text.contains("{$") { return (.jsonPath, text) }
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
        case .jsonPath:
            if rule.contains("{$"){return [try OriginalJSONTemplate.evaluate(rule,input:input)]}
            return try JSONPathSubset.evaluate(rule, input: input)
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
            if OriginalLegacySelector.needsLegacy(rule){return try legacyValues(rule,document:doc)}
            let (selector, field) = try CSSRule.parse(rule)
            let nodes = { 
                if (selector.contains("[") || BoundedCSSAttributePath.needsAdvanced(selector)),let xpath=try? BoundedCSSAttributePath.advancedPath(selector){
                    if case .NodeSet(let selected)=doc.xpath(xpath){return Array(selected)}
                    return []
                }
                return Array(doc.css(selector))
            }()
            if field=="all"{return [nodes.compactMap{$0.toHTML}.joined(separator:"\n")]}
            return nodes.compactMap { node in
                switch field {
                case "text": return node.text?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                case "html": return node.innerHTML
                case "outerHtml": return node.toHTML
                case "ownText","textNodes":
                    if case .NodeSet(let children)=node.xpath("text()"){let values=children.compactMap{$0.text?.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty};return values.isEmpty ? nil:values.joined(separator:field=="ownText" ? " ":"\n")}
                    return nil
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
            if ["text","html","ownText","textNodes","all","outerHtml"].contains(components[0]) { return ("body", components[0]) }
            return (try legacySelector(components[0]), "text")
        }
        guard let field = components.last, !field.isEmpty else { throw RuleError.malformed("CSS 输出字段") }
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
