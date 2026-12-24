// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import SourceCore
import StorageCore
import NetworkCore
import ContentCore
import BookSearchCore

public struct OfflineProgress:Sendable{
    public let completed:Int
    public let total:Int
    public let failed:Int
    public let issue:String?
    public let stopped:Bool

    init(completed:Int, total:Int, failed:Int, issue:String? = nil, stopped:Bool = false) {
        self.completed = completed
        self.total = total
        self.failed = failed
        self.issue = issue
        self.stopped = stopped
    }

    public var summary:String {
        if completed == total { return "下载完成" }
        let counts = "已保存 \(completed)/\(total) 章"
        let action = stopped ? "已暂停，可继续下载" : "正在下载"
        guard let issue else { return "\(action) · \(counts)" }
        return "\(action) · \(counts) · \(failed) 章失败\n\(issue)"
    }
}
public actor OfflineDownloader{
    private let repository:SourceRepository
    private let loader:ChapterLoader
    private let batchLoader:BatchChapterLoader
    private var active=Set<String>()
    public init(repository:SourceRepository,transport:any BookPageTransport,cache:ChapterCache){
        self.repository=repository;loader=ChapterLoader(transport:transport,cache:cache);batchLoader=BatchChapterLoader(transport:transport)
    }
    public func run(job:OfflineJob,book:LibraryRecord,chapters:[ChapterRecord],source:SourceDocument,allowBatchScript:Bool=false,allowScript:Bool=false,allowPOST:Bool=false,allowScriptNetwork:Bool=false,authorization:SourceAuthorizationLease?=nil,
                    onProgress:@escaping @Sendable(OfflineProgress)async->Void)async throws{
        guard book.id==job.bookID,book.origin==job.origin,source.url==job.origin,
              !book.isLocalBook,source.enabled,let base=URL(string:source.url),let origin=HTTPSOrigin(base),
              active.insert(job.bookID).inserted else{throw SearchFailure.permission}
        defer{active.remove(job.bookID)}
        guard try await repository.offlineJob(bookID:job.bookID)==job else{throw ReadingStateError.conflict}
        let permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:allowPOST,allowScript:allowScript,allowScriptNetwork:allowScriptNetwork,authorization:authorization)
        guard permission.allows(SourceRequest(url:base)),!(allowBatchScript || allowScriptNetwork) || (authorization?.isActive(capability:.script) ?? true) else{throw SearchFailure.permission}
        let selectedURLs=Set(job.urls)
        let selected=chapters.filter{selectedURLs.contains($0.url)}
        guard selected.count==job.urls.count else{throw ReadingStateError.conflict}
        var stored=try await repository.offlineURLs(bookID:job.bookID)
        var done=job.urls.filter{stored.contains($0)}.count,failed=0
        await onProgress(OfflineProgress(completed:done,total:job.urls.count,failed:failed))
        if allowBatchScript,!allowPOST,let size=BatchChapterLoader.size(for:source){
            let pending=selected.filter{!stored.contains($0.url)}
            for start in stride(from:0,to:pending.count,by:size){
                try Task.checkCancellation()
                guard try await repository.offlineJob(bookID:job.bookID)==job else{throw ReadingStateError.conflict}
                let batch=Array(pending[start..<min(start+size,pending.count)])
                let grant=SearchPermission(sourceID:source.id,origin:origin,allowScript:true,allowScriptNetwork:true,authorization:authorization)
                do{
                    let store=repository.scriptStorage
                    _=try await batchLoader.load(source:source,book:book,chapters:batch,permission:grant){chapter,value in
                        guard grant.allows(SourceRequest(url:base)),grant.authorization?.isActive(capability:.script) ?? true else{throw SearchFailure.permission}
                        let offline=OfflineChapter(title:value.title,text:value.text)
                        if let lease=grant.authorization{
                            try store.saveAuthorizedOffline(offline,chapter:chapter,job:job,source:source,lease:lease,capability:.script)
                        }else{try store.saveOffline(offline,chapter:chapter,job:job)}
                    }
                    stored=try await repository.offlineURLs(bookID:job.bookID)
                    done=job.urls.filter{stored.contains($0)}.count
                    await onProgress(OfflineProgress(completed:done,total:job.urls.count,failed:failed))
                }catch is CancellationError{throw CancellationError()}
                catch is ReadingStateError{throw ReadingStateError.conflict}
                catch{
                    try Task.checkCancellation()
                    // Successful callbacks before a script failure are durable.
                    stored=try await repository.offlineURLs(bookID:job.bookID)
                    done=job.urls.filter{stored.contains($0)}.count
                    failed += batch.filter { !stored.contains($0.url) }.count
                    await onProgress(OfflineProgress(completed:done,total:job.urls.count,failed:failed,
                        issue:SearchDiagnostic.message(error), stopped:true))
                    return
                }
            }
        }
        // Explicit batch grants also allow single-chapter rule evaluation,
        // including independent mainJs fallback. POST uses the single path.
        let singlePermission=allowBatchScript && !allowPOST
            ? SearchPermission(sourceID:source.id,origin:origin,allowScript:true,allowScriptNetwork:true,authorization:authorization):permission
        // Unreturned chapters fall back to the single-chapter path.
        // Never retry an exceptional batch automatically.
        // Serial requests, using the same source rate gate and explicit permission.
        var consecutiveFailures = 0
        var lastIssue: String?
        let remaining = selected.filter { !stored.contains($0.url) }
        // Keep a single authorization and rate gate across all windows.
        for window in stride(from: 0, to: remaining.count, by: 64) {
            try Task.checkCancellation()
            await Task.yield()
            for chapter in remaining[window..<min(window + 64, remaining.count)] {
                try Task.checkCancellation()
                guard try await repository.offlineJob(bookID:job.bookID)==job else{throw ReadingStateError.conflict}
                do{
                    let plan=try ChapterContentPlan(source:source,book:book,chapter:chapter,permission:singlePermission,knownChapters:chapters)
                    guard singlePermission.allows(SourceRequest(url:base)) else{throw SearchFailure.permission}
                    let value=try await loader.load(plan)
                    try Task.checkCancellation()
                    guard singlePermission.allows(SourceRequest(url:base)) else{throw SearchFailure.permission}
                    let offline=OfflineChapter(title:value.title,text:value.text)
                    if let lease=singlePermission.authorization{
                        try repository.scriptStorage.saveAuthorizedOffline(offline,chapter:chapter,job:job,source:source,lease:lease)
                    }else{try await repository.saveOffline(offline,chapter:chapter,job:job)}
                    done+=1
                    consecutiveFailures = 0
                }catch is CancellationError{throw CancellationError()}
                catch is ReadingStateError{throw ReadingStateError.conflict}
                catch{
                    try Task.checkCancellation()
                    failed+=1
                    consecutiveFailures += 1
                    lastIssue = "第 \(chapter.index + 1) 章 · " + Self.reason(error)
                    if !Self.isChapterFailure(error) || consecutiveFailures >= 3 {
                        await onProgress(OfflineProgress(completed:done,total:job.urls.count,failed:failed,issue:lastIssue,stopped:true))
                        return
                    }
                }
                await onProgress(OfflineProgress(completed:done,total:job.urls.count,failed:failed,issue:lastIssue,
                                                 stopped:failed > 0 && done + failed == job.urls.count))
            }
        }
    }

    private static func isChapterFailure(_ error: Error) -> Bool {
        if let failure = error as? SearchFailure, case .invalidResponse = failure { return true }
        if let network = error as? NetworkError, case .httpStatus(let code) = network {
            return code == 404 || code == 410
        }
        return false
    }

    private static func reason(_ error: Error) -> String {
        if error is StorageError { return "无法保存，请检查离线空间和下载记录" }
        if error is SourceAuthorizationError { return "本次访问已结束，请稍后再试" }
        return SearchDiagnostic.message(error)
    }
}
