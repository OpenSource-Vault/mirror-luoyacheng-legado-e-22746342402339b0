// SPDX-License-Identifier: GPL-3.0-only
// Behavior port: CCSSNE/legado ImportBookSourceViewModel.kt, aa8819f.
import Foundation
import SigmaCore

public enum ImportSourceState:String,Sendable{case new,update,existing}
public struct ImportSourceRow:Identifiable,Sendable{
    public let incoming:SourceDocument
    public let current:SourceDocument?
    public var id:String{incoming.id}
    public var state:ImportSourceState{
        guard let current else{return .new}
        return (incoming.fields["lastUpdateTime"]?.int ?? 0) > (current.fields["lastUpdateTime"]?.int ?? 0) ? .update:.existing
    }
}
public struct OriginalSourceImport:Sendable{
    public let rows:[ImportSourceRow]
    public let kind:SourceKind?
    public let inputCount:Int
    public let duplicateCount:Int
    public let excludedCount:Int

    public init(incoming:[SourceDocument],current:[SourceDocument],kind:SourceKind?)throws{
        let selected=kind.map{value in incoming.filter{$0.kind==value}} ?? incoming
        let items=SourceStore.merge([],selected)
        guard !items.isEmpty else{throw SourceEditError.invalid}
        let existing=Dictionary(uniqueKeysWithValues:SourceStore.merge([],current).map{($0.id,$0)})
        rows=items.map{ImportSourceRow(incoming:$0,current:existing[$0.id])}
        self.kind=kind;inputCount=incoming.count;duplicateCount=selected.count-items.count
        excludedCount=incoming.count-selected.count
    }

    private init(rows:[ImportSourceRow],kind:SourceKind?,inputCount:Int,duplicateCount:Int,excludedCount:Int){
        self.rows=rows;self.kind=kind;self.inputCount=inputCount
        self.duplicateCount=duplicateCount;self.excludedCount=excludedCount
    }
    public func refreshing(current:[SourceDocument])->OriginalSourceImport{
        let existing=Dictionary(uniqueKeysWithValues:SourceStore.merge([],current).map{($0.id,$0)})
        return OriginalSourceImport(rows:rows.map{ImportSourceRow(incoming:$0.incoming,current:existing[$0.id])},
            kind:kind,inputCount:inputCount,duplicateCount:duplicateCount,excludedCount:excludedCount)
    }
    public func replacing(_ id:String,with document:SourceDocument,current:[SourceDocument])throws->OriginalSourceImport{
        guard let row=rows.first(where:{$0.id==id}),row.incoming.kind==document.kind else{throw SourceEditError.missing}
        guard !rows.contains(where:{$0.id != id && $0.id==document.id}) else{throw SourceEditError.duplicate}
        let replacement=ImportSourceRow(incoming:document,current:document.id==row.id ? row.current:current.first{$0.id==document.id})
        return OriginalSourceImport(rows:rows.map{$0.id==id ? replacement:$0},kind:kind,
            inputCount:inputCount,duplicateCount:duplicateCount,excludedCount:excludedCount)
    }
    public var initiallySelected:Set<String>{Set(rows.filter{$0.state != .existing}.map(\.id))}
    public func selected(_ ids:Set<String>,keepName:Bool,keepGroup:Bool,keepEnable:Bool,group:String="",appendGroup:Bool=false)throws->[SourceDocument]{
        guard !ids.isEmpty,ids.isSubset(of:Set(rows.map(\.id))) else{throw SourceEditError.emptySelection}
        return try rows.filter{ids.contains($0.id)}.map{row in
            let kind=row.incoming.kind
            let nameKey=kind == .book ? "bookSourceName":"sourceName"
            let groupKey=kind == .book ? "bookSourceGroup":"sourceGroup"
            var fields=row.incoming.fields
            if let old=row.current{
                if keepName{fields[nameKey]=old.fields[nameKey]}
                if keepGroup{fields[groupKey]=old.fields[groupKey]}
                if keepEnable {
                    fields["enabled"] = old.fields["enabled"]
                    if kind == .book {
                        fields["enabledExplore"] = old.fields["enabledExplore"]
                        if fields["bookSourceEnabled"] != nil || old.fields["bookSourceEnabled"] != nil {
                            fields["bookSourceEnabled"] = .bool(old.enabled)
                        }
                    }
                }
                // Preserve even the absence of an order field. An identical
                // re-import must not manufacture a change or overwrite local order.
                fields["customOrder"]=old.fields["customOrder"]
            }
            let doc=SourceDocument(kind:kind,fields:fields)
            if group.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return doc}
            let groups=appendGroup ? (doc.groups+[group]).joined(separator:","):group
            return try doc.updating(SourceMetadataPatch(groups:groups))
        }
    }
}

// Original association import accepts either source definitions or a sourceUrls
// manifest. Parse only; downloading remains a separately bounded UI operation.
public enum SourceImportPayload:Sendable {
    case documents([SourceDocument])
    case manifest([String])
    /// All import entrances use one parse; no scripts or network are executed.
    public static func decode(_ data:Data)throws->SourceImportPayload{
        let root=try SourceCodec.root(data)
        if let urls=try OriginalSourceManifest.urls(in:root){return .manifest(urls)}
        let documents=try SourceCodec.documents(from:root)
        guard !documents.isEmpty else{throw SourceEditError.emptySelection}
        return .documents(documents)
    }
}
public enum OriginalSourceManifest {
    public static func urls(in data:Data)throws->[String]?{try urls(in:SourceCodec.root(data))}
    static func urls(in root:JSONValue)throws->[String]?{
        guard case .object(let fields)=root,let raw=fields["sourceUrls"] else{return nil}
        // A normal source may preserve an unknown sourceUrls field.
        guard fields["bookSourceUrl"]==nil,fields["sourceUrl"]==nil else{return nil}
        guard case .array(let list)=raw,!list.isEmpty,list.count<=64 else{throw SourceEditError.invalid}
        var seen=Set<String>()
        return try list.map{value in
            guard let text=value.string else{throw SourceEditError.invalid}
            let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !trimmed.isEmpty,trimmed.utf8.count<=8192 else{throw SourceEditError.invalid}
            return trimmed
        }.filter{seen.insert($0).inserted}
    }
}
