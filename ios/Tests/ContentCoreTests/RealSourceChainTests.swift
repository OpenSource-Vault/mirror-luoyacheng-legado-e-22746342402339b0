import XCTest
import Foundation
import CryptoKit
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore
import ContentCore

/// Explicit local opt-in only. No source data, title, keyword, URL, credentials,
/// response body, or underlying error is written to the shareable report.
/// The operator supplies reference results independently captured on Android.
final class RealSourceChainTests:XCTestCase {
    private struct Manifest:Decodable {
        let androidCommit:String
        let cases:[Sample]
    }
    private struct Sample:Decodable {
        let ordinal:Int
        let keyword:String
        let searchTitle:String
        let detailTitle:String
        let chapterIndex:Int
        let chapterCount:Int
        let chapterTitle:String
        let contentSHA256:String
        let allowPOST:Bool
        let allowScript:Bool
    }
    private struct Result:Encodable {
        let ordinal:Int
        let stage:String
        let matched:Bool
    }
    private struct Report:Encodable {
        let schemaVersion:Int
        let scope:String
        let androidCommit:String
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
    private func valid(_ sample:Sample)->Bool{
        sample.ordinal>0 && !sample.keyword.isEmpty && sample.keyword.utf8.count<=512 &&
        !sample.searchTitle.isEmpty && !sample.detailTitle.isEmpty && !sample.chapterTitle.isEmpty &&
        sample.chapterIndex>=0 && sample.chapterIndex<sample.chapterCount && (1...5000).contains(sample.chapterCount) &&
        sample.contentSHA256.utf8.count==64 && sample.contentSHA256.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private func run(_ sample:Sample,source:SourceDocument,cache:ChapterCache)async throws->Result{
        var stage="authorization"
        do{
            try Task.checkCancellation()
            guard source.enabled,source.kind == .book,source.bookType == .text,
                  let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
            let store=SourceAuthorizationStore(maxRequests:80,maxConcurrent:1,maxReceivedBytes:16*1024*1024)
            let transport=AnonymousSearchTransport(authorizationStore:store)
            let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:sample.allowPOST,purpose:.search)
            defer{try? store.revoke(sourceKey:source.id)}
            let grant=SearchPermission(sourceID:source.id,origin:origin,allowPOST:sample.allowPOST,allowScript:sample.allowScript,authorization:lease)
            stage="search"
            let plan=try await SearchPlan.prepare(source:source,keyword:sample.keyword,permission:grant,allowScript:sample.allowScript,transport:transport)
            let response=try await transport.fetch(plan)
            let hits=try await plan.parseOnline(response,transport:transport)
            let matching=hits.filter{$0.name==sample.searchTitle}
            guard matching.count==1,let hit=matching.first else{throw SearchFailure.invalidResponse}
            stage="detail-toc"
            let detail=try await BookDetailPlan(source:source,hit:hit,permission:grant).load(using:transport)
            guard detail.book.title==sample.detailTitle,detail.chapters.count==sample.chapterCount else{throw SearchFailure.invalidResponse}
            let chapters=detail.chapters.filter{$0.index==sample.chapterIndex && $0.title==sample.chapterTitle}
            guard chapters.count==1,let chapter=chapters.first else{throw SearchFailure.invalidResponse}
            stage="content"
            let planContent=try ChapterContentPlan(source:source,book:detail.book,chapter:chapter,permission:grant,knownChapters:detail.chapters)
            let content=try await ChapterLoader(transport:transport,cache:cache).load(planContent,refresh:true)
            let digest=SHA256.hash(data:Data(content.text.utf8)).map{String(format:"%02x",$0)}.joined()
            guard digest==sample.contentSHA256 else{throw SearchFailure.invalidResponse}
            return Result(ordinal:sample.ordinal,stage:"complete",matched:true)
        }catch is CancellationError{throw CancellationError()}
        catch{return Result(ordinal:sample.ordinal,stage:stage,matched:false)}
    }
    func testExplicitFiveRealSources()async throws{
        let env=ProcessInfo.processInfo.environment
        guard env["LEGADO_E4_REAL"]=="1",let sourcePath=env["LEGADO_E5_SOURCE_FILE"],
              let manifestPath=env["LEGADO_E4_MANIFEST"],let reportPath=env["LEGADO_E4_REPORT"] else{
            throw XCTSkip("Explicit private real-source input absent; E4 not run")
        }
        let manifest=try JSONDecoder().decode(Manifest.self,from:boundedFile(manifestPath,limit:64*1024))
        let android="aa8819f383933923c4355801420e531aa80482f5"
        guard manifest.androidCommit==android,manifest.cases.count==5,
              Set(manifest.cases.map(\.ordinal)).count==5,manifest.cases.allSatisfy(valid) else{throw SearchFailure.invalidResponse}
        let sources=try SourceCodec.decode(boundedFile(sourcePath,limit:32*1024*1024))
        guard manifest.cases.allSatisfy({sources.indices.contains($0.ordinal-1)}),
              Set(manifest.cases.map{sources[$0.ordinal-1].id}).count==5 else{throw SearchFailure.invalidResponse}
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let cache=ChapterCache(folder:folder)
        var results:[Result]=[]
        for sample in manifest.cases{
            results.append(try await run(sample,source:sources[sample.ordinal-1],cache:cache))
        }
        let report=Report(schemaVersion:1,scope:"explicit-real-ios-chain-vs-operator-android-reference",androidCommit:android,referenceProvidedByOperator:true,results:results)
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        try encoder.encode(report).write(to:URL(fileURLWithPath:reportPath),options:.atomic)
        XCTAssertTrue(results.allSatisfy(\.matched),"See redacted local E4 report; no raw response logged")
    }
}
