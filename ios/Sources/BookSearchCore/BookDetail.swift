// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import SourceCore
import SigmaCore
import NetworkCore
import RuleEngine
import ScriptContextCore
import JavaScriptRuntime

/// Normalize after merging pages, keeping exact overlap deduplication but
/// distinguishing entries with the same URL and different metadata.
public enum ChapterIdentity {
    public static func normalize(_ items:[ChapterRecord])throws->[ChapterRecord]{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        var seen=Set<Data>(),rows:[(ChapterRecord,Data)]=[],counts:[String:Int]=[:]
        for item in items{
            try Task.checkCancellation()
            var fields=item.fields
            fields.removeValue(forKey:"index");fields.removeValue(forKey:"readerChapterKey");fields.removeValue(forKey:"baseUrl")
            let signature=try encoder.encode(fields)
            if seen.insert(signature).inserted{
                rows.append((item,signature));counts[item.requestURL,default:0]+=1
            }
        }
        return rows.enumerated().map{index,row in
            var fields=row.0.fields
            fields.removeValue(forKey:"readerChapterKey")
            if counts[row.0.requestURL,default:0]>1{
                let digest=SHA256.hash(data:row.1).map{String(format:"%02x",$0)}.joined()
                fields["readerChapterKey"] = .string("reader-chapter://sha256/"+digest)
            }
            fields["index"] = .integer(Int64(index))
            return ChapterRecord(fields:fields)
        }
    }
}

