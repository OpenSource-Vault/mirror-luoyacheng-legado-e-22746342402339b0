import XCTest
import Foundation
import CryptoKit
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore
import ContentCore
import StorageCore
import OfflineCore

/// Explicit private input; no network in ordinary CI.
/// Reports contain only input digests, ordinals, stage names and outcomes.
final class RealSourceChainTests:XCTestCase {
    private struct Manifest:Decodable {
        let schemaVersion:Int
        let androidCommit:String
        let corpusSHA256:String
        let cases:[Sample]
    }
    private struct Sample:Decodable {
        let ordinal:Int
        let keyword:String
        let searchTitle:String
        let searchAuthor:String
        let detailTitle:String
        let detailAuthor:String
        let chapterIndex:Int
        let chapterCount:Int
        let chapterTitle:String
        let tocSHA256:String
        let contentTitle:String
        let contentSHA256:String
        let allowPOST:Bool
        let allowScript:Bool
        let allowScriptNetwork:Bool?
    }
    private struct Result:Encodable {
        let ordinal:Int
        let completed:[String]
        let stage:String
        let matched:Bool
        let classification:String
    }
    private struct Report:Encodable {
        let schemaVersion:Int
        let scope:String
        let androidCommit:String
        let iosRevision:String
        let corpusSHA256:String
        let manifestSHA256:String
        let referenceProvidedByOperator:Bool
        let results:[Result]
    }
    private func boundedFile(_ path:String,limit:Int)throws->Data{
        let file=URL(fileURLWithPath:path)
        let size=try FileManager.default.attributesOfItem(atPath:file.path)[.size] as? NSNumber
        guard let size,size.intValue>=0,size.intValue<=limit else{throw SearchFailure.limit}
        let data=try Data(contentsOf:file)
        guard data.count<=limit else{throw SearchFailure.limit}
        return data
    }
    private func digest(_ data:Data)->String{
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    private func hex(_ value:String,count:Int)->Bool{
        value.utf8.count==count && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private func valid(_ s:Sample)->Bool{
        s.ordinal>0 && !s.keyword.isEmpty && s.keyword.utf8.count<=512 &&
        [s.searchTitle,s.detailTitle,s.chapterTitle,s.contentTitle].allSatisfy{!$0.isEmpty && $0.utf8.count<=8192} &&
        s.searchAuthor.utf8.count<=8192 && s.detailAuthor.utf8.count<=8192 &&
        s.chapterIndex>=0 && s.chapterIndex<s.chapterCount && (1...5000).contains(s.chapterCount) &&
        hex(s.contentSHA256,count:64) && hex(s.tocSHA256,count:64) &&
        (s.allowScriptNetwork != true || s.allowScript)
    }
    // Cross-platform canonical framing: each UTF-8 field prefixed by its decimal
    // byte length and colon; rows in displayed order. No JSON encoder ambiguity.
    private func tocDigest(_ chapters:[ChapterRecord])->String{
        var data=Data()
        func append(_ value:String){
            let bytes=Data(value.utf8)
            data.append(Data((String(bytes.count)+":").utf8));data.append(bytes)
        }
        for c in chapters{
            append(String(c.index));append(c.title);append(c.fields["tag"]?.string ?? "")
            for key in ["isVolume","isVip","isPay"]{append(c.fields[key] == .bool(true) ? "1":"0")}
        }
        return digest(data)
    }
    private enum ComparisonError:Error {case mismatch}
    private func classification(_ error:Error)->String{
        if error is ComparisonError{return "reference-mismatch"}
        if let failure=error as? SearchFailure{
            switch failure{
            case .disabled:return "disabled-or-type"
            case .unsupported:return "unsupported-rule"
            case .permission:return "authorization-policy"
            case .limit:return "resource-limit"
            case .invalidResponse:return "invalid-response"
            }
        }
        if error is SourceAuthorizationError{return "authorization-policy"}
        return "transport-storage-or-runtime"
    }
    private func run(_ sample:Sample,source:SourceDocument,folder:URL,checkOffline:Bool)async throws->Result{
        var stage="import",completed:[String]=[]
        do{
            try Task.checkCancellation()
            let dbURL=folder.appendingPathComponent("audit.sqlite")
            let db=SQLiteSourceStore(file:dbURL)
            _=try db.merge(SourceCodec.decode(SourceCodec.encode([source])))
            let reopened=SQLiteSourceStore(file:dbURL)
            guard try reopened.load()==[source] else{throw ComparisonError.mismatch}
            completed.append(stage);stage="authorization"
            guard source.enabled,source.kind == .book,source.bookType == .text,
                  let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
            let store=SourceAuthorizationStore(maxRequests:80,maxConcurrent:1,maxReceivedBytes:16*1024*1024)
            let transport=AnonymousSearchTransport(authorizationStore:store)
            let scriptNetwork=sample.allowScriptNetwork == true
            let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:sample.allowPOST,allowScriptNetwork:scriptNetwork,purpose:.search)
            defer{try? store.revoke(sourceKey:source.id)}
            let grant=SearchPermission(sourceID:source.id,origin:origin,allowPOST:sample.allowPOST,allowScript:sample.allowScript,allowScriptNetwork:scriptNetwork,authorization:lease)
            completed.append(stage);stage="search"
            let hits:[SearchHit]
            if MainSourceEngine.isMain(source){
                hits=try await MainSourceEngine.search(source:source,keyword:sample.keyword,permission:grant,transport:transport)
            }else{
                let plan=try await SearchPlan.prepare(source:source,keyword:sample.keyword,permission:grant,allowScript:sample.allowScript,transport:transport)
                let response=try await transport.fetch(plan)
                hits=try await plan.parseOnline(response,transport:transport)
            }
            let matching=hits.filter{$0.name==sample.searchTitle && $0.author==sample.searchAuthor}
            guard matching.count==1,let hit=matching.first else{throw ComparisonError.mismatch}
            completed.append(stage);stage="detail-toc-load"
            let detail=try await BookDetailPlan(source:source,hit:hit,permission:grant).load(using:transport)
            completed.append(stage);stage="detail"
            guard detail.book.title==sample.detailTitle,detail.book.author==sample.detailAuthor else{throw ComparisonError.mismatch}
            completed.append(stage);stage="toc"
            guard detail.chapters.count==sample.chapterCount,tocDigest(detail.chapters)==sample.tocSHA256 else{throw ComparisonError.mismatch}
            let chapters=detail.chapters.filter{$0.index==sample.chapterIndex && $0.title==sample.chapterTitle}
            guard chapters.count==1,let chapter=chapters.first else{throw ComparisonError.mismatch}
            completed.append(stage);stage="storage"
            try db.addBookWithChapters(detail.book,chapters:detail.chapters)
            guard try reopened.book(id:detail.book.id)==detail.book,
                  try reopened.chapters(bookID:detail.book.id)==detail.chapters else{throw ComparisonError.mismatch}
            completed.append(stage);stage="content"
            let contentPlan=try ChapterContentPlan(source:source,book:detail.book,chapter:chapter,permission:grant,knownChapters:detail.chapters)
            let cache = ChapterCache(folder:folder.appendingPathComponent("cache"))
            let loader=ChapterLoader(transport:transport,cache:cache)
            let content=try await loader.load(contentPlan,refresh:true)
            guard content.title==sample.contentTitle,digest(Data(content.text.utf8))==sample.contentSHA256 else{throw ComparisonError.mismatch}
            completed.append(stage)
            if !scriptNetwork{
                stage="cache"
                guard try await loader.cached(contentPlan)==content else{throw ComparisonError.mismatch}
                completed.append(stage)
            }
            // E4 also verifies an explicit download. Use the original scoped
            // permission and budget, never a second grant or an automatic retry.
            if checkOffline {
                stage = "progress-reopen"
                let text = content.text as NSString
                guard text.length > 0 else { throw ComparisonError.mismatch }
                let offset = text.rangeOfComposedCharacterSequence(at:min(1,text.length - 1)).location
                let position = ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,
                                               chapterTitle:chapter.title,offset:offset)
                _ = try reopened.updateReading(expected:detail.book,position:position,bookmark:.add(ReadingBookmark(position:position)))
                let fresh = SQLiteSourceStore(file:dbURL)
                guard let resumed = try fresh.book(id:detail.book.id), resumed.readingPosition == position,
                      resumed.readingBookmarks.first?.position == position else { throw ComparisonError.mismatch }
                completed.append(stage)
                stage = "download"
                let job = OfflineJob(bookID:resumed.id,origin:source.url,urls:[chapter.url])
                try fresh.setOfflineJob(job)
                let runner = OfflineDownloader(repository:SourceRepository(store:fresh),transport:transport,cache:cache)
                try await runner.run(job:job,book:resumed,chapters:detail.chapters,source:source,
                                     allowScript:sample.allowScript,allowPOST:sample.allowPOST,
                                     allowScriptNetwork:scriptNetwork,authorization:lease) { _ in }
                guard try fresh.offlineURLs(bookID:resumed.id).contains(chapter.url) else { throw ComparisonError.mismatch }
                completed.append(stage)
                stage = "offline-reopen"
                try await cache.clear()
                let offline = SQLiteSourceStore(file:dbURL)
                guard let body = try offline.offlineChapter(bookID:resumed.id,url:chapter.url),
                      body.title == sample.contentTitle, digest(Data(body.text.utf8)) == sample.contentSHA256 else {
                    throw ComparisonError.mismatch
                }
                completed.append(stage)
            }
            return Result(ordinal:sample.ordinal,completed:completed,stage:"complete",matched:true,classification:"matched")
        }catch is CancellationError{throw CancellationError()}
        catch{return Result(ordinal:sample.ordinal,completed:completed,stage:stage,matched:false,classification:classification(error))}
    }
    private func runManifest(five:Bool)async throws{
        let env=ProcessInfo.processInfo.environment
        let prefix=five ? "LEGADO_E4":"LEGADO_E5"
        guard env[prefix+"_REAL"]=="1",let sourcePath=env["LEGADO_E5_SOURCE_FILE"],
              let manifestPath=env[prefix+"_MANIFEST"],let reportPath=env[prefix+"_REPORT"],
              let ios=env["LEGADO_IOS_REVISION"] else{
            throw XCTSkip("Explicit private input absent; real comparison not run")
        }
        let paths=[sourcePath,manifestPath,reportPath].map{URL(fileURLWithPath:$0).standardizedFileURL.resolvingSymlinksInPath().path}
        guard Set(paths).count==3 else{throw SearchFailure.invalidResponse}
        let manifestBytes=try boundedFile(manifestPath,limit:512*1024)
        let manifest=try JSONDecoder().decode(Manifest.self,from:manifestBytes)
        let android="aa8819f383933923c4355801420e531aa80482f5"
        guard manifest.schemaVersion==2,manifest.androidCommit==android,hex(ios,count:40),
              five ? manifest.cases.count==5:(1...20).contains(manifest.cases.count),
              Set(manifest.cases.map(\.ordinal)).count==manifest.cases.count,manifest.cases.allSatisfy(valid) else{throw SearchFailure.invalidResponse}
        let corpus=try boundedFile(sourcePath,limit:32*1024*1024)
        guard digest(corpus)==manifest.corpusSHA256 else{throw ComparisonError.mismatch}
        let sources=try SourceCodec.decode(corpus)
        guard (five || sources.count==464),sources.allSatisfy({$0.kind == .book}),Set(sources.map(\.id)).count==sources.count,
              manifest.cases.allSatisfy({sources.indices.contains($0.ordinal-1)}) else{throw SearchFailure.invalidResponse}
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        var results:[Result]=[]
        for sample in manifest.cases{
            try Task.checkCancellation()
            let caseFolder=folder.appendingPathComponent(String(sample.ordinal))
            try FileManager.default.createDirectory(at:caseFolder,withIntermediateDirectories:true)
            results.append(try await run(sample,source:sources[sample.ordinal-1],folder:caseFolder,checkOffline:five))
        }
        let report=Report(schemaVersion:2,scope:five ? "E4-five-real":"E5-real-batch",androidCommit:android,iosRevision:ios,corpusSHA256:manifest.corpusSHA256,manifestSHA256:digest(manifestBytes),referenceProvidedByOperator:true,results:results)
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        try encoder.encode(report).write(to:URL(fileURLWithPath:reportPath),options:.atomic)
        XCTAssertTrue(results.allSatisfy(\.matched),"See private redacted report for failed stages")
    }
    func testExplicitFiveRealSources()async throws{try await runManifest(five:true)}
    func testExplicitCorpusBatch()async throws{try await runManifest(five:false)}
    func testTOCDigestIncludesOrderAndFlags(){
        let first=ChapterRecord(fields:["title":.string("甲"),"index":.integer(0)])
        let second=ChapterRecord(fields:["title":.string("乙"),"index":.integer(1)])
        let vip=ChapterRecord(fields:["title":.string("甲"),"index":.integer(0),"isVip":.bool(true)])
        XCTAssertNotEqual(tocDigest([first,second]),tocDigest([second,first]))
        XCTAssertNotEqual(tocDigest([first,second]),tocDigest([vip,second]))
    }
}
