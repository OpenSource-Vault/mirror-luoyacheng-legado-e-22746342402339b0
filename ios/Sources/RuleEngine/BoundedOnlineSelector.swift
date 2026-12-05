// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum BoundedOnlineSelector {
    public static func validate(_ raw:String,list:Bool)throws {
        let rule=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !rule.isEmpty,rule.utf8.count<=512 else { throw RuleError.unsupported("online selector") }
        if rule.contains("##"){
            guard !list else{throw RuleError.unsupported("online selector")}
            let firstOnly=rule.hasSuffix("###")
            let raw=firstOnly ? String(rule.dropLast(3)):rule
            let pieces=raw.components(separatedBy:"##")
            guard (2...3).contains(pieces.count),!firstOnly || pieces.count==3 else{throw RuleError.unsupported("online selector")}
            let groups=try BoundedRegex.validate(pieces[1])
            if pieces.count==3{try BoundedRegex.validateReplacement(pieces[2],groups:groups)}
            if !pieces[0].isEmpty{try validate(pieces[0],list:false)}
            return
        }
        var value=rule
        if list, value.first=="-" || value.first=="+" { value.removeFirst() }
        let mode=value.lowercased()
        if mode.hasPrefix("@regex:") || value.hasPrefix(":"){
            let pattern=String(value.dropFirst(mode.hasPrefix("@regex:") ? 7:1))
            guard !list else{throw RuleError.unsupported("online selector")}
            _=try BoundedRegex.validate(pattern)
            return
        }
        if mode.hasPrefix("@xpath:") || value.hasPrefix("//") || value.hasPrefix("./"){
            let xpath=mode.hasPrefix("@xpath:") ? String(value.dropFirst(7)):value
            try validateXPath(xpath,list:list)
            return
        }
        // Split only top-level operators, not JSONPath predicates or quoted keys.
        let composition=try RuleEngine.splitOnlineComposition(value)
        if composition.separator != nil {
            let branches=composition.parts.map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
            guard (2...8).contains(branches.count),branches.allSatisfy({!$0.isEmpty}) else{throw RuleError.unsupported("online selector")}
            func modeOf(_ branch:String)->String{
                let lower=branch.lowercased()
                if branch.hasPrefix("$") || branch.contains("{$") || lower.hasPrefix("@json:"){return "json"}
                if branch.hasPrefix(":") || lower.hasPrefix("@regex:"){return "regex"}
                if branch.hasPrefix("//") || branch.hasPrefix("./") || lower.hasPrefix("@xpath:"){return "xpath"}
                return "css"
            }
            let mode=modeOf(branches[0])
            guard mode=="json" || mode=="css" else{throw RuleError.unsupported("online selector")}
            for branch in branches{
                guard mode==modeOf(branch),!branch.hasPrefix("-"),!branch.hasPrefix("+") else{throw RuleError.unsupported("online selector")}
                try validate(branch,list:list)
            }
            return
        }
        let lower=value.lowercased()
        if lower.hasPrefix("@json:"){value=String(value.dropFirst(6))}
        if value.contains("{$"){
            guard !list else{throw RuleError.unsupported("JSON 内嵌列表")};_ = try OriginalJSONTemplate.parts(value);return
        }
        if value.hasPrefix("$"){
            try RuleEngine.validateOnlineJSONPath(value)
            return
        }
        if lower.hasPrefix("@css:"){value=String(value.dropFirst(5))}
        // Simple tag/class/id/child selectors plus bounded attribute predicates.
        // Split outside brackets, never inside quoted attribute values.
        let parts=try RuleSyntax.split(value,tokens:["@"]).parts
        guard !parts.isEmpty,parts.count<=8 else { throw RuleError.unsupported("online selector") }
        let selectorParts=list ? parts : Array(parts.dropLast())
        if !list,parts.count==1 {
            guard ["text","html","ownText","textNodes","all","outerHtml"].contains(value) else { throw RuleError.unsupported("online selector") }
            return
        }
        for part in selectorParts {
            let stage=try OriginalLegacySelector.parse(part)
            try validateCSS(stage.selector)
        }
        if !list {
            guard let field=parts.last,
                  field.range(of:#"^[A-Za-z_][A-Za-z0-9_-]{0,63}$"#,options:.regularExpression) != nil else { throw RuleError.unsupported("online selector") }
        }
    }
    private static func validateCSS(_ selector:String)throws{
        guard !selector.isEmpty,selector.utf8.count<=256 else{throw RuleError.limitExceeded}
        if selector.contains(":") || selector.contains("+") || selector.contains("~") || selector.contains(","){
            let parts=try RuleSyntax.split(selector,tokens:[","]).parts
            guard (1...8).contains(parts.count) else{throw RuleError.limitExceeded}
            for part in parts{_ = try BoundedCSSAttributePath.compile(part.trimmingCharacters(in:.whitespacesAndNewlines),requireAttribute:false,advanced:true)}
            return
        }
        if selector.contains("[") || selector.contains("]"){
            _ = try BoundedCSSAttributePath.compile(selector)
            return
        }
        let checked=selector
        guard checked.range(of:#"^[A-Za-z0-9_.#* >-]{1,256}$"#,options:.regularExpression) != nil,
              !checked.contains("  "),checked.split(whereSeparator:{$0==" " || $0==">"}).count<=8 else{throw RuleError.unsupported("online selector")}
    }
    private static func validateXPath(_ value:String,list:Bool)throws{
        // No axes, unions, arbitrary functions, wildcards, nested predicates,
        // or repeated descendant traversal. One leading //, then child steps.
        var raw=value
        if raw.hasPrefix("//"){raw=String(raw.dropFirst(2))}
        else if raw.hasPrefix("./"){raw=String(raw.dropFirst(2))}
        else if raw.hasPrefix("/"){raw=String(raw.dropFirst())}
        else{throw RuleError.unsupported("online selector")}
        let steps=raw.split(separator:"/",omittingEmptySubsequences:false)
        guard !steps.isEmpty,steps.count<=8 else{throw RuleError.unsupported("online selector")}
        let node = #"^[A-Za-z_][A-Za-z0-9_-]*(?:\[[1-9][0-9]{0,3}\]|\[@[A-Za-z_][A-Za-z0-9_-]*=(?:'[A-Za-z0-9_ .-]{1,64}'|"[A-Za-z0-9_ .-]{1,64}")\])?$"#
        for (index,step) in steps.enumerated(){
            if !list,index==steps.count-1,(step=="text()" || step.range(of:#"^@[A-Za-z_][A-Za-z0-9_-]{0,63}$"#,options:.regularExpression) != nil){continue}
            guard step.range(of:node,options:.regularExpression) != nil else{throw RuleError.unsupported("online selector")}
        }
    }
}
