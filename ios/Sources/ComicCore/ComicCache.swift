// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore
import BookSearchCore

public actor ComicCache{
    public static let shared=ComicCache(folder:URL.cachesDirectory.appendingPathComponent("Reader/ComicCache-v1"))
    private let folder:URL
    private let maxBytes:Int
    public init(folder:URL,maxBytes:Int=64*1024*1024){self.folder=folder;self.maxBytes=max(1024,min(maxBytes,128*1024*1024))}
    private func file(_ key:String)throws->URL{
        guard key.utf8.count==64,key.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else{throw SearchFailure.invalidResponse}
        return folder.appendingPathComponent(key+".jpg")
    }
    public func read(_ key:String)throws->Data?{
        let url=try file(key),fm=FileManager.default
        guard fm.fileExists(atPath:url.path) else{return nil}
        let attrs=try fm.attributesOfItem(atPath:url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,let size=attrs[.size] as? NSNumber,size.intValue<=min(maxBytes,1024*1024) else{return nil}
        let data=try Data(contentsOf:url)
        try? fm.setAttributes([.modificationDate:Date()],ofItemAtPath:url.path)
        return data
    }
    public func write(_ data:Data,key:String)throws{
        guard !data.isEmpty,data.count<=min(maxBytes,1024*1024) else{throw SearchFailure.limit}
        let fm=FileManager.default,url=try file(key)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
        var files=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]).compactMap{url -> (URL,Int,Date)? in
            guard url.pathExtension=="jpg",let props=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]),props.isRegularFile==true else{return nil}
            return (url,props.fileSize ?? 0,props.contentModificationDate ?? .distantPast)
        }.sorted{$0.2==$1.2 ? $0.0.lastPathComponent<$1.0.lastPathComponent:$0.2<$1.2}
        var total=files.reduce(0){$0+$1.1}
        while total>maxBytes || files.count>512{let old=files.removeFirst();try fm.removeItem(at:old.0);total-=old.1}
    }
    public func clear()throws{
        let fm=FileManager.default
        guard fm.fileExists(atPath:folder.path) else{return}
        for url in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) where url.pathExtension=="jpg"{
            let key=url.deletingPathExtension().lastPathComponent
            // Directory enumeration already scopes entries to this cache folder.
            // Validate the cache key, not URL identity (directory URL bases can differ).
            guard (try? file(key)) != nil else{continue}
            let props=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard props.isRegularFile==true,props.isSymbolicLink != true else{continue}
            try fm.removeItem(at:url)
        }
    }
}
public struct ComicLoader:Sendable{
    let transport:any BookPageTransport
    let cache:ComicCache
    public init(transport:any BookPageTransport,cache:ComicCache){self.transport=transport;self.cache=cache}
    public func manifest(_ plan:ComicPlan)async throws->[URL]{
        let response=try await transport.fetchPage(plan.request,source:plan.source,permission:plan.permission)
        try Task.checkCancellation()
        return try plan.pages(response)
    }
    public func page(_ url:URL,plan:ComicPlan)async throws->Data{
        try Task.checkCancellation()
        let request=try plan.imageRequest(url),key=plan.cacheKey(url)
        if let data=try await cache.read(key){
            guard plan.allowsImageRequest(request) else{throw SearchFailure.permission}
            return data
        }
        let response:SourceResponse
        if let origin=plan.anonymousCDN(url){
            let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:512*1024,loginOrigin:origin)
            guard let lease=plan.permission.authorization else{throw NetworkError.authorizationDenied}
            response=try await client.performAuthorized(request,authorization:lease,capability:.anonymousImage,additionalCheck:{plan.allowsImageRequest(request)})
            guard origin.allows(response.url) else{throw SearchFailure.permission}
        }else{response=try await transport.fetchPage(request,source:plan.source,permission:plan.permission)}
        try Task.checkCancellation()
        guard plan.allowsImageRequest(request) else{throw SearchFailure.permission}
        let data=try plan.image(response)
        try Task.checkCancellation()
        guard plan.allowsImageRequest(request) else{throw SearchFailure.permission}
        try await cache.write(data,key:key)
        guard plan.allowsImageRequest(request) else{throw SearchFailure.permission}
        return data
    }
}
