// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A preview binds the actual incoming documents and the current definitions
/// they would touch. Unrelated concurrent edits do not invalidate it.
public struct SourceUpdatePreview:Sendable{
    public let incoming:[SourceDocument]
    private let prior:[String:SourceDocument]
    public let added:Int
    public let changed:Int
    public let unchanged:Int
    public init(incoming:[SourceDocument],current:[SourceDocument])throws{
        guard !incoming.isEmpty,incoming.count<=10000 else{throw SourceEditError.invalid}
        let unique=SourceStore.merge([],incoming)
        guard unique.count==incoming.count else{throw SourceEditError.duplicate}
        let ids=Set(unique.map(\.id))
        var lookup:[String:SourceDocument]=[:]
        for source in current where ids.contains(source.id){
            guard lookup.updateValue(source,forKey:source.id)==nil else{throw SourceEditError.duplicate}
        }
        self.incoming=unique;prior=lookup
        added=unique.filter{lookup[$0.id]==nil}.count
        changed=unique.filter{lookup[$0.id] != nil && lookup[$0.id] != $0}.count
        unchanged=unique.count-added-changed
    }
    /// Reverse only overwritten definitions; newly imported sources are retained
    /// because deleting them could cascade-delete RSS favorites and script data.
    public func rollbackPreview(after current:[SourceDocument])throws->SourceUpdatePreview?{
        let old=incoming.compactMap{item -> SourceDocument? in
            guard let original=prior[item.id],original != item else{return nil}
            return original
        }
        guard !old.isEmpty else{return nil}
        let ids=Set(old.map(\.id))
        let expected=incoming.filter{ids.contains($0.id)}
        guard current.filter({ids.contains($0.id)}).sorted(by:{$0.id<$1.id})==expected.sorted(by:{$0.id<$1.id}) else{throw SourceEditError.conflict}
        return try SourceUpdatePreview(incoming:old,current:current)
    }
    public func rollbackData()throws->Data{
        let old=incoming.compactMap{item -> SourceDocument? in
            guard let original=prior[item.id],original != item else{return nil}
            return original
        }
        if old.isEmpty{return Data()}
        let ids=Set(old.map(\.id)),applied=incoming.filter{ids.contains($0.id)}
        let data=try JSONEncoder().encode([SourceCodec.encode(old),SourceCodec.encode(applied)])
        guard data.count<=16*1024*1024 else{throw SourceEditError.invalid}
        return data
    }
    public static func decodeRollback(_ data:Data)throws->SourceUpdatePreview{
        guard !data.isEmpty,data.count<=16*1024*1024 else{throw SourceEditError.invalid}
        let parts=try JSONDecoder().decode([Data].self,from:data)
        guard parts.count==2 else{throw SourceEditError.invalid}
        let old=try SourceCodec.decode(parts[0]),applied=try SourceCodec.decode(parts[1])
        guard old.count==applied.count,Set(old.map(\.id))==Set(applied.map(\.id)),Set(applied.map(\.id)).count==applied.count else{throw SourceEditError.invalid}
        return try SourceUpdatePreview(incoming:old,current:applied)
    }
    public func matches(_ current:[SourceDocument])->Bool{
        let ids=Set(incoming.map(\.id))
        var lookup:[String:SourceDocument]=[:]
        for source in current where ids.contains(source.id){
            guard lookup.updateValue(source,forKey:source.id)==nil else{return false}
        }
        return lookup==prior
    }
}
