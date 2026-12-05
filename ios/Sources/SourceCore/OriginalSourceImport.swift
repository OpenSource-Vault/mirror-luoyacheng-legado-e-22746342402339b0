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
    public init(incoming:[SourceDocument],current:[SourceDocument],kind:SourceKind)throws{
        let items=SourceStore.merge([],incoming.filter{$0.kind==kind})
        guard !items.isEmpty else{throw SourceEditError.invalid}
        let existing=Dictionary(uniqueKeysWithValues:SourceStore.merge([],current).map{($0.id,$0)})
        rows=items.map{ImportSourceRow(incoming:$0,current:existing[$0.id])}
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
                if keepEnable{fields["enabled"]=old.fields["enabled"];if kind == .book{fields["enabledExplore"]=old.fields["enabledExplore"]}}
                fields["customOrder"]=old.fields["customOrder"] ?? .integer(0)
            }
            let doc=SourceDocument(kind:kind,fields:fields)
            if group.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return doc}
            let groups=appendGroup ? (doc.groups+[group]).joined(separator:","):group
            return try doc.updating(SourceMetadataPatch(groups:groups))
        }
    }
}
