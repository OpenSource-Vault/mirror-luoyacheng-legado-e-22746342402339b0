// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore

enum JSONPathSubset {
    enum Step { case key(String), index(Int), wildcard }
    static func evaluate(_ expression: String, input: String) throws -> [String] {
        let root = try JSONDecoder().decode(JSONValue.self, from: Data(input.utf8))
        let steps = try parse(expression)
        var values = [root]
        for step in steps {
            var next: [JSONValue] = []
            for value in values {
                switch (step, value) {
                case (.key(let key), .object(let fields)):
                    if let child = fields[key] { next.append(child) }
                case (.index(let index), .array(let items)):
                    let i = index >= 0 ? index : items.count + index
                    if items.indices.contains(i) { next.append(items[i]) }
                case (.wildcard, .array(let items)): next.append(contentsOf: items)
                case (.wildcard, .object(let fields)): next.append(contentsOf: fields.keys.sorted().compactMap { fields[$0] })
                default: break
                }
                guard next.count <= 10000 else { throw RuleError.limitExceeded }
            }
            values = next
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try values.flatMap { value -> [JSONValue] in
            if case .array(let items) = value { return items }
            return [value]
        }.map { value in
            if case .string(let text) = value { return text }
            return String(decoding: try encoder.encode(value), as: UTF8.self)
        }
    }
    static func parse(_ expression: String) throws -> [Step] {
        guard expression.first == "$" else { throw RuleError.malformed("JSONPath 必须以 $ 开始") }
        var remaining = expression.dropFirst()
        var steps: [Step] = []
        while !remaining.isEmpty {
            guard steps.count < 128 else { throw RuleError.limitExceeded }
            if remaining.first == "." {
                remaining = remaining.dropFirst()
                let key = remaining.prefix { $0 != "." && $0 != "[" }
                guard !key.isEmpty else { throw RuleError.unsupported("递归 JSONPath") }
                if key == "*" { steps.append(.wildcard) }
                else {
                    guard !key.contains("]"), !key.contains("?"), !key.contains("(") else { throw RuleError.unsupported(String(key)) }
                    steps.append(.key(String(key)))
                }
                remaining = remaining.dropFirst(key.count)
            } else if remaining.first == "[" {
                remaining = remaining.dropFirst()
                guard let end = remaining.firstIndex(of: "]") else { throw RuleError.malformed("JSONPath bracket") }
                let token = remaining[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
                remaining = remaining[remaining.index(after: end)...]
                if token == "*" { steps.append(.wildcard) }
                else if let number = Int(token) { steps.append(.index(number)) }
                else if token.count >= 2, let first = token.first, first == token.last, first == "'" || first == "\"" {
                    let key = String(token.dropFirst().dropLast())
                    guard !key.contains("\\") else { throw RuleError.unsupported("转义 JSONPath 键") }
                    steps.append(.key(key))
                } else { throw RuleError.unsupported("JSONPath filter/slice/union: \(token)") }
            } else { throw RuleError.malformed("JSONPath: \(remaining)") }
        }
        return steps
    }
}
