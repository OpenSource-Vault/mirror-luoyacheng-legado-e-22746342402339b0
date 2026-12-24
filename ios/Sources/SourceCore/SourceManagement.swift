// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore

public enum SourceEditError:Error,LocalizedError {
    case invalid,identityChanged,conflict,missing,duplicate,emptySelection
    public var errorDescription:String? {
        switch self {
        case .invalid:return "书源格式不正确或超过限制"
        case .identityChanged:return "不能直接修改书源标识；请新增为另一条书源"
        case .conflict:return "书源已被其他操作修改，请重新打开编辑"
        case .missing:return "书源已不存在"
        case .duplicate:return "同地址书源已存在"
        case .emptySelection:return "没有选中的书源"
        }
    }
}
public enum SourceImportMode:Sendable { case keepExisting, replaceExisting }
public enum SourceGroupFilter:Hashable,Sendable { case all,ungrouped,named(String) }
public enum SourceEnabledFilter:String,CaseIterable,Sendable { case all,enabled,disabled }
public enum SourceSort:String,CaseIterable,Sendable { case original,name,priority }
public enum SourceGroupChange:Sendable { case add,remove,rename(String) }

extension SourceDocument {
    private var groupKey:String { kind == .book ? "bookSourceGroup" : "sourceGroup" }
    private var nameKey:String { kind == .book ? "bookSourceName" : "sourceName" }
    public var groups:[String] { Self.splitGroups(fields[groupKey]?.string ?? "") }
    public var enabled:Bool {
        if case .bool(let value)=fields["enabled"] { return value }
        if kind == .book, case .bool(let legacy)=fields["bookSourceEnabled"] { return legacy }
        return true
    }
    public var discoveryEnabled:Bool {
        if case .bool(let value)=fields["enabledExplore"] { return value };return true
    }
    public var priority:Int { fields["customOrder"]?.int ?? 0 }
    /// Original discovery/subscription search: exact group token or text
    /// matching name and groups. Clearing the field restores every eligible row.
    public func matchesHomeQuery(_ query:String)->Bool{
        let value=query.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.isEmpty{return true}
        if value.hasPrefix("group:"){
            let name=String(value.dropFirst(6)).trimmingCharacters(in:.whitespacesAndNewlines)
            return name.isEmpty || groups.contains(name)
        }
        return ([name]+groups).contains{$0.localizedCaseInsensitiveContains(value)}
    }
    public static func splitGroups(_ input:String)->[String] {
        var seen=Set<String>()
        return input.split(whereSeparator:{ ",;，；".contains($0) }).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{ !$0.isEmpty && seen.insert($0).inserted }
    }
    public func updating(_ patch:SourceMetadataPatch)throws->SourceDocument {
        var next=fields
        if let name=patch.name {
            let trimmed=name.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !trimmed.isEmpty,trimmed.utf8.count<=1024 else { throw SourceEditError.invalid }
            next[nameKey] = .string(trimmed)
        }
        if let groups=patch.groups {
            guard groups.utf8.count<=4096 else { throw SourceEditError.invalid }
            next[groupKey] = .string(Self.splitGroups(groups).joined(separator:","))
        }
        if let enabled=patch.enabled {
            next["enabled"] = .bool(enabled)
            if kind == .book, next["bookSourceEnabled"] != nil { next["bookSourceEnabled"] = .bool(enabled) }
        }
        if let discovery=patch.discoveryEnabled,kind == .book { next["enabledExplore"] = .bool(discovery) }
        if let priority=patch.priority { next["customOrder"] = .integer(Int64(priority)) }
        return SourceDocument(kind:kind,fields:next)
    }
    public func changingGroups(_ raw:String,change:SourceGroupChange)throws->SourceDocument{
        let requested=Self.splitGroups(raw)
        guard !requested.isEmpty else{throw SourceEditError.invalid}
        let next:[String]
        switch change{
        case .add:next=groups+requested
        case .remove:next=groups.filter{!requested.contains($0)}
        case .rename(let value):next=groups.flatMap{requested.contains($0) ? Self.splitGroups(value):[$0]}
        }
        return try updating(SourceMetadataPatch(groups:next.joined(separator:",")))
    }
    public func editableJSON()throws->String {
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        return String(decoding:try encoder.encode(JSONValue.object(fields)),as:UTF8.self)
    }
    public static func parseSingle(_ raw:String,kind:SourceKind,expectedID:String?=nil)throws->SourceDocument {
        let docs=try SourceCodec.decode(Data(raw.utf8))
        guard docs.count==1,let doc=docs.first,doc.kind==kind else { throw SourceEditError.invalid }
        if let expectedID,doc.id != expectedID { throw SourceEditError.identityChanged }
        guard doc.url.utf8.count<=8192 else { throw SourceEditError.invalid }
        return doc
    }
}
public struct SourceMetadataPatch:Sendable {
    public var name:String?
    public var groups:String?
    public var enabled:Bool?
    public var discoveryEnabled:Bool?
    public var priority:Int?
    public init(name:String?=nil,groups:String?=nil,enabled:Bool?=nil,discoveryEnabled:Bool?=nil,priority:Int?=nil) {
        self.name=name;self.groups=groups;self.enabled=enabled;self.discoveryEnabled=discoveryEnabled;self.priority=priority
    }
}
/// Keep the user's scope, even when the source list is still loading or gets edited.
/// An explicit source that disappears must never expand to an unrestricted search.
public enum BookSearchScope: Equatable, Sendable {
    case all
    case groups(Set<String>)
    case sources(Set<String>)

