// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import SourceCore
import NetworkCore
import StorageCore
import ContentCore
import BookSearchCore

public struct OfflineBatchResult: Sendable {
    public let finished: Int
    public let pending: Int
    public let pauses: [String:OfflinePause]
}

/// A visible book can belong to several groups. Scope by book identity,
/// retaining original queue order and excluding all single-book tasks.
public struct OfflineBatchSelection: Sendable {
    public struct Hold: Sendable {
        public let sourceName:String
        public let count:Int
        public let pause:OfflinePause
    }
    public let pending:[OfflineJob]
    public let ready:[OfflineJob]
    public let holds:[Hold]

    public init(jobs:[OfflineJob],visible:[LibraryRecord],sources:[SourceDocument],saved:[UUID:Int],
                grants:SourceAuthorizationStore) {
        let ids = Set(visible.map(\.id))
        let queue = OfflineBatchRunner.pending(jobs.filter { ids.contains($0.bookID) })
        pending = queue
        var approved = [String:SourceDocument]()
        for source in sources where source.kind == .book && source.enabled { approved[source.url]=source }
        var states = [String:SourceQuotaState]()
        var waiting = [String:Int]()
        var available = [OfflineJob]()
        for job in queue {
            if saved[job.id] != job.urls.count,let source=approved[job.origin] {
                let state=states[job.origin] ?? grants.downloadResumeState(sourceKey:source.id)
                states[job.origin]=state
                if state != .available {
                    waiting[job.origin,default:0]+=1
                    continue
                }
            }
            available.append(job)
        }
        ready=available
        holds=waiting.keys.sorted().compactMap { origin in
            guard let state=states[origin],let source=approved[origin],let count=waiting[origin] else { return nil }
            return Hold(sourceName:source.name,count:count,pause:.quota(state))
        }
    }
}

