// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import SourceCore
import StorageCore
import NetworkCore
import ContentCore
import BookSearchCore

public enum OfflinePause: Equatable, Sendable {
    case quota(SourceQuotaState), offline, access, storage, rateLimited

    public var message: String {
        switch self {
        case .quota(let state):
            switch state {
            case .busy: return "书源正在处理其他请求，稍后可继续"
            case .requests(let until), .bytes(let until):
                let limit = state == .requests(until:until) ? "请求次数" : "流量"
                let time = until.formatted(date:.abbreviated,time:.standard)
                return "书源\(limit)已达上限，\(time) 后可点继续下载"
            case .available: return "书源暂时繁忙，稍后可继续"
            }
        case .offline: return "网络已断开，恢复连接后可继续下载"
        case .access: return "书源访问已失效，请检查书源后继续下载"
        case .storage: return "无法保存，请检查离线空间和下载记录"
        case .rateLimited: return "站点正在限流，请稍后再继续下载"
        }
    }

    public static func classify(_ error:Error, lease:SourceAuthorizationLease?) -> OfflinePause? {
        if let error = error as? NetworkError {
            switch error {
            case .authorizationQuota: return .quota(lease?.quotaState ?? .available)
            case .authorizationDenied: return .access
            case .httpStatus(429): return .rateLimited
            default: break
            }
        }
        if let error = error as? SourceAuthorizationError {
            if case .quota = error { return .quota(lease?.quotaState ?? .available) }
            return .access
        }
        if let error = error as? URLError, [.notConnectedToInternet,.networkConnectionLost,.dataNotAllowed].contains(error.code) { return .offline }
        if error is StorageError { return .storage }
        if let lease, !lease.isActive(capability:.page) { return .access }
        return nil
    }
}

public struct OfflineProgress:Sendable{
    public let completed:Int
    public let total:Int
    public let failed:Int
    public let issue:String?
    public let stopped:Bool
    public let pause: OfflinePause?

    init(completed:Int, total:Int, failed:Int, issue:String? = nil, stopped:Bool = false, pause: OfflinePause? = nil) {
        self.completed = completed
        self.total = total
        self.failed = failed
        self.issue = issue
        self.stopped = stopped
        self.pause = pause
    }

