// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import SourceCore
import NetworkCore
import ScriptContextCore
import ScriptNetworkCore
import JavaScriptRuntime

/// The imported program is run only after user authorization, in a fresh
/// bounded runtime. Network is independently authorized and always anonymous.
struct AuthorizedScriptTransport:ScriptHTTPTransport {
    let source:SourceDocument
    let permission:SearchPermission
    let transport:any BookPageTransport
    func send(_ request:SourceRequest)async throws->SourceResponse{
        guard let grant=try? permission.anonymousScriptGrant(allowPOST:true),source.id==grant.sourceID,grant.allows(request) else{throw ScriptNetworkError.denied}
        let response=try await transport.fetchPage(request,source:source,permission:grant)
        guard grant.allows(request) else{throw ScriptNetworkError.denied}
        return response
    }
}
public enum MainSourceEngine {
    /// Ordinary rules keep the cacheable anonymous path. Network-dependent
    /// scripts use the existing bounded, exact-origin bridge.
    public static func needsNetwork(_ source:SourceDocument,contentOnly:Bool=false)->Bool{
        if isMain(source){return true}
        let keys=contentOnly ? ["ruleContent","jsLib","header"]:Array(source.fields.keys)
        let values=keys.compactMap{source.fields[$0]}
        guard let data=try? JSONEncoder().encode(values) else{return false}
        let text=String(decoding:data,as:UTF8.self).lowercased()
        return ["java.ajax","java.connect","java.get(","java.post(","java.getresponse","java.ajaxall","java.getstring","http.get(","http.post(","fetch("].contains{ text.contains($0) }
    }
    public static func isMain(_ source:SourceDocument)->Bool{
        !(source.fields["mainJs"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
    /// Explicit, offline config inspection. No host utilities or network.
    public static func inspect(_ script:String)async throws->SourceDocument{
        guard !script.isEmpty,script.utf8.count<=128*1024,!script.contains("\0") else{throw SearchFailure.limit}
        let value=try await ScriptRuntime().evaluate("""
        (() => {
          const c = typeof config !== 'undefined' ? config : (typeof source !== 'undefined' ? source : null);
          if (!c || typeof c !== 'object' || Array.isArray(c)) throw Error('Missing config');
          if (typeof search !== 'function' || typeof getChapters !== 'function' || typeof getContent !== 'function') throw Error('Missing required functions');
          if (c.exploreUrl && typeof explore !== 'function') throw Error('Missing explore');
          const hasBatchSize = Object.prototype.hasOwnProperty.call(c, 'maxBatchSize');
          const hasBatch = typeof getContentBatch === 'function';
          if (hasBatchSize !== hasBatch ||
              (hasBatchSize && (!Number.isSafeInteger(c.maxBatchSize) || c.maxBatchSize <= 1 || c.maxBatchSize > 2147483647)))
            throw Error('Invalid batch declaration');
          return c;
        })()
        """,library:script)
        guard case .object(var fields)=value,let name=fields["bookSourceName"]?.string,!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let raw=fields["bookSourceUrl"]?.string,let url=URL(string:raw),HTTPSOrigin(url) != nil else{throw SearchFailure.invalidResponse}
        guard fields["bookSourceType"] == nil || fields["bookSourceType"] == .integer(0) else{throw SearchFailure.unsupported}
        for key in ["ruleSearch","ruleExplore","ruleBookInfo","ruleToc","ruleContent","ruleReview"]{fields.removeValue(forKey:key)}
        if let size=fields["maxBatchSize"]?.int,size>1{
            fields["ruleContent"] = .object(["maxBatchSize":.integer(Int64(min(size,20)))])
        }
        if case .array=fields["exploreUrl"]{fields["exploreUrl"] = .string(String(decoding:try JSONEncoder().encode(fields["exploreUrl"]!),as:UTF8.self))}
        fields["mainJs"] = .string(script)
        fields["enabled"] = .bool(false)
        return SourceDocument(kind:.book,fields:fields)
    }
    private static func execute(_ expression:String,source:SourceDocument,permission:SearchPermission,context:SourceScriptContext,transport:(any BookPageTransport)?,directory:ScriptChapterDirectory?=nil)async throws->JSONValue{
        guard permission.allowScript,source.kind == .book,source.bookType == .text,source.enabled,source.id==permission.sourceID,
              let base=URL(string:source.url),HTTPSOrigin(base)==permission.origin,
              let script=source.fields["mainJs"]?.string,isMain(source) else{throw SearchFailure.permission}
        let library=try await InlineSourceLibrary.resolveAuthorized(source,permission:permission,transport:transport)+"\n;\n"+script
        guard library.utf8.count<=128*1024 else{throw SearchFailure.limit}
        let network:SourceScriptNetwork?
        if permission.allowScriptNetwork{
            guard let transport,!permission.allowLogin else{throw SearchFailure.permission}
            network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base],allowPOST:permission.allowPOST,maxRequests:6,authorization:permission.authorization),transport:AuthorizedScriptTransport(source:source,permission:permission,transport:transport),baseURL:context.baseURL ?? base)
        }else{network=nil}
        // Legacy scripts may declare source as their config. The host bindings
        // are metadata only; no cookie/cache platform objects are injected.
        let utilities: (any ScriptUtilityProvider)?
        if let directory { utilities = ScriptChapterDirectory.Bridge(directory:directory,network:network) }
        else { utilities = network }
        do {
            return try await permission.scriptSession(source:source).evaluate(expression,context:context,library:library,limits:ScriptLimits(milliseconds:permission.allowScriptNetwork ? 15000:1000),additional:utilities)
        } catch {
            try Task.checkCancellation()
            if directory?.didReject == true { throw SearchFailure.limit }
            throw error
        }
    }
    private static func normalized(_ value:JSONValue)throws->JSONValue{
        if let text=value.string,let parsed=try? JSONDecoder().decode(JSONValue.self,from:Data(text.utf8)){return parsed}
        return value
    }
    private static func address(_ raw:String?,base:URL,permission:SearchPermission)->URL?{
        guard let raw,!raw.isEmpty,raw.utf8.count<=8192,let url=URL(string:raw,relativeTo:base)?.absoluteURL,permission.origin.allows(url) else{return nil}
        return url
    }
    private static func imageAddress(_ raw:String?,base:URL)->URL?{
        guard let raw,!raw.isEmpty,raw.utf8.count<=8192,let url=URL(string:raw,relativeTo:base)?.absoluteURL,HTTPSOrigin(url) != nil else{return nil}
        return url
    }
    public static func search(source:SourceDocument,keyword:String,page:Int=1,permission:SearchPermission,category:ExploreCategory?=nil,transport:(any BookPageTransport)?=nil)async throws->[SearchHit]{
        guard let base=URL(string:source.url),(1...100).contains(page),keyword.utf8.count<=512 else{throw SearchFailure.limit}
        if let category{
            guard source.discoveryEnabled,try ExploreCategory.categories(source).contains(category) else{throw SearchFailure.permission}
        }else{guard !keyword.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw SearchFailure.invalidResponse}}
        let context=SourceScriptContext(key:keyword,page:page,source:source.fields,baseURL:base,url:category?.rule)
        let value=try await execute(category == nil ? "search(key,page)":"explore(url,page)",source:source,permission:permission,context:context,transport:transport)
        guard case .array(let rows)=try normalized(value),rows.count<=200 else{throw SearchFailure.invalidResponse}
        var result:[SearchHit]=[],seen=Set<String>()
        for row in rows{
            guard case .object(let fields)=row,let name=fields["name"]?.string,!name.isEmpty,let url=address(fields["bookUrl"]?.string,base:base,permission:permission) else{continue}
            func field(_ key:String)->String{String((fields[key]?.string ?? "").prefix(4096))}
            let hit=SearchHit(sourceID:source.id,sourceName:source.name,name:String(name.prefix(512)),author:field("author"),bookURL:url,coverURL:imageAddress(fields["coverUrl"]?.string,base:base),intro:field("intro"),kind:field("kind"),lastChapter:field("latestChapterTitle"),wordCount:field("wordCount"))
            if seen.insert(hit.id).inserted{result.append(hit)}
        }
        return result
    }
    public static func detail(source:SourceDocument,hit:SearchHit,permission:SearchPermission,transport:any BookPageTransport)async throws->BookDetail{
        guard hit.sourceID==source.id,permission.origin.allows(hit.bookURL) else{throw SearchFailure.permission}
        var fields:[String:JSONValue]=["bookUrl":.string(hit.bookURL.absoluteString),"tocUrl":.string(hit.bookURL.absoluteString),"origin":.string(source.url),"originName":.string(source.name),"name":.string(hit.name),"author":.string(hit.author),"intro":.string(hit.intro),"kind":.string(hit.kind),"latestChapterTitle":.string(hit.lastChapter),"wordCount":.string(hit.wordCount)]
        if let cover=hit.coverURL{fields["coverUrl"] = .string(cover.absoluteString)}
        let info=try await execute("typeof getBookInfo === 'function' ? getBookInfo(book) : null",source:source,permission:permission,context:SourceScriptContext(book:fields,source:source.fields,baseURL:hit.bookURL),transport:transport)
        if info != .null{
            guard case .object(let values)=try normalized(info) else{throw SearchFailure.invalidResponse}
            for key in ["name","author","intro","kind","latestChapterTitle","wordCount"]{
                if let value=values[key]?.string{fields[key] = .string(String(value.prefix(4096)))}
            }
            for key in ["tocUrl","coverUrl"]{
                if let raw=values[key]?.string,!raw.isEmpty{
                    if key=="coverUrl"{if let url=imageAddress(raw,base:hit.bookURL){fields[key] = .string(url.absoluteString)}}
                    else{guard let url=address(raw,base:hit.bookURL,permission:permission) else{throw SearchFailure.permission};fields[key] = .string(url.absoluteString)}
                }
            }
        }
        guard let tocURL=address(fields["tocUrl"]?.string,base:hit.bookURL,permission:permission) else{throw SearchFailure.permission}
        let directory = ScriptChapterDirectory()
        let value = try await execute(ScriptChapterDirectory.expression,source:source,permission:permission,
                                      context:SourceScriptContext(book:fields,source:source.fields,baseURL:tocURL),
                                      transport:transport,directory:directory)
        var chapters:[ChapterRecord]=[]
        var expandedBytes = 0
        let bookURL = hit.bookURL.absoluteString
        try directory.consume(value) { row in
            try Task.checkCancellation()
            guard permission.allows(SourceRequest(url:tocURL)) else { throw SearchFailure.permission }
            let title = String(row.title.prefix(1024))
            guard !title.isEmpty, !title.contains("\0") else { return }
            var item: [String:JSONValue] = ["title":.string(title),"bookUrl":.string(bookURL),
                "index":.integer(Int64(chapters.count)),"isVolume":.bool(row.volume),
                "isVip":.bool(row.vip),"isPay":.bool(row.paid)]
            let key: String
            if row.volume && row.url.isEmpty {
                key = title + String(chapters.count)
                item["readerVolumeHeading"] = .bool(true)
            } else {
                guard let url = address(row.url,base:tocURL,permission:permission) else { return }
                key = url.absoluteString
            }
            expandedBytes += title.utf8.count + key.utf8.count + bookURL.utf8.count
            guard key.utf8.count <= 8192, expandedBytes <= 32*1024*1024 else { throw SearchFailure.limit }
            item["url"] = .string(key)
            chapters.append(ChapterRecord(fields:item))
        }
        chapters=try ChapterIdentity.normalize(chapters)
        try Task.checkCancellation()
        guard permission.allows(SourceRequest(url:tocURL)) else { throw SearchFailure.permission }
        guard !chapters.isEmpty else{throw SearchFailure.invalidResponse}
        fields["totalChapterNum"] = .integer(Int64(chapters.count))
        return BookDetail(book:LibraryRecord(fields:fields),chapters:chapters)
    }
    public static func content(source:SourceDocument,book:[String:JSONValue],chapter:ChapterRecord,nextChapterURL:String?,permission:SearchPermission,transport:any BookPageTransport)async throws->String{
        guard chapter.fields["isVolume"] != .bool(true),chapter.fields["isPay"] != .bool(true),chapter.fields["isVip"] != .bool(true),let raw=book["bookUrl"]?.string,raw==chapter.bookURL,book["origin"]?.string==source.url,
              let url=URL(string:chapter.requestURL),permission.origin.allows(url) else{throw SearchFailure.permission}
        let result=try await execute("getContent(chapter,book,nextChapterUrl)",source:source,permission:permission,context:SourceScriptContext(book:book,chapter:chapter.fields,source:source.fields,baseURL:url,nextChapterURL:nextChapterURL),transport:transport)
        guard let text=result.string,!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,text.utf8.count<=512*1024 else{throw SearchFailure.invalidResponse}
        return text
    }
}
