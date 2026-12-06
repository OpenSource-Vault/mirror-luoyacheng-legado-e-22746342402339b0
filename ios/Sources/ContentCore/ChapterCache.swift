// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore

public enum ChapterCacheError:Error {case invalidKey,limit}
/// Disposable app-private cache. Atomic writes, bounded LRU, no permanent downloads.
public actor ChapterCache {
    private let folder:URL
    private let maxEntries:Int
    private let maxBytes:Int
    public init(folder:URL,maxEntries:Int=128,maxBytes:Int=32*1024*1024){
        self.folder=folder;self.maxEntries=min(512,max(1,maxEntries));self.maxBytes=min(64*1024*1024,max(1024,maxBytes))
    }
    private func location(_ key:String)throws->URL{
        guard key.utf8.count==64,key.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else{throw ChapterCacheError.invalidKey}
        return folder.appendingPathComponent(key+".json",isDirectory:false)
    }
    public func read(_ key:String)throws->ChapterContent?{
        let file=try location(key)
        let fm=FileManager.default
        guard fm.fileExists(atPath:file.path) else{return nil}
        do{
            let attrs=try fm.attributesOfItem(atPath:file.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  let size=attrs[.size] as? NSNumber,size.intValue<=min(maxBytes,2*1024*1024) else{throw ChapterCacheError.limit}
            let value=try JSONDecoder().decode(ChapterContent.self,from:Data(contentsOf:file))
            guard !value.text.isEmpty,value.text.utf8.count<=512*1024 else{throw ChapterCacheError.limit}
            try? fm.setAttributes([.modificationDate:Date()],ofItemAtPath:file.path)
            return value
        }catch{try? fm.removeItem(at:file);return nil}
    }
    public func write(_ content:ChapterContent,key:String)throws{
        let file=try location(key),fm=FileManager.default
        let data=try JSONEncoder().encode(content)
        guard !content.text.isEmpty,content.text.utf8.count<=512*1024,data.count<=min(maxBytes,2*1024*1024) else{throw ChapterCacheError.limit}
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        try data.write(to:file,options:.atomic)
        try prune()
    }
    /// Commit inside the cache actor, with the same lease lock used for SQLite.
    /// Offline fixtures keep the existing write API; real transport requires a lease.
    public func writeAuthorized(_ content:ChapterContent,key:String,lease:SourceAuthorizationLease)throws{
        try lease.withAuthorizedCommit(capability:.page){
            try Task.checkCancellation()
            try write(content,key:key)
        }
    }
    private func prune()throws{
        let fm=FileManager.default
        var entries=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey],options:[.skipsHiddenFiles]).compactMap{url -> (URL,Int,Date)? in
            guard url.pathExtension=="json",let props=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]),props.isRegularFile==true else{return nil}
            return (url,props.fileSize ?? 0,props.contentModificationDate ?? .distantPast)
        }.sorted{$0.2==$1.2 ? $0.0.lastPathComponent<$1.0.lastPathComponent:$0.2<$1.2}
        var bytes=entries.reduce(0){$0+$1.1}
        while entries.count>maxEntries || bytes>maxBytes{
            let item=entries.removeFirst()
            try fm.removeItem(at:item.0);bytes-=item.1
        }
    }
    public func clear()throws{
        let fm=FileManager.default
        guard fm.fileExists(atPath:folder.path) else{return}
        for url in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) where url.pathExtension=="json"{
            let key=url.deletingPathExtension().lastPathComponent
            // Directory enumeration already scopes entries to this cache folder.
            // Validate the cache key, not URL identity (directory URL bases can differ).
            guard (try? location(key)) != nil else{continue}
            let props=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard props.isRegularFile==true,props.isSymbolicLink != true else{continue}
            try fm.removeItem(at:url)
        }
    }
}