/// One explicit action authorizes at most one static GET scope per source.
/// No timer, automatic regrant, login, POST or source script is involved.
public actor OfflineBatchRunner {
    private let repository: SourceRepository
    private let downloader: OfflineDownloader
    private let grants: SourceAuthorizationStore
    private let now: @Sendable () -> Date
    private var running = false
    private var last: OfflineProgress?

    public init(repository: SourceRepository, transport: any BookPageTransport, cache: ChapterCache,
                grants: SourceAuthorizationStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.repository = repository
        self.downloader = OfflineDownloader(repository:repository,transport:transport,cache:cache)
        self.grants = grants
        self.now = now
    }

    public static func pending(_ jobs:[OfflineJob]) -> [OfflineJob] {
        jobs.filter { $0.batch != nil }.sorted { left, right in
            guard let a = left.batch, let b = right.batch else { return false }
            if a.id != b.id { return a.id.uuidString < b.id.uuidString }
            if a.order != b.order { return a.order < b.order }
            return left.bookID < right.bookID
        }
    }

    private func record(_ value: OfflineProgress) { last = value }

    public func run(jobs:[OfflineJob], approved:[SourceDocument], resuming:Bool,
                    onProgress:@escaping @Sendable (OfflineJob, OfflineProgress) async -> Void) async throws -> OfflineBatchResult {
        guard !running, jobs.allSatisfy({ $0.batch?.isValid == true }),
              Set(jobs.map(\.bookID)).count == jobs.count else { throw ReadingStateError.conflict }
        running = true
        defer { running = false; last = nil }
        let queue = Self.pending(jobs)
        let current = try await repository.load()
        let storedJobs = try await repository.offlineJobs()
        let snapshots = Dictionary(grouping:storedJobs,by:\.bookID)
        let origins = Set(queue.map(\.origin))
        var permitted: [String:(SourceDocument,String)] = [:]
        for source in approved where source.kind == .book && source.enabled && source.bookType == .text && origins.contains(source.url) {
            guard current.contains(source) else { continue }
            permitted[source.url] = (source,BackupFormat.digest(try SourceCodec.encode([source])))
        }
        var leases: [String:SourceAuthorizationLease] = [:]
        var blocked: [String:OfflinePause] = [:]
        var pauses: [String:OfflinePause] = [:]
        var finished = 0
        // Issue at the user action, never while moving to a later book. If the
        // source is revoked mid-run even previously untouched books must stop.
        for job in queue {
            try Task.checkCancellation()
            guard snapshots[job.bookID] == [job], let (source,digest) = permitted[job.origin],
                  job.batch?.sourceDigest == digest, leases[job.origin] == nil, blocked[job.origin] == nil,
                  let url = URL(string:source.url), let origin = HTTPSOrigin(url) else { continue }
            do {
                leases[job.origin] = try grants.grant(sourceKey:source.id,origin:origin,
                    expiresAt:now().addingTimeInterval(1800),purpose:.detail,explicitDownloadResume:resuming)
            } catch SourceAuthorizationError.quota {
                blocked[job.origin] = .quota(grants.downloadResumeState(sourceKey:source.id))
            } catch { blocked[job.origin] = .access }
        }
        download: for job in queue {
            try Task.checkCancellation()
            last = nil
            guard let existing = try await repository.offlineJob(bookID:job.bookID), existing == job else { continue }
            let saved = try await repository.offlineURLs(bookID:job.bookID)
            let done = job.urls.reduce(0) { $0 + (saved.contains($1) ? 1:0) }
            if done == job.urls.count {
                if try await repository.finishOfflineJob(job) {
                    finished += 1
                    await onProgress(job,OfflineProgress(completed:done,total:done,failed:0))
                }
                continue
            }
            guard let (source,digest) = permitted[job.origin], job.batch?.sourceDigest == digest,
                  let lease = leases[job.origin], lease.isActive(capability:.page), blocked[job.origin] == nil,
                  let book = try await repository.libraryBook(id:job.bookID), book.origin == source.url,
                  try await repository.load().contains(source) else {
                let reason = blocked[job.origin] ?? OfflinePause.access
                pauses[job.bookID] = reason
                await onProgress(job,OfflineProgress(completed:done,total:job.urls.count,failed:0,
                                                    issue:reason.message,stopped:true,pause:reason))
                continue
            }
            do {
                let chapters = try await repository.libraryChapters(bookID:book.id)
                try await downloader.run(job:job,book:book,chapters:chapters,source:source,authorization:lease) { value in
                    await self.record(value)
                    await onProgress(job,value)
                }
                try Task.checkCancellation()
                if let pause = last?.pause {
                    pauses[job.bookID] = pause
                    switch pause {
                    case .offline, .storage:
                        break download
                    case .quota, .access, .rateLimited: blocked[job.origin] = pause
                    }
                }
                if last?.completed == job.urls.count, try await repository.finishOfflineJob(job) { finished += 1 }
            } catch is CancellationError {
                try Task.checkCancellation()
                blocked[job.origin] = .access
                pauses[job.bookID] = .access
                await onProgress(job,OfflineProgress(completed:last?.completed ?? done,total:job.urls.count,failed:0,
                                                    issue:OfflinePause.access.message,stopped:true,pause:.access))
            } catch {
                try Task.checkCancellation()
                if let pause = OfflinePause.classify(error,lease:lease) {
                    pauses[job.bookID] = pause
                    blocked[job.origin] = pause
                    await onProgress(job,OfflineProgress(completed:last?.completed ?? done,total:job.urls.count,failed:0,
                                                        issue:pause.message,stopped:true,pause:pause))
                    if pause == .storage || pause == .offline { break }
                } else {
                    await onProgress(job,OfflineProgress(completed:last?.completed ?? done,total:job.urls.count,failed:0,
                        issue:"目录或任务已变更，请重新核对",stopped:true))
                }
            }
        }
        try Task.checkCancellation()
        let currentJobs = try await repository.offlineJobs()
        let remaining = Set(currentJobs.compactMap { job in snapshots[job.bookID] == [job] ? job.id : nil })
        let pending = queue.filter { remaining.contains($0.id) }
        let pendingIDs = Set(pending.map(\.bookID))
        return OfflineBatchResult(finished:finished,pending:pending.count,
                                  pauses:pauses.filter { pendingIDs.contains($0.key) })
    }
}
