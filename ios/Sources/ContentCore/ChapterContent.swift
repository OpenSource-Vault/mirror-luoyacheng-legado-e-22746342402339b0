// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import Kanna
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import RuleEngine
import WebLoginCore

public struct ChapterContent:Codable,Equatable,Sendable {
    public let title:String
    public let text:String
    public init(title:String,text:String){self.title=title;self.text=text}
}
public struct ChapterContentPlan:Sendable {
    public let source:SourceDocument
    public let permission:SearchPermission
    public let request:SourceRequest
    public let chapter:ChapterRecord
    public let cacheKey:String
    private let content:String
    let bookFields:[String:JSONValue]
    let nextChapterURL:String?
    private let title:String?
    private let subContent:String?
    private let nextRule:String?
    private let replacementRule:String?
    private let webScript:String?
    private let boundaries: Set<URL>
    private let currentAddress: URL
    private let sameAddressBoundaries: Set<String>
    private let currentFingerprint: String?

    /// One immutable index per download, tied to the source, book and grant.
    /// Only identities are shared. Each chapter still validates its own request.
    public struct Directory: Sendable {
        fileprivate let source: SourceDocument
        fileprivate let book: LibraryRecord
        fileprivate let permission: SearchPermission
        fileprivate var byIndex: [Int:ChapterRecord] = [:]
        fileprivate var addresses = Set<URL>()
        fileprivate var shared: [URL:Set<String>] = [:]
        fileprivate var identity = ""

        public init(source: SourceDocument, book: LibraryRecord, permission: SearchPermission,
                    chapters: [ChapterRecord]) throws {
            self.source = source
            self.book = book
            self.permission = permission
            let paged: Bool
            if case .object(let rules) = source.fields["ruleContent"] {
                paged = !(rules["nextContentUrl"]?.string ?? "").isEmpty
            } else { paged = false }
            var duplicates = Set<URL>()
            for chapter in chapters {
                try Task.checkCancellation()
                guard chapter.bookURL == book.id, byIndex[chapter.index] == nil else { throw SearchFailure.unsupported }
                byIndex[chapter.index] = chapter
                guard paged, !chapter.isLocalVolumeHeading, let url = URL(string:chapter.requestURL) else { continue }
                let address = ChapterContentPlan.canonical(url)
                if !addresses.insert(address).inserted { duplicates.insert(address) }
            }
            guard paged else { return }
            if !duplicates.isEmpty {
                for chapter in chapters where !chapter.isLocalVolumeHeading {
                    try Task.checkCancellation()
                    guard let url = URL(string:chapter.requestURL) else { continue }
                    let address = ChapterContentPlan.canonical(url)
                    guard duplicates.contains(address),
                          let request = try? RuleRequestAddress.request(url:url,rule:chapter.fields["readerChapterRequestRule"]?.string,
                                                                        source:source,permission:permission) else { continue }
                    shared[address,default:[]].insert(RuleRequestAddress.fingerprint(request))
                }
            }
            let keys = [addresses.map(\.absoluteString).sorted(), shared.values.flatMap { $0 }.sorted()]
            identity = Data(SHA256.hash(data:try JSONEncoder().encode(keys))).base64EncodedString()
        }
    }