    public var summary:String {
        if completed == total { return "下载完成" }
        let counts = "已保存 \(completed)/\(total) 章"
        if let pause {
            let gaps = failed > 0 ? " · \(failed) 章失败" : ""
            return "已暂停 · \(counts)\(gaps)\n\(pause.message)"
        }
        let action = stopped ? "已暂停，可继续下载" : "正在下载"
        guard let issue else { return "\(action) · \(counts)" }
        let gaps = failed > 0 ? " · \(failed) 章失败" : ""
        return "\(action) · \(counts)\(gaps)\n\(issue)"
    }
}
/// Device-only hints. SQLite is the sole source of task ranges and progress.
/// Only the fixed, sanitized diagnostics produced by OfflineProgress can be
/// recorded here. Do not persist source addresses, titles or response text.
@MainActor public struct OfflineIssueHistory {
    private let defaults: UserDefaults
    private let key = "reader.download.lastIssues.v1"

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var entries: [[String:String]] {
        defaults.array(forKey:key) as? [[String:String]] ?? []
    }
    public func issue(for id: UUID) -> String? {
        entries.first { $0["id"] == id.uuidString }?["reason"]
    }
    public func update(_ progress: OfflineProgress, for id: UUID) {
        if progress.completed == progress.total { clear(id); return }
        // The budget belongs to the current process. Never present a date
        // cached by a previous process as a restriction on today's queue.
        let reason:String?
        if case .quota(let state)? = progress.pause {
            reason = state.exhausted ? "书源额度曾达上限，进度已保留" : "书源曾繁忙，进度已保留"
        } else { reason=progress.issue }
        guard let issue = reason, !issue.isEmpty, issue.utf8.count <= 512,
              self.issue(for:id) != issue else { return }
        var list = entries.filter { $0["id"] != id.uuidString }
        list.insert(["id":id.uuidString,"reason":issue],at:0)
        defaults.set(Array(list.prefix(100)),forKey:key)
    }
    public func clear(_ id: UUID) {
        let list = entries
        let kept = list.filter { $0["id"] != id.uuidString }
        if kept.count != list.count { defaults.set(kept,forKey:key) }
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
        let store = repository.scriptStorage
        let snapshot = try store.offlineSnapshot(for: job)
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
                try store.verifyOfflineSnapshot(snapshot)
                let batch=Array(pending[start..<min(start+size,pending.count)])
                let grant=SearchPermission(sourceID:source.id,origin:origin,allowScript:true,allowScriptNetwork:true,authorization:authorization)
                do{
                    let committed = try await batchLoader.load(source:source,book:book,chapters:batch,permission:grant){chapter,value in
                        guard grant.allows(SourceRequest(url:base)),grant.authorization?.isActive(capability:.script) ?? true else{throw SearchFailure.permission}
                        let offline=OfflineChapter(title:value.title,text:value.text)
                        if let lease=grant.authorization{
                            try store.saveAuthorizedOffline(offline,chapter:chapter,job:job,source:source,lease:lease,capability:.script,snapshot:snapshot)
                        }else{try store.saveOffline(offline,chapter:chapter,job:job,snapshot:snapshot)}
                    }
                    // Each callback is added to the result only after the durable
                    // save. Avoid rescanning a full directory after every batch.
                    try store.verifyOfflineSnapshot(snapshot)
                    for key in committed.keys where stored.insert(key).inserted { done += 1 }
                    await onProgress(OfflineProgress(completed:done,total:job.urls.count,failed:failed))
                }catch is CancellationError{throw CancellationError()}
                catch is ReadingStateError{throw ReadingStateError.conflict}
                catch{
                    try Task.checkCancellation()
                    // Successful callbacks before a script failure are durable.
                    stored=try await repository.offlineURLs(bookID:job.bookID)
                    done=job.urls.filter{stored.contains($0)}.count
                    let quota = authorization?.quotaState
                    let interruption = OfflinePause.classify(error,lease:authorization)
                        ?? quota.flatMap { $0.exhausted ? OfflinePause.quota($0) : nil }
                    if let pause = interruption {
                        await onProgress(OfflineProgress(completed:done,total:job.urls.count,failed:failed,
                            issue:pause.message,stopped:true,pause:pause))
                        return
                    }
                    failed += batch.filter { !stored.contains($0.url) }.count
                    await onProgress(OfflineProgress(completed:done,total:job.urls.count,failed:failed,
                        issue:SearchDiagnostic.message(error), stopped:true))
                    return
                }
            }
        }
        if done == job.urls.count { return }
        // Explicit batch grants also allow single-chapter rule evaluation,
        // including independent mainJs fallback. POST uses the single path.
        let singlePermission=allowBatchScript && !allowPOST
            ? SearchPermission(sourceID:source.id,origin:origin,allowScript:true,allowScriptNetwork:true,authorization:authorization):permission
        // Unreturned chapters fall back to the single-chapter path.
        // Never retry an exceptional batch automatically.
        let directory = try ChapterContentPlan.Directory(source:source,book:book,permission:singlePermission,chapters:chapters)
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
                try store.verifyOfflineSnapshot(snapshot)
                do{
                    let plan=try ChapterContentPlan(directory:directory,chapter:chapter)
                    guard singlePermission.allows(SourceRequest(url:base)) else{throw SearchFailure.permission}
                    let value=try await loader.load(plan)
                    try Task.checkCancellation()
                    guard singlePermission.allows(SourceRequest(url:base)) else{throw SearchFailure.permission}
                    let offline=OfflineChapter(title:value.title,text:value.text)
                    if let lease=singlePermission.authorization{
                        try store.saveAuthorizedOffline(offline,chapter:chapter,job:job,source:source,lease:lease,snapshot:snapshot)
                    }else{try store.saveOffline(offline,chapter:chapter,job:job,snapshot:snapshot)}
                    done+=1
                    consecutiveFailures = 0
                }catch is CancellationError{throw CancellationError()}
                catch is ReadingStateError{throw ReadingStateError.conflict}
                catch{
                    try Task.checkCancellation()
                    let quota = authorization?.quotaState
                    let interruption = OfflinePause.classify(error,lease:authorization)
                        ?? quota.flatMap { $0.exhausted ? OfflinePause.quota($0) : nil }
                    if let pause = interruption {
                        await onProgress(OfflineProgress(completed:done,total:job.urls.count,failed:failed,
                            issue:pause.message,stopped:true,pause:pause))
                        return
                    }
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
