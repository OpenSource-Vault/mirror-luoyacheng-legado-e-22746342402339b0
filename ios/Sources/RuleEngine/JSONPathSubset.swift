// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore

enum JSONPathSubset {
    indirect enum Step {
        case key(String), index(Int), wildcard, recursive(String?), union([Step]), slice(Int?,Int?,Int), filter(String)
    }
    static func decode(_ input:String)throws->JSONValue{try JSONDecoder().decode(JSONValue.self,from:Data(input.utf8))}
    static func evaluate(_ expression: String, input: String) throws -> [String] {
        var budget=200000
        return try evaluate(expression,root:decode(input),budget:&budget)
    }
    static func evaluate(_ expression:String,root:JSONValue,budget:inout Int)throws->[String]{
        let (path,function)=try terminalFunction(expression)
        var values = try select(parse(path), from: [root],budget:&budget)
        if let function{values=try applyFunction(function,values:values,budget:&budget)}
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let flattened = values.flatMap { value -> [JSONValue] in
            if case .array(let items) = value { return items }; return [value]
        }
        guard flattened.count <= 10000 else { throw RuleError.limitExceeded }
        var bytes=0
        return try flattened.map { value in
            let text:String
            if case .string(let string)=value{text=string}
            else{text=String(decoding:try encoder.encode(value),as:UTF8.self)}
            bytes+=text.utf8.count
            guard bytes<=4*1024*1024 else{throw RuleError.limitExceeded}
            return text
        }
    }
    private static func terminalFunction(_ expression:String)throws->(String,String?){
        for name in ["length","size","keys","min","max","sum","avg"] where expression.hasSuffix("."+name+"()"){
            let base=String(expression.dropLast(name.count+3));guard !base.isEmpty else{throw RuleError.malformed("JSONPath 函数")};return (base,name)
        }
        return (expression,nil)
    }
    private static func applyFunction(_ name:String,values:[JSONValue],budget:inout Int)throws->[JSONValue]{
        guard !values.isEmpty else{return []}
        if name=="length" || name=="size" || name=="keys"{
            return try values.map{value in
                budget-=1;guard budget>=0 else{throw RuleError.limitExceeded}
                switch value{
                case .array(let items):guard name != "keys" else{throw RuleError.unsupported("JSONPath keys")};return .integer(Int64(items.count))
                case .object(let fields):return name=="keys" ? .array(fields.keys.sorted().map{.string($0)}):.integer(Int64(fields.count))
                case .string(let text):guard name != "keys" else{throw RuleError.unsupported("JSONPath keys")};return .integer(Int64(text.utf16.count))
                default:throw RuleError.unsupported("JSONPath length")
                }
            }
        }
        var numbers:[Decimal]=[]
        for value in values{
            let items:[JSONValue];if case .array(let array)=value{items=array}else{items=[value]}
            for item in items{
                budget-=1;guard budget>=0,numbers.count<10000 else{throw RuleError.limitExceeded}
                switch item{case .integer(let n):numbers.append(Decimal(n));case .unsigned(let n):numbers.append(Decimal(n));case .decimal(let n):numbers.append(n);default:throw RuleError.unsupported("JSONPath numeric function")}
            }
        }
        guard let first=numbers.first else{return []}
        let result:Decimal
        switch name{case "min":result=numbers.min() ?? first;case "max":result=numbers.max() ?? first;case "sum","avg":let total=numbers.reduce(Decimal(0),+);result=name=="avg" ? total/Decimal(numbers.count):total;default:throw RuleError.unsupported(name)}
        guard !result.isNaN else{throw RuleError.limitExceeded};return [.decimal(result)]
    }
    private static func select(_ steps: [Step], from roots: [JSONValue],budget:inout Int) throws -> [JSONValue] {
        var values = roots
        for step in steps {
            var next: [JSONValue] = []
            for value in values {
                try apply(step, to: value, into: &next, budget: &budget)
                guard next.count <= 10000 else { throw RuleError.limitExceeded }
            }
            values = next
        }
        return values
    }
    private static func apply(_ step: Step, to value: JSONValue, into output: inout [JSONValue], budget: inout Int, depth: Int = 0) throws {
        budget -= 1
        guard budget >= 0, depth < 128, output.count <= 10000 else { throw RuleError.limitExceeded }
        switch (step, value) {
        case (.key(let key), .object(let fields)):
            if let child = fields[key] { output.append(child) }
        case (.index(let index), .array(let items)):
            let i = index >= 0 ? index : items.count + index
            if items.indices.contains(i) { output.append(items[i]) }
        case (.wildcard, .array(let items)): output.append(contentsOf: items)
        case (.wildcard, .object(let fields)): output.append(contentsOf: fields.keys.sorted().compactMap { fields[$0] })
        case (.union(let steps), _):
            for child in steps { try apply(child, to: value, into: &output, budget: &budget, depth: depth + 1) }
        case (.recursive(let key), .object(let fields)):
            for field in fields.keys.sorted() {
                guard let child = fields[field] else { continue }
                if key == nil || key == field { output.append(child) }
                try apply(step, to: child, into: &output, budget: &budget, depth: depth + 1)
            }
        case (.recursive(let key), .array(let items)):
            for child in items {
                if key == nil { output.append(child) }
                try apply(step, to: child, into: &output, budget: &budget, depth: depth + 1)
            }
        case (.slice(let start, let end, let stride), .array(let items)):
            let n = items.count
            func normalize(_ index: Int, lower: Int, upper: Int) -> Int {
                min(upper, max(lower, index < 0 ? n + index : index))
            }
            if stride > 0 {
                var i = normalize(start ?? 0, lower: 0, upper: n)
                let stop = normalize(end ?? n, lower: 0, upper: n)
                while i < stop {
                    output.append(items[i])
                    if stride >= stop - i { break }; i += stride
                }
            } else {
                var i = start.map { normalize($0, lower: -1, upper: n-1) } ?? n-1
                let stop = end.map { normalize($0, lower: -1, upper: n-1) } ?? -1
                while i > stop {
                    output.append(items[i])
                    if stride <= stop - i { break }; i += stride
                }
            }
        case (.filter(let predicate), .array(let items)):
            for item in items {
                budget -= 1
                guard budget >= 0 else { throw RuleError.limitExceeded }
                if try matches(predicate, item: item, depth: 0,budget:&budget) { output.append(item) }
            }
        default: break
        }
        guard output.count <= 10000 else { throw RuleError.limitExceeded }
    }
    // Deliberately limited predicates; no eval, regex or script injection.
    private static func matches(_ raw: String, item: JSONValue, depth: Int,budget:inout Int) throws -> Bool {
        budget-=1
        guard depth < 16,budget>=0 else { throw RuleError.limitExceeded }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let inner=try groupedPredicate(text){return try matches(inner,item:item,depth:depth+1,budget:&budget)}
        // Wrap in a bracket pair so the lexer can handle quoted literals at top level.
        for op in ["||", "&&"] {
            let parts = try predicateParts(text, operator: op)
            if parts.count > 1 {
                if op == "||" {
                    for part in parts { if try matches(part, item: item, depth: depth+1,budget:&budget) { return true } }
                    return false
                }
                for part in parts { if try matches(part, item: item, depth: depth+1,budget:&budget) == false { return false } }
                return true
            }
        }
        if text.hasPrefix("!"),!text.hasPrefix("!="){return try !matches(String(text.dropFirst()),item:item,depth:depth+1,budget:&budget)}
        for op in ["==","!=",">=","<=",">","<"] {
            let parts = try predicateParts(text, operator: op)
            if parts.count == 2 {
                let left = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                guard left.hasPrefix("@"), !left.contains("?") else { throw RuleError.unsupported(text) }
                let right = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                let found = try select(parse("$" + left.dropFirst()), from: [item],budget:&budget)
                if right.hasPrefix("@"){
                    let other=try select(parse("$"+right.dropFirst()),from:[item],budget:&budget)
                    guard found.count<=1,other.count<=1 else{throw RuleError.unsupported("JSONPath scalar comparison")}
                    guard let a=found.first,let b=other.first else{return false}
                    return compare(a,b,op:op)
                }
                let value=try literal(right)
                return found.contains { compare($0, value, op: op) }
            } else if parts.count > 2 { throw RuleError.unsupported(text) }
        }
        guard text.hasPrefix("@"), !text.contains("?"), !text.contains("(") else { throw RuleError.unsupported(text) }
        return try !select(parse("$" + text.dropFirst()), from: [item],budget:&budget).isEmpty
    }
    // Validate every branch before fetching a page, even short-circuited branches.
    static func validateOnline(_ expression:String)throws{
        guard expression.utf8.count<=512 else{throw RuleError.limitExceeded}
        let (path,function)=try terminalFunction(expression)
        let steps=try parse(path)
        guard (!steps.isEmpty || function != nil),steps.count<=12 else{throw RuleError.unsupported("JSONPath depth")}
        var recursive=0,filters=0
        for step in steps{
            switch step{
            case .recursive(let key):
                recursive+=1
                guard recursive<=1,let key,!key.isEmpty,key.utf8.count<=64 else{throw RuleError.unsupported("JSONPath recursion")}
            case .filter(let predicate):
                filters+=1
                guard filters<=1 else{throw RuleError.unsupported("JSONPath filters")}
                try validatePredicate(predicate,depth:0)
            default:try validateStep(step)
            }
        }
    }
    private static func validateStep(_ step:Step)throws{
        switch step{
        case .key(let key):guard !key.isEmpty,key.utf8.count<=128,!key.contains("\0") else{throw RuleError.limitExceeded}
        case .index(let value):guard (-100000...100000).contains(value) else{throw RuleError.limitExceeded}
        case .wildcard:break
        case .union(let values):
            guard (2...8).contains(values.count) else{throw RuleError.limitExceeded}
            for value in values{
                switch value{case .index,.key:try validateStep(value);default:throw RuleError.unsupported("JSONPath union")}
            }
        case .slice(let start,let end,let stride):
            guard [start,end,stride].compactMap({$0}).allSatisfy({(-100000...100000).contains($0)}),stride != 0 else{throw RuleError.limitExceeded}
        default:throw RuleError.unsupported("JSONPath nested selection")
        }
    }
    private static func validatePredicate(_ raw:String,depth:Int)throws{
        guard depth<4,raw.utf8.count<=256 else{throw RuleError.limitExceeded}
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if let inner=try groupedPredicate(text){try validatePredicate(inner,depth:depth+1);return}
        for op in ["||","&&"]{
            let parts=try predicateParts(text,operator:op)
            if parts.count>1{
                guard parts.count<=8 else{throw RuleError.limitExceeded}
                for part in parts{try validatePredicate(part,depth:depth+1)}
                return
            }
        }
        if text.hasPrefix("!"),!text.hasPrefix("!="){try validatePredicate(String(text.dropFirst()),depth:depth+1);return}
        func path(_ raw:String)throws{
            let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard value.hasPrefix("@"),!value.contains("?"),!value.contains("(") else{throw RuleError.unsupported("JSONPath predicate path")}
            let steps=try parse("$"+value.dropFirst())
            guard steps.count<=4 else{throw RuleError.limitExceeded}
            for step in steps{
                switch step{case .key,.index:try validateStep(step);default:throw RuleError.unsupported("JSONPath predicate selection")}
            }
        }
        for op in ["==","!=",">=","<=",">","<"]{
            let parts=try predicateParts(text,operator:op)
            if parts.count==2{
                try path(parts[0])
                let rhs=parts[1].trimmingCharacters(in:.whitespacesAndNewlines)
                if rhs.hasPrefix("@"){try path(rhs);return}
                let value=try literal(rhs)
                switch value{case .object,.array:throw RuleError.unsupported("JSONPath predicate literal");default:return}
            }else if parts.count>2{throw RuleError.unsupported("JSONPath predicate")}
        }
        try path(text)
    }
    private static func compare(_ a: JSONValue, _ b: JSONValue, op: String) -> Bool {
        func numeric(_ value: JSONValue) -> Decimal? {
            switch value {
            case .integer(let n): return Decimal(n)
            case .unsigned(let n): return Decimal(n)
            case .decimal(let n): return n
            default: return nil
            }
        }
        if let x = numeric(a), let y = numeric(b) {
            switch op { case "==": return x == y; case "!=": return x != y; case ">": return x > y; case "<": return x < y; case ">=": return x >= y; case "<=": return x <= y; default: return false }
        }
        if op == "==" { return a == b }; if op == "!=" { return a != b }
        if case .string(let x) = a, case .string(let y) = b {
            switch op { case ">": return x > y; case "<": return x < y; case ">=": return x >= y; case "<=": return x <= y; default: return false }
        }
        return false
    }
    private static func literal(_ text: String) throws -> JSONValue {
        if text.first == "'" { return .string(try quoted(text)) }
        do { return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        catch { throw RuleError.unsupported("过滤值 \(text)") }
    }
    private static func quoted(_ token: String) throws -> String {
        guard token.count >= 2, let quote = token.first, quote == token.last, quote == "'" || quote == "\"" else { throw RuleError.malformed(token) }
        if quote == "\"" { return try JSONDecoder().decode(String.self, from: Data(token.utf8)) }
        var result = "", escaped = false
        for c in token.dropFirst().dropLast() {
            if escaped {
                guard c == "'" || c == "\\" else { throw RuleError.unsupported("单引号转义") }
                result.append(c); escaped = false
            } else if c == "\\" { escaped = true }
            else { result.append(c) }
        }
        guard !escaped else { throw RuleError.malformed(token) }
        return result
    }
    private static func groupedPredicate(_ text:String)throws->String?{
        guard text.first=="(" else{return nil}
        var depth=0,quote:Character?,escaped=false
        for i in text.indices{
            let c=text[i]
            if escaped{escaped=false;continue}
            if let q=quote{
                if c=="\\"{escaped=true}else if c==q{quote=nil}
                continue
            }
            if c=="'" || c=="\""{quote=c;continue}
            if c=="("{depth+=1}
            if c==")"{
                depth-=1
                if depth==0{
                    guard text.index(after:i)==text.endIndex else{return nil}
                    return String(text.dropFirst().dropLast())
                }
            }
        }
        throw RuleError.malformed(text)
    }
    private static func predicateParts(_ text: String, operator op: String) throws -> [String] {
        var parts: [String] = [], quote: Character?, escaped = false, depth = 0
        var i = text.startIndex, start = i
        while i < text.endIndex {
            let c = text[i]
            if escaped { escaped = false }
            else if c == "\\" { escaped = true }
            else if let q = quote { if c == q { quote = nil } }
            else if c == "'" || c == "\"" { quote = c }
            else if c == "[" || c == "(" { depth += 1 }
            else if c == "]" || c == ")" { depth -= 1 }
            else if depth == 0, text[i...].hasPrefix(op) {
                parts.append(String(text[start..<i]))
                i = text.index(i, offsetBy: op.count); start = i; continue
            }
            i = text.index(after: i)
        }
        guard quote == nil, depth == 0 else { throw RuleError.malformed(text) }
        parts.append(String(text[start...])); return parts
    }
    static func parse(_ expression: String) throws -> [Step] {
        guard expression.first == "$" else { throw RuleError.malformed("JSONPath 必须以 $ 开始") }
        var remaining = expression.dropFirst()
        var steps: [Step] = []
        while !remaining.isEmpty {
            guard steps.count < 128 else { throw RuleError.limitExceeded }
            if remaining.first == "." {
                remaining = remaining.dropFirst()
                let recursive = remaining.first == "."
                if recursive { remaining = remaining.dropFirst() }
                let key = remaining.prefix { $0 != "." && $0 != "[" }
                guard !key.isEmpty, !key.contains("]"), !key.contains("?"), !key.contains("("), !key.contains(where: { $0.isWhitespace || "=<>!~/".contains($0) }) else { throw RuleError.unsupported(String(remaining)) }
                if recursive { steps.append(.recursive(key == "*" ? nil : String(key))) }
                else { steps.append(key == "*" ? .wildcard : .key(String(key))) }
                remaining = remaining.dropFirst(key.count)
            } else if remaining.first == "[" {
                remaining = remaining.dropFirst()
                var index = remaining.startIndex, level = 1, quote: Character?, escaped = false
                while index < remaining.endIndex {
                    let c = remaining[index]
                    if escaped { escaped = false }
                    else if c == "\\" { escaped = true }
                    else if let q = quote { if c == q { quote = nil } }
                    else if c == "'" || c == "\"" { quote = c }
                    else if c == "[" { level += 1 }
                    else if c == "]" { level -= 1; if level == 0 { break } }
                    index = remaining.index(after: index)
                }
                guard level == 0, quote == nil else { throw RuleError.malformed("JSONPath bracket") }
                let token = remaining[..<index].trimmingCharacters(in: .whitespacesAndNewlines)
                remaining = remaining[remaining.index(after: index)...]
                steps.append(try bracket(token))
            } else { throw RuleError.malformed("JSONPath: \(remaining)") }
        }
        return steps
    }
    private static func bracket(_ token: String) throws -> Step {
        if token == "*" { return .wildcard }
        if token.hasPrefix("?("), token.hasSuffix(")") { return .filter(String(token.dropFirst(2).dropLast())) }
        let union = try predicateParts(token, operator: ",")
        if union.count > 1 {
            return .union(try union.map {
                let t = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                if let n = Int(t) { return .index(n) }
                return .key(try quoted(t))
            })
        }
        if token.first == "'" || token.first == "\"" { return .key(try quoted(token)) }
        if let n = Int(token) { return .index(n) }
        let slice = token.split(separator: ":", omittingEmptySubsequences: false)
        if slice.count == 2 || slice.count == 3 {
            let parsed = slice.map { Int($0) }
            guard zip(slice,parsed).allSatisfy({ $0.0.isEmpty || $0.1 != nil }) else { throw RuleError.malformed(token) }
            let stride = slice.count == 3 ? parsed[2] ?? 1 : 1
            guard stride != 0 else { throw RuleError.malformed(token) }
            return .slice(parsed[0],parsed[1],stride)
        }
        throw RuleError.unsupported("JSONPath: \(token)")
    }
}