    public init(source:SourceDocument,book:LibraryRecord,chapter:ChapterRecord,permission:SearchPermission,knownChapters:[ChapterRecord]?=nil)throws {
        let directory = try knownChapters.map { try Directory(source:source,book:book,permission:permission,chapters:$0) }
        try self.init(source:source,book:book,chapter:chapter,permission:permission,directory:directory)
    }
    public init(directory: Directory, chapter: ChapterRecord) throws {
        guard directory.byIndex[chapter.index] == chapter else { throw SearchFailure.unsupported }
        try self.init(source:directory.source,book:directory.book,chapter:chapter,permission:directory.permission,directory:directory)
    }
    private init(source:SourceDocument,book:LibraryRecord,chapter:ChapterRecord,permission:SearchPermission,directory:Directory?)throws {
        guard source.kind == .book,source.enabled,source.bookType == .text,
              book.isTextBook,book.origin==source.url,chapter.bookURL==book.id,chapter.index>=0,chapter.index<Int.max,
              chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),chapter.fields["isVolume"] != .bool(true),
              let url=URL(string:chapter.requestURL) else{throw SearchFailure.unsupported}
        let isMain=MainSourceEngine.isMain(source)
        let rules:[String:JSONValue]
        if isMain{guard permission.allowScript else{throw SearchFailure.permission};rules=["content":.string("text")]}else{guard case .object(let fields)=source.fields["ruleContent"] else{throw SearchFailure.unsupported};rules=fields}
        guard let content=rules["content"]?.string,!content.isEmpty else{throw SearchFailure.unsupported}
        if let raw=rules["webJs"],raw != .null,raw != .string(""){
            guard permission.allowScript,!permission.allowLogin,!permission.allowScriptNetwork,permission.scriptStorage==nil,
                  let text=raw.string,text.utf8.count<=32*1024,!text.contains("\0") else{throw SearchFailure.permission}
            let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines),lower=trimmed.lowercased()
            webScript=lower.hasPrefix("@js:") ? String(trimmed.dropFirst(4)) :
                (lower.hasPrefix("<js>") && lower.hasSuffix("</js>") ? String(trimmed.dropFirst(4).dropLast(5)):trimmed)
        }else{webScript=nil}
        for field in ["sourceRegex","imageDecode","payAction","callBackJs"] {
            if let value=rules[field],value != .null,value != .string("") {throw SearchFailure.unsupported}
        }
        try OnlineRuleSession.validate(content,list:false,permission:permission)
        func optional(_ key:String)throws->String?{
            guard let raw=rules[key]?.string,!raw.isEmpty else{return nil}
            try OnlineRuleSession.validate(raw,list:false,permission:permission);return raw
        }
        self.source=source;self.chapter=chapter;self.permission=permission;self.content=content;self.bookFields=book.fields
        nextChapterURL=directory?.byIndex[chapter.index+1]?.requestURL
        title=try optional("title");subContent=try optional("subContent")
        nextRule=try optional("nextContentUrl")
        if let raw=rules["replaceRegex"]?.string,!raw.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
            _=try BoundedRegex.wholeContentRule(raw)
            replacementRule=raw
        }else{replacementRule=nil}
        request=try RuleRequestAddress.request(url:url,rule:chapter.fields["readerChapterRequestRule"]?.string,source:source,permission:permission)
        currentAddress = Self.canonical(url)
        if nextRule != nil {
            guard let directory, directory.byIndex[chapter.index] == chapter else { throw SearchFailure.unsupported }
            boundaries = directory.addresses
            sameAddressBoundaries = directory.shared[currentAddress] ?? []
            currentFingerprint = sameAddressBoundaries.isEmpty ? nil : RuleRequestAddress.fingerprint(request)
        } else {
            boundaries = []
            sameAddressBoundaries = []
            currentFingerprint = nil
        }
        // Include the complete definition and book/chapter identity to avoid stale
        // reuse after source edits or switches. No raw credentials in filenames.
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        // Keep non-paginated cache keys stable. Only paginated temporary
        // entries refresh once when moving to the shared directory digest.
        let boundaryKey: JSONValue = nextRule == nil ? .array([]) : .string(directory?.identity ?? "")
        var identity:[JSONValue]=[.string("content-v3"),.object(source.fields),.string(book.id),.object(chapter.fields),boundaryKey]
        if isMain{identity.append(.string("main-v1"));identity.append(nextChapterURL.map{.string($0)} ?? .null)}
        let data=try encoder.encode(identity)
        cacheKey=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    static func canonical(_ url:URL)->URL{
        var parts=URLComponents(url:url,resolvingAgainstBaseURL:false)
        parts?.fragment=nil
        if parts?.port==443{parts?.port=nil}
        return parts?.url ?? url
    }
    func isOtherChapter(_ request:SourceRequest,canonicalURL:URL?=nil)->Bool {
        let address = Self.canonical(canonicalURL ?? request.url)
        if address != currentAddress { return boundaries.contains(address) }
        guard let currentFingerprint else { return false }
        let candidate = RuleRequestAddress.fingerprint(request,canonicalURL:canonicalURL)
        return candidate != currentFingerprint && sameAddressBoundaries.contains(candidate)
    }
    public func nextPage(_ response:SourceResponse)throws->URL?{
        guard let nextRule else{return nil}
        guard permission.origin.allows(response.url),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let raw=try response.text()
        guard raw.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let links=try RuleEngine().strings(nextRule,in:raw).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        guard links.count<=1 else{throw SearchFailure.unsupported}
        guard let link=links.first else{return nil}
        guard link.utf8.count<=8192,let url=URL(string:link,relativeTo:response.url)?.absoluteURL,permission.origin.allows(url) else{throw SearchFailure.permission}
        let next=Self.canonical(url)
        return next != currentAddress && boundaries.contains(next) ? nil:next
    }
    public func nextPageOnline(_ response:SourceResponse,transport:(any BookPageTransport)?=nil,session:OnlineRuleSession?=nil,page:Int=1)async throws->URL?{
        try await nextRequestOnline(response,transport:transport,session:session,page:page)?.url
    }
    public func nextRequestOnline(_ response:SourceResponse,transport:(any BookPageTransport)?=nil,session:OnlineRuleSession?=nil,page:Int=1)async throws->SourceRequest?{
        let requests=try await nextRequestsOnline(response,transport:transport,session:session,page:page)
        guard requests.count<=1 else{throw SearchFailure.unsupported}
        return requests.first
    }
    public func nextRequestsOnline(_ response:SourceResponse,transport:(any BookPageTransport)?=nil,session:OnlineRuleSession?=nil,page:Int=1)async throws->[SourceRequest]{
        guard let nextRule else{return []}
        guard permission.origin.allows(response.url),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let raw=try response.text()
        guard raw.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let engine=session ?? OnlineRuleSession(source:source,permission:permission,transport:transport)
        let links=try await engine.strings(nextRule,in:raw,baseURL:response.url,page:page,book:bookFields,chapter:chapter.fields,nextChapterURL:nextChapterURL).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        let requests=try await RuleRequestAddress.preparePaginationList(links,base:response.url,source:source,permission:permission,firstPage:page+1,maxCount:max(0,min(7,8-page)))
        // Stop at the first known chapter boundary, including different POST
        // bodies at one endpoint; never append that chapter to this one.
        return Array(requests.prefix(while:{!isOtherChapter($0)}))
    }
    func finalize(_ value:ChapterContent)throws->ChapterContent{
        guard let replacementRule else{return value}
        let text=PlainChapterText.normalize(try BoundedRegex.replaceWholeContent(value.text,rule:replacementRule))
        guard !text.isEmpty,text.utf8.count<=512*1024 else{throw SearchFailure.invalidResponse}
        return ChapterContent(title:value.title,text:text)
    }
    public func parse(_ response:SourceResponse)throws->ChapterContent {
        guard !MainSourceEngine.isMain(source),webScript==nil else{throw SearchFailure.unsupported}
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let input=try response.text()
        guard input.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let engine=RuleEngine()
        func extract(_ rule:String)throws->String {
            try Task.checkCancellation()
            let result=try engine.strings(rule,in:input).joined(separator:"\n\n")
            guard result.utf8.count<=512*1024 else{throw SearchFailure.limit}
            // Only explicit HTML field output is treated as markup. Plain JSON
            // and text field results remain literal text.
            if rule.lowercased().hasSuffix("@html") || rule.lowercased().hasSuffix("@outerhtml") {
                return try PlainChapterText.fromHTML(result)
            }
            return PlainChapterText.normalize(result)
        }
        var text=try extract(content)
        if let subContent{
            let extra=try extract(subContent)
            if !extra.isEmpty{text += "\n\n"+extra}
        }
        guard !text.isEmpty,text.utf8.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let resolvedTitle=try title.map{try extract($0)} ?? chapter.title
        let value=ChapterContent(title:String((resolvedTitle.isEmpty ? chapter.title:resolvedTitle).prefix(1024)),text:text)
        return nextRule == nil ? try finalize(value):value
    }
    func renderedResponse(_ response:SourceResponse)async throws->SourceResponse{
        guard let webScript else{return response}
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024,
              let type=response.contentType?.lowercased(),type.contains("text/html") || type.contains("application/xhtml+xml") else{throw SearchFailure.invalidResponse}
        let html=try await OfflineDOMRenderer.render(html:response.text(),script:webScript)
        try Task.checkCancellation()
        return SourceResponse(data:Data(html.utf8),url:response.url,status:response.status,contentType:"text/html",charset:"utf-8")
    }
    public func parseOnline(_ response:SourceResponse,transport:(any BookPageTransport)?=nil,session:OnlineRuleSession?=nil,page:Int=1,applyFinalReplacement:Bool=true)async throws->ChapterContent{
        try await parsePreparedOnline(renderedResponse(response),transport:transport,session:session,page:page,applyFinalReplacement:applyFinalReplacement)
    }
    func parsePreparedOnline(_ response:SourceResponse,transport:(any BookPageTransport)?=nil,session:OnlineRuleSession?=nil,page:Int=1,applyFinalReplacement:Bool=true)async throws->ChapterContent {
        guard !MainSourceEngine.isMain(source) else{throw SearchFailure.unsupported}
        guard permission.origin.allows(response.url),(200..<300).contains(response.status),response.data.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let input=try response.text()
        guard input.utf8.count<=512*1024 else{throw SearchFailure.limit}
        let engine=session ?? OnlineRuleSession(source:source,permission:permission,transport:transport)
        func extract(_ rule:String)async throws->String {
            try Task.checkCancellation()
            let result=try await engine.strings(rule,in:input,baseURL:response.url,page:page,book:bookFields,chapter:chapter.fields,nextChapterURL:nextChapterURL).joined(separator:"\n\n")
            guard result.utf8.count<=512*1024 else{throw SearchFailure.limit}
            // Only explicit HTML field output is treated as markup. Plain JSON
            // and text field results remain literal text.
            if rule.lowercased().hasSuffix("@html") || rule.lowercased().hasSuffix("@outerhtml") {
                return try PlainChapterText.fromHTML(result)
            }
            return PlainChapterText.normalize(result)
        }
        var text=try await extract(content)
        if let subContent{
            let extra=try await extract(subContent)
            if !extra.isEmpty{text += "\n\n"+extra}
        }
        guard !text.isEmpty,text.utf8.count<=512*1024 else{throw SearchFailure.invalidResponse}
        let resolvedTitle:String
        if let title{resolvedTitle=try await extract(title)}else{resolvedTitle=chapter.title}
        let value=ChapterContent(title:String((resolvedTitle.isEmpty ? chapter.title:resolvedTitle).prefix(1024)),text:text)
        return applyFinalReplacement && nextRule == nil ? try finalize(value):value
    }
}
public enum PlainChapterText {
    public static func normalize(_ raw:String)->String{
        raw.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            .replacingOccurrences(of:"\u{00a0}",with:" ")
            .components(separatedBy:"\n").map{$0.trimmingCharacters(in:.whitespaces)}
            .filter{!$0.isEmpty}.joined(separator:"\n\n")
    }
    public static func fromHTML(_ input:String)throws->String{
        guard input.utf8.count<=512*1024 else{throw SearchFailure.limit}
        // Parse inert HTML with libxml NONET; no external resources or scripts.
        let doc=try Kanna.HTML(html:input,encoding:.utf8,option:.htmlParseUseLibxml([.RECOVER,.NONET,.NOERROR,.NOWARNING]))
        // XPath selects text and structural boundaries in document order, excluding
        // script/style/noscript/template and their descendants.
        let excluded="not(ancestor::script or ancestor::style or ancestor::noscript or ancestor::template or ancestor::head)"
        let nodes=doc.xpath("//body//text()[\(excluded)] | //body//*[self::p or self::div or self::br or self::section or self::li or self::h1 or self::h2 or self::h3][\(excluded)]")
        var out=""
        for node in nodes {
            if let markup=node.toHTML,markup.hasPrefix("<"){out+="\n"}
            else if let text=node.text{out+=text}
            guard out.utf8.count<=512*1024 else{throw SearchFailure.limit}
        }
        return normalize(out)
    }
}
public struct ChapterLoader:Sendable {
    private let transport:any BookPageTransport
    private let cache:ChapterCache?
    public init(transport:any BookPageTransport,cache:ChapterCache){self.transport=transport;self.cache=cache}
    /// Diagnostic execution shares the full production loader without reading or persisting cache.
    public init(transport:any BookPageTransport){self.transport=transport;self.cache=nil}
    private func storeResult(_ result:ChapterContent,plan:ChapterContentPlan,request:SourceRequest)async throws{
        try ChapterResponseQuality.validate(result.text)
        if let cache,!plan.permission.allowLogin && !plan.permission.allowScriptNetwork && plan.permission.scriptStorage==nil{
            if let lease=plan.permission.authorization{
                guard plan.permission.allows(request) else{throw SearchFailure.permission}
                do{try await cache.writeAuthorized(result,key:plan.cacheKey,lease:lease)}
                catch SourceAuthorizationError.denied{throw SearchFailure.permission}
            }else{try await cache.write(result,key:plan.cacheKey)}
        }
        try Task.checkCancellation()
        guard plan.permission.allows(request) else{throw SearchFailure.permission}
    }
    public func cached(_ plan:ChapterContentPlan)async throws->ChapterContent?{
        guard !plan.permission.allowLogin && !plan.permission.allowScriptNetwork && plan.permission.scriptStorage==nil else{return nil}
        guard let value=try await cache?.read(plan.cacheKey),(try? ChapterResponseQuality.validate(value.text)) != nil else{return nil}
        return value
    }
    public func load(_ plan:ChapterContentPlan,refresh:Bool=false)async throws->ChapterContent {
        try Task.checkCancellation()
        if !plan.permission.allowLogin && !plan.permission.allowScriptNetwork && plan.permission.scriptStorage==nil,!refresh,let value=try await cached(plan){return value}
        if MainSourceEngine.isMain(plan.source){
            let text=try await MainSourceEngine.content(source:plan.source,book:plan.bookFields,chapter:plan.chapter,nextChapterURL:plan.nextChapterURL,permission:plan.permission,transport:transport)
            let result=ChapterContent(title:plan.chapter.title,text:PlainChapterText.normalize(text))
            try Task.checkCancellation()
            guard plan.permission.allows(plan.request) else{throw SearchFailure.permission}
            guard !result.text.isEmpty else{throw SearchFailure.invalidResponse}
            try await storeResult(result,plan:plan,request:plan.request)
            return result
        }
        var request=plan.request,visited=Set<String>(),parts:[String]=[],title=""
        var total=0
        var listed:[SourceRequest]?=nil
        for page in 1...8 {
            try Task.checkCancellation()
            let key=RuleRequestAddress.fingerprint(request)
            guard visited.insert(key).inserted else{throw SearchFailure.invalidResponse}
            let fetched=try await transport.fetchPage(request,source:plan.source,permission:plan.permission)
            let response=try await plan.renderedResponse(fetched)
            try Task.checkCancellation()
            guard plan.permission.allows(request) else{throw SearchFailure.permission}
            guard !plan.isOtherChapter(request,canonicalURL:response.url) else{throw SearchFailure.invalidResponse}
            let actual=RuleRequestAddress.fingerprint(request,canonicalURL:response.url)
            if actual != key, !visited.insert(actual).inserted{throw SearchFailure.invalidResponse}
            let session=OnlineRuleSession(source:plan.source,permission:plan.permission,transport:transport)
            let value=try await plan.parsePreparedOnline(response,transport:transport,session:session,page:page,applyFinalReplacement:false)
            try ChapterResponseQuality.validate(value.text)
            if parts.isEmpty{title=value.title}
            guard !parts.contains(value.text) else{throw SearchFailure.invalidResponse}
            total+=value.text.utf8.count+2
            guard total<=512*1024 else{throw SearchFailure.limit}
            parts.append(value.text)
            let next:SourceRequest?
            if var pending=listed{
                next=pending.isEmpty ? nil:pending.removeFirst()
                listed=pending
            }else{
                var candidates=try await plan.nextRequestsOnline(response,transport:transport,session:session,page:page)
                if page==1,candidates.count>1{
                    next=candidates.removeFirst();listed=candidates
                }else if candidates.count<=1{next=candidates.first}
                else{throw SearchFailure.unsupported}
            }
            guard let next else{
                let result=try plan.finalize(ChapterContent(title:title,text:parts.joined(separator:"\n\n")))
                try Task.checkCancellation()
                guard plan.permission.allows(request) else{throw SearchFailure.permission}
                // Authenticated responses must never populate the anonymous cache.
                try await storeResult(result,plan:plan,request:request)
                return result
            }
            request=next
        }
        throw SearchFailure.limit
    }
}