public struct BookDetail:Sendable {
    public let book:LibraryRecord
    public let chapters:[ChapterRecord]
    public init(book:LibraryRecord,chapters:[ChapterRecord]) {self.book=book;self.chapters=chapters}
}
public struct BookDetailPlan:Sendable {
    public let source:SourceDocument
    public let permission:SearchPermission
    public let hit:SearchHit
    public let request:SourceRequest
    private let info:[String:String]
    private let toc:[String:String]
    private let reverseTOC:Bool
    private let formatJS:String?
    private var refreshing = false
    private static let maximumTOCPages = 32
    public init(source:SourceDocument,book:LibraryRecord,permission:SearchPermission)throws{
        guard !book.isLocalBook,book.origin==source.url,let url=URL(string:book.id) else{throw SearchFailure.invalidResponse}
        var hit=SearchHit(sourceID:source.id,sourceName:source.name,name:book.title,author:book.author,bookURL:url,
                          coverURL:book.fields["coverUrl"]?.string.flatMap{URL(string:$0)},intro:book.fields["intro"]?.string ?? "",
                          kind:book.fields["kind"]?.string ?? "",lastChapter:book.fields["latestChapterTitle"]?.string ?? "",wordCount:book.fields["wordCount"]?.string ?? "")
        hit.requestRule=book.fields["readerBookRequestRule"]?.string
        try self.init(source:source,hit:hit,permission:permission)
        refreshing = true
    }
    public init(source:SourceDocument,hit:SearchHit,permission:SearchPermission)throws {
        guard source.kind == .book,(source.bookType == .text || source.bookType == .image || source.bookType == .audio || source.bookType == .video),source.enabled,source.id==hit.sourceID else { throw SearchFailure.disabled }
        self.source=source;self.hit=hit;self.permission=permission
        request=try RuleRequestAddress.request(url:hit.bookURL,rule:hit.requestRule,source:source,permission:permission)
        if MainSourceEngine.isMain(source){guard permission.allowScript,source.bookType == .text else{throw SearchFailure.permission};info=[:];toc=[:];reverseTOC=false;formatJS=nil;return}
        func rules(_ key:String,allowed:[String])throws->[String:String] {
            // Android permits sources without a detail rule: search metadata
            // and the detail response supply the default book/TOC context.
            if key=="ruleBookInfo",source.fields[key]==nil || source.fields[key] == .null{return [:]}
            guard case .object(let fields)=source.fields[key] else { throw SearchFailure.unsupported }
            var result:[String:String]=[:]
            for key in allowed {
                if let value=fields[key]?.string?.trimmingCharacters(in:.whitespacesAndNewlines),!value.isEmpty {
                    do{try OnlineRuleSession.validate(value,list:key=="chapterList" || key=="init",permission:permission);result[key]=value}
                    catch{if key != "coverUrl"{throw error}}
                }
            }
            return result
        }
        info=try rules("ruleBookInfo",allowed:["init","name","author","intro","kind","lastChapter","coverUrl","tocUrl","wordCount"])
        toc=try rules("ruleToc",allowed:["chapterList","chapterName","chapterUrl","isVolume","isVip","isPay","nextTocUrl","updateTime"])
        if case .object(let fields)=source.fields["ruleToc"],let js=fields["formatJs"]?.string,!js.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
            guard permission.allowScript,js.utf8.count<=32*1024,!js.contains("\0") else{throw SearchFailure.permission}
            formatJS=js
        }else{formatJS=nil}
        guard let list=toc["chapterList"],toc["chapterName"] != nil,toc["chapterUrl"] != nil else { throw SearchFailure.unsupported }
        reverseTOC=list.hasPrefix("-")
    }
    private func text(_ response:SourceResponse)throws->String {
        guard permission.allows(SourceRequest(url:response.url)),(200..<300).contains(response.status),response.data.count<=512*1024 else { throw SearchFailure.invalidResponse }
        let value=try response.text()
        guard value.utf8.count<=512*1024 else { throw SearchFailure.limit }
        return value
    }
    public func parseInfo(_ response:SourceResponse)throws->LibraryRecord {
        guard !MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        var input:JSONValue = .string(try text(response))
        let engine=ScriptDOMArena()
        if let rule=info["init"]{
            guard let selected=try engine.values(rule,in:input,baseURL:response.url).first,selected != .null,selected != .string("") else{throw SearchFailure.invalidResponse}
            try engine.validateValue(selected,maxBytes:512*1024)
            input=selected
        }
        func field(_ key:String,_ fallback:String)throws->String {
            guard let rule=info[key] else {return fallback}
            let value=try engine.readStrings(rule,in:input,baseURL:response.url).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
            return value.isEmpty ? fallback:String(value.prefix(4096))
        }
        func url(_ key:String,_ fallback:URL?)throws->URL? {
            guard let rule=info[key] else{return fallback}
            do{
                guard let value=try engine.readStrings(rule,in:input,baseURL:response.url,resolveURLs:true).first,value.utf8.count<=8192,let url=URL(string:value),HTTPSOrigin(url) != nil else{return fallback}
                return url
            }catch is CancellationError{throw CancellationError()}catch{try Task.checkCancellation();return fallback}
        }
        let tocAddress:RuleRequestAddress
        if let rule=info["tocUrl"],let raw=try engine.readStrings(rule,in:input,baseURL:response.url).first(where:{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}){
            tocAddress=try RuleRequestAddress.resolve(raw,base:response.url,source:source,permission:permission)
        }else if response.url==hit.bookURL,let rule=hit.requestRule{
            // The detail response doubles as TOC; preserve its original options.
            tocAddress=try RuleRequestAddress.resolve(rule,base:response.url,source:source,permission:permission)
        }else{tocAddress=try RuleRequestAddress.resolve(response.url.absoluteString,base:response.url,source:source,permission:permission)}
        let tocURL=tocAddress.url
        var fields:[String:JSONValue]=["bookUrl":.string(hit.bookURL.absoluteString),"tocUrl":.string(tocURL.absoluteString),
            "origin":.string(source.url),"originName":.string(source.name),"name":.string(try field("name",hit.name)),
            "author":.string(try field("author",hit.author)),"intro":.string(try field("intro",hit.intro)),
            "kind":.string(try field("kind",hit.kind)),"latestChapterTitle":.string(try field("lastChapter",hit.lastChapter)),
            "wordCount":.string(try field("wordCount",hit.wordCount))]
        if let rule=hit.requestRule{fields["readerBookRequestRule"] = .string(rule)}
        if let rule=tocAddress.rule{fields["readerTOCRequestRule"] = .string(rule)}
        if source.bookType == .image{fields["readerMediaType"] = .integer(2)}
        if source.bookType == .audio{fields["readerMediaType"] = .integer(1)}
        if source.bookType == .video{fields["readerMediaType"] = .integer(4)}
        if let cover=try url("coverUrl",hit.coverURL) { fields["coverUrl"] = .string(cover.absoluteString) }
        return LibraryRecord(fields:fields)
    }
    public func parseInfoOnline(_ response:SourceResponse,transport:(any BookPageTransport)?=nil)async throws->LibraryRecord {
        guard !MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        var input:JSONValue = .string(try text(response))
        let engine=OnlineRuleSession(source:source,permission:permission,transport:transport)
        // Bind extracted detail fields to the existing book identity rather
        // than leaking book-specific java.put values into the source scope.
        let bookContext:[String:JSONValue]=["bookUrl":.string(hit.bookURL.absoluteString),"name":.string(hit.name),"author":.string(hit.author),"origin":.string(source.url),"originName":.string(source.name)]
        if let rule=info["init"]{
            guard let selected=try await engine.values(rule,in:input,baseURL:response.url,book:bookContext).first,selected != .null,selected != .string(""),try JSONEncoder().encode(selected).count<=512*1024 else{throw SearchFailure.invalidResponse}
            input=selected
        }
        func field(_ key:String,_ fallback:String)async throws->String {
            guard let rule=info[key] else {return fallback}
            let value=try await engine.strings(rule,in:input,baseURL:response.url,book:bookContext).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
            return value.isEmpty ? fallback:String(value.prefix(4096))
        }
        func url(_ key:String,_ fallback:URL?)async throws->URL? {
            guard let rule=info[key] else{return fallback}
            do{
                guard let value=try await engine.strings(rule,in:input,baseURL:response.url,resolveURLs:true,book:bookContext).first,value.utf8.count<=8192,let url=URL(string:value),HTTPSOrigin(url) != nil else{return fallback}
                return url
            }catch is CancellationError{throw CancellationError()}catch{try Task.checkCancellation();guard permission.allows(SourceRequest(url:response.url)) else{throw SearchFailure.permission};return fallback}
        }
        let tocAddress:RuleRequestAddress
        if let rule=info["tocUrl"],let raw=try await engine.strings(rule,in:input,baseURL:response.url,book:bookContext).first(where:{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}){
            tocAddress=try RuleRequestAddress.resolve(raw,base:response.url,source:source,permission:permission)
        }else if response.url==hit.bookURL,let rule=hit.requestRule{
            // The detail response doubles as TOC; preserve its original options.
            tocAddress=try RuleRequestAddress.resolve(rule,base:response.url,source:source,permission:permission)
        }else{tocAddress=try RuleRequestAddress.resolve(response.url.absoluteString,base:response.url,source:source,permission:permission)}
        let tocURL=tocAddress.url
        var fields:[String:JSONValue]=["bookUrl":.string(hit.bookURL.absoluteString),"tocUrl":.string(tocURL.absoluteString),
            "origin":.string(source.url),"originName":.string(source.name),"name":.string(try await field("name",hit.name)),
            "author":.string(try await field("author",hit.author)),"intro":.string(try await field("intro",hit.intro)),
            "kind":.string(try await field("kind",hit.kind)),"latestChapterTitle":.string(try await field("lastChapter",hit.lastChapter)),
            "wordCount":.string(try await field("wordCount",hit.wordCount))]
        if let rule=hit.requestRule{fields["readerBookRequestRule"] = .string(rule)}
        if let rule=tocAddress.rule{fields["readerTOCRequestRule"] = .string(rule)}
        if source.bookType == .image{fields["readerMediaType"] = .integer(2)}
        if source.bookType == .audio{fields["readerMediaType"] = .integer(1)}
        if source.bookType == .video{fields["readerMediaType"] = .integer(4)}
        if let cover=try await url("coverUrl",hit.coverURL) { fields["coverUrl"] = .string(cover.absoluteString) }
        return LibraryRecord(fields:fields)
    }
    public func tocRequest(_ book:LibraryRecord)throws->SourceRequest {
        guard book.id==hit.bookURL.absoluteString,let raw=book.tocURL,let url=URL(string:raw) else{throw SearchFailure.invalidResponse}
        return try RuleRequestAddress.request(url:url,rule:book.fields["readerTOCRequestRule"]?.string,source:source,permission:permission)
    }
    private func chapterFields(book:LibraryRecord,title:String,raw:String?,volume:JSONValue,index:Int,base:URL)->[String:JSONValue]?{
        var fields:[String:JSONValue]=["bookUrl":.string(book.id),"title":.string(title),"index":.integer(Int64(index)),"isVolume":volume]
        if let raw{
            guard let address=try? RuleRequestAddress.resolve(raw,base:base,source:source,permission:permission) else{return nil}
            fields["url"] = .string(address.url.absoluteString)
            if let rule=address.rule{fields["readerChapterRequestRule"] = .string(rule)}
        }else if volume == .bool(true){
            // Android BookChapterList generates title+index for a linkless volume.
            // Mark it explicitly so iOS never treats the placeholder as a request.
            fields["url"] = .string(title+String(index))
            fields["readerVolumeHeading"] = .bool(true)
        }else{return nil}
        return fields
    }
    public func parseTOC(_ response:SourceResponse,book:LibraryRecord)throws->[ChapterRecord] {
        guard formatJS==nil,!MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        let input=try text(response),engine=ScriptDOMArena()
        var list=toc["chapterList"]!,reverse=false
        if list.hasPrefix("-"){reverse=true;list.removeFirst()}else if list.hasPrefix("+"){list.removeFirst()}
        var nodes=try engine.values(list,in:.string(input),baseURL:response.url)
        guard nodes.count<=1000 else{throw SearchFailure.limit}
        if reverse{nodes.reverse()}
        var output:[ChapterRecord]=[]
        for item in nodes {
            try Task.checkCancellation()
            try engine.validateValue(item,maxBytes:64*1024)
            func field(_ key:String)throws->String {
                guard let rule=toc[key] else{return ""}
                return try engine.readStrings(rule,in:item,baseURL:response.url).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
            }
            let title=String(try field("chapterName").prefix(1024))
            guard !title.isEmpty else{continue}
            let raw=try engine.readStrings(toc["chapterUrl"]!,in:item,baseURL:response.url).first(where:{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty})
            func flag(_ key:String)throws->JSONValue { .bool(["true","1"].contains(try field(key).lowercased())) }
            let volume=try flag("isVolume")
            guard var fields=chapterFields(book:book,title:title,raw:raw,volume:volume,index:output.count,base:response.url) else{continue}
            fields["isVip"]=try flag("isVip");fields["isPay"]=try flag("isPay")
            if toc["updateTime"] != nil{fields["tag"] = .string(try field("updateTime"))}
            fields["baseUrl"] = .string(response.url.absoluteString)
            output.append(ChapterRecord(fields:fields))
        }
        guard !output.isEmpty else {throw SearchFailure.invalidResponse}
        return try ChapterIdentity.normalize(output)
    }
    public func parseTOCOnline(_ response:SourceResponse,book:LibraryRecord,transport:(any BookPageTransport)?=nil,page:Int=1,session:OnlineRuleSession?=nil)async throws->[ChapterRecord] {
        guard !MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        let input=try text(response),engine=session ?? OnlineRuleSession(source:source,permission:permission,transport:transport)
        var list=toc["chapterList"]!,reverse=false
        if list.hasPrefix("-"){reverse=true;list.removeFirst()}else if list.hasPrefix("+"){list.removeFirst()}
        var nodes=try await engine.values(list,in:.string(input),baseURL:response.url,page:page,book:book.fields)
        guard nodes.count<=1000 else{throw SearchFailure.limit}
        if reverse{nodes.reverse()}
        var output:[ChapterRecord]=[]
        for item in nodes {
            try Task.checkCancellation()
            try await engine.validateValue(item,maxBytes:64*1024)
            func field(_ key:String)async throws->String {
                guard let rule=toc[key] else{return ""}
                return try await engine.strings(rule,in:item,baseURL:response.url,page:page,book:book.fields).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
            }
            let title=String(try await field("chapterName").prefix(1024))
            guard !title.isEmpty else{continue}
            let raw=try await engine.strings(toc["chapterUrl"]!,in:item,baseURL:response.url,page:page,book:book.fields).first(where:{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty})
            func flag(_ key:String)async throws->JSONValue { .bool(["true","1"].contains(try await field(key).lowercased())) }
            let volume=try await flag("isVolume")
            guard var fields=chapterFields(book:book,title:title,raw:raw,volume:volume,index:output.count,base:response.url) else{continue}
            fields["isVip"]=try await flag("isVip");fields["isPay"]=try await flag("isPay")
            if toc["updateTime"] != nil{fields["tag"] = .string(try await field("updateTime"))}
            fields["baseUrl"] = .string(response.url.absoluteString)
            output.append(ChapterRecord(fields:fields))
        }
        guard !output.isEmpty else {throw SearchFailure.invalidResponse}
        return try ChapterIdentity.normalize(output)
    }
    private static func canonical(_ url:URL)->URL{
        var parts=URLComponents(url:url,resolvingAgainstBaseURL:false);parts?.fragment=nil
        if parts?.port==443{parts?.port=nil}
        return parts?.url ?? url
    }
    private func nextTOC(_ response:SourceResponse,book:LibraryRecord,page:Int,session:OnlineRuleSession)async throws->[SourceRequest]{
        guard let rule=toc["nextTocUrl"] else{return []}
        let raw=try text(response)
        let links=try await session.strings(rule,in:raw,baseURL:response.url,page:page,book:book.fields).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        return try await RuleRequestAddress.preparePaginationList(links,base:response.url,source:source,permission:permission,firstPage:page+1,maxCount:Self.maximumTOCPages-page)
    }
    /// Format final normalized directory, not individual page offsets.
    /// Keep this script scope local to this directory. No network, credentials
    /// or durable variable writes are added to a title formatting operation.
    private func formatTitles(_ chapters:[ChapterRecord],book:LibraryRecord)async throws->[ChapterRecord]{
        guard let formatJS else{return chapters}
        guard let base=URL(string:source.url),permission.allowScript else{throw SearchFailure.permission}
        let check:@Sendable ()->Bool={permission.allows(SourceRequest(url:base))}
        let session=SourceScriptSession(sourceID:source.id,sharedScope:true,authorizationCheck:check,commitLease:permission.authorization,commitCapability:permission.allowLogin ? .login:.page)
        let started=DispatchTime.now().uptimeNanoseconds
        var result:[ChapterRecord]=[]
        for (offset,chapter) in chapters.enumerated(){
            try Task.checkCancellation()
            guard check() else{throw SearchFailure.permission}
            guard DispatchTime.now().uptimeNanoseconds-started<20_000_000_000 else{throw SearchFailure.limit}
            var fields=chapter.fields
            let context=SourceScriptContext(result:.string(chapter.title),book:book.fields,chapter:fields,source:source.fields,baseURL:base,tocFormatIndex:offset+1)
            do{
                let value=try await session.evaluate(formatJS,context:context,library:"var gInt=0;",limits:ScriptLimits(milliseconds:100))
                if let title=value.string,title.utf8.count<=4096,!title.isEmpty,!title.contains("\0"){
                    fields["title"] = .string(title)
                }
            }catch is CancellationError{throw CancellationError()}
            catch SourceAuthorizationError.denied{throw SearchFailure.permission}
            catch{
                // Android logs formatting errors and retains the original title.
                try Task.checkCancellation()
                guard check() else{throw SearchFailure.permission}
            }
            result.append(ChapterRecord(fields:fields))
        }
        guard check() else{throw SearchFailure.permission}
        return result
    }
    // CCSSNE WebBook.getChapterListAwait invokes preUpdateJs only for an
    // update. Expose the filtered book in a disposable runtime. Only the URL
    // is taken back, through the same request validation as a parsed TOC.
    private func updatedTOC(_ book: LibraryRecord, base: URL) async throws -> LibraryRecord {
        guard refreshing, case .object(let rules) = source.fields["ruleToc"],
              var js = rules["preUpdateJs"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !js.isEmpty else { return book }
        guard permission.allowScript, permission.allows(SourceRequest(url: base)) else { throw SearchFailure.permission }
        guard js.utf8.count <= 32 * 1024, !js.contains("\0") else { throw SearchFailure.limit }
        if js.lowercased().hasPrefix("@js:") { js = String(js.dropFirst(4)) }
        if js.lowercased().hasPrefix("<js>"), js.lowercased().hasSuffix("</js>") {
            js = String(js.dropFirst(4).dropLast(5))
        }
        let session = SourceScriptSession(sourceID: source.id, commitLease: permission.authorization,
                                          commitCapability: permission.allowLogin ? .login : .page)
        let context = SourceScriptContext(book: book.fields, source: source.fields, baseURL: base)
        let result = try await session.evaluate(js + "\n;book.tocUrl", context: context,
                                                limits: ScriptLimits(milliseconds: 500))
        try Task.checkCancellation()
        guard permission.allows(SourceRequest(url: base)), let raw = result.string else { throw SearchFailure.invalidResponse }
        guard raw != book.tocURL else { return book }
        let address = try RuleRequestAddress.resolve(raw, base: base, source: source, permission: permission)
        var fields = book.fields
        fields["tocUrl"] = .string(address.url.absoluteString)
        fields["readerTOCRequestRule"] = address.rule.map(JSONValue.string)
        return LibraryRecord(fields: fields)
    }
    public func load(using transport:any BookPageTransport)async throws->BookDetail {
        if MainSourceEngine.isMain(source){return try await MainSourceEngine.detail(source:source,hit:hit,permission:permission,transport:transport)}
        let response=try await transport.fetchPage(request,source:source,permission:permission)
        let parsedBook=try await parseInfoOnline(response,transport:transport)
        let book=try await updatedTOC(parsedBook,base:response.url)
        let tocRequest=try tocRequest(book)
        var request=tocRequest,visited=Set<String>(),pages:[[ChapterRecord]]=[],total=0
        var listed:[SourceRequest]?=nil
        for page in 1...Self.maximumTOCPages {
            try Task.checkCancellation()
            let key=RuleRequestAddress.fingerprint(request)
            guard visited.insert(key).inserted else{throw SearchFailure.invalidResponse}
            let tocResponse:SourceResponse
            if pages.isEmpty,
               (RuleRequestAddress.fingerprint(request)==RuleRequestAddress.fingerprint(self.request,canonicalURL:response.url) ||
                (request.url==response.url && book.fields["readerTOCRequestRule"]==nil && request.method == .get && self.request.method == .get)) {tocResponse=response}
            else {tocResponse=try await transport.fetchPage(request,source:source,permission:permission)}
            let actual=RuleRequestAddress.fingerprint(request,canonicalURL:tocResponse.url)
            if actual != key,!visited.insert(actual).inserted {throw SearchFailure.invalidResponse}
            let session=OnlineRuleSession(source:source,permission:permission,transport:transport)
            let parsed=try await parseTOCOnline(tocResponse,book:book,transport:transport,page:page,session:session)
            total+=parsed.count
            guard total<=OfflineJob.maximumChapters else{throw SearchFailure.limit}
            pages.append(parsed)
            let next:SourceRequest?
            if var pending=listed{
                next=pending.isEmpty ? nil:pending.removeFirst()
                listed=pending
            }else{
                var candidates=try await nextTOC(tocResponse,book:book,page:page,session:session)
                // Original BookChapterList uses the first response's explicit
                // page list as a fixed schedule; later responses only parse rows.
                if page==1,candidates.count>1{
                    next=candidates.removeFirst();listed=candidates
                }else if candidates.count<=1{next=candidates.first}
                else{throw SearchFailure.unsupported}
            }
            guard let next else{
                if reverseTOC{pages.reverse()}
                let normalized=try ChapterIdentity.normalize(pages.flatMap{$0})
                let chapters=try await formatTitles(normalized,book:book)
                var fields=book.fields;fields["totalChapterNum"] = .integer(Int64(chapters.count))
                guard permission.allows(request) else{throw SearchFailure.permission}
                return BookDetail(book:LibraryRecord(fields:fields),chapters:chapters)
            }
            request=next
        }
        throw SearchFailure.limit
    }
}
