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
    public func matches(_ current:[SourceDocument])->Bool{
        let ids=Set(incoming.map(\.id))
        var lookup:[String:SourceDocument]=[:]
        for source in current where ids.contains(source.id){
            guard lookup.updateValue(source,forKey:source.id)==nil else{return false}
        }
        return lookup==prior
    }
}