    public func includes(_ source: SourceDocument) -> Bool {
        switch self {
        case .all: return true
        case .sources(let ids): return ids.contains(source.id)
        case .groups(let names): return !names.isDisjoint(with: source.groups)
        }
    }
}

public struct SourceQuery:Sendable {
    public var kind:SourceKind
    public var keyword:String
    public var group:SourceGroupFilter
    public var enabled:SourceEnabledFilter
    public var sort:SourceSort
    public init(kind:SourceKind,keyword:String="",group:SourceGroupFilter = .all,enabled:SourceEnabledFilter = .all,sort:SourceSort = .original) {
        self.kind=kind;self.keyword=keyword;self.group=group;self.enabled=enabled;self.sort=sort
    }
    public func apply(to records:[SourceDocument])->[SourceDocument] {
        let keyword=keyword.trimmingCharacters(in:.whitespacesAndNewlines)
        let filtered=records.filter { source in
            guard source.kind==kind else { return false }
            if enabled != .all,source.enabled != (enabled == .enabled) { return false }
            switch group {
            case .all:break
            case .ungrouped:guard source.groups.isEmpty else { return false }
            case .named(let group):guard source.groups.contains(group) else { return false }
            }
            return keyword.isEmpty || ([source.name,source.url]+source.groups).contains{ $0.localizedCaseInsensitiveContains(keyword) }
        }
        switch sort {
        case .original:return filtered
        case .name:return filtered.sorted{
            let order=$0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id<$1.id : order == .orderedAscending
        }
        case .priority:return filtered.enumerated().sorted{
            $0.element.priority == $1.element.priority ? $0.offset<$1.offset : $0.element.priority<$1.element.priority
        }.map(\.element)
        }
    }
    public static func groups(in records:[SourceDocument],kind:SourceKind)->[String] {
        Array(Set(records.filter{$0.kind==kind}.flatMap(\.groups))).sorted{ $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
public struct ManagedImportResult:Sendable {
    public let records:[SourceDocument]
    public let inserted:Int
    public let replaced:Int
    public let skipped:Int
    public let duplicates:Int
    public init(records:[SourceDocument],inserted:Int,replaced:Int,skipped:Int,duplicates:Int) {
        self.records=records;self.inserted=inserted;self.replaced=replaced;self.skipped=skipped;self.duplicates=duplicates
    }
}