// Only high-confidence error pages are rejected; short legitimate chapters,
// verse, foreign-language prose and chapter titles are not length-gated.
public enum ChapterResponseQuality{
    public static func validate(_ text:String)throws{
        let cleaned=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !cleaned.isEmpty else{throw SearchFailure.invalidResponse}
        let lines=cleaned.components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        let compact=cleaned.lowercased().filter{!$0.isWhitespace}
        let denied:Set<String>=["403forbidden","404notfound","502badgateway","503serviceunavailable","accessdenied","请先登录","请登录后阅读","请开启javascript","访问被拒绝","页面不存在","验证码验证"]
        if denied.contains(compact){throw SearchFailure.invalidResponse}
        let controls:Set<String>=["上一章","下一章","上一页","下一页","目录","返回目录","章节目录","加入书签","返回首页","首页","上一章目录下一章","previous","next","contents","tableofcontents"]
        let nav=lines.filter{controls.contains($0.lowercased().filter{!$0.isWhitespace})}
        if nav.count>=2 && nav.count==lines.count{throw SearchFailure.invalidResponse}
        let replacement=cleaned.unicodeScalars.filter{$0.value==0xfffd}.count
        if replacement>=4 && replacement*10>=cleaned.unicodeScalars.count{throw SearchFailure.invalidResponse}
    }
}
