// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import RuleEngine

public struct ExploreCategory:Identifiable,Equatable,Sendable {
    public let title:String
    public let rule:String
    public var id:String { "\(title.utf8.count):\(title)\(rule)" }
    public static func categories(_ source:SourceDocument)throws->[ExploreCategory] {
        guard source.kind == .book,source.enabled,source.discoveryEnabled else { return [] }
        guard let raw=source.fields["exploreUrl"]?.string?.trimmingCharacters(in:.whitespacesAndNewlines),!raw.isEmpty else { return [] }
        guard raw.utf8.count<=64*1024,!raw.lowercased().contains("@js:"),!raw.lowercased().contains("<js>") else { throw SearchFailure.unsupported }
        var pairs:[(String,String)]=[]
        if raw.hasPrefix("[") {
            guard case .array(let items)=try JSONDecoder().decode(JSONValue.self,from:Data(raw.utf8)),items.count<=100 else { throw SearchFailure.limit }
            for item in items {
                guard case .object(let fields)=item,let title=fields["title"]?.string,let url=fields["url"]?.string,
                      (fields["type"]?.string ?? "url")=="url" else { continue }
                pairs.append((title,url))
            }
        } else {
            for line in raw.replacingOccurrences(of:"&&",with:"\n").split(whereSeparator:\.isNewline) {
                guard let split=line.range(of:"::") else { continue }
                pairs.append((String(line[..<split.lowerBound]),String(line[split.upperBound...])))
            }
        }
        guard pairs.count<=100 else { throw SearchFailure.limit }
        var seen=Set<String>()
        return pairs.compactMap { title,rule in
            let title=title.trimmingCharacters(in:.whitespacesAndNewlines),rule=rule.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !title.isEmpty,title.utf8.count<=256,!rule.isEmpty,rule.utf8.count<=8192,
                  let base=URL(string:source.url),let origin=HTTPSOrigin(base),
                  let request=try? StaticRequestRule.compile(rule,key:"",page:1,baseURL:base),origin.allows(request.url) else { return nil }
            let category=ExploreCategory(title:title,rule:rule)
            return seen.insert(category.id).inserted ? category:nil
        }
    }
}
