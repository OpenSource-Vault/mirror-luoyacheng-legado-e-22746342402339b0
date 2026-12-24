// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore
import SourceCore
import StorageCore
import BookSearchCore
import ContentCore
import OfflineCore

/// The shelf and downloads page share one foreground queue across navigations.
/// No view, file exporter or WebDAV credential is captured by its Task.
@MainActor final class BatchDownloadActivity: ObservableObject {
    static let shared = BatchDownloadActivity()
    @Published private(set) var running = false
    @Published private(set) var message = ""
    @Published private(set) var revision = UUID()
    @Published private(set) var progress: [String:OfflineProgress] = [:]
    @Published private(set) var participants = Set<String>()
    private var task: Task<Void,Never>?

    func pause() {
        guard running else { return }
        message = "正在暂停，保留已保存章节"
        task?.cancel()
    }

    func cancel(_ jobs:[OfflineJob], repository:SourceRepository) {
        guard task == nil, !jobs.isEmpty else { return }
        task = Task {
            defer { complete() }
            do {
                try await repository.cancelOfflineBatch(jobs)
                for job in jobs { OfflineIssueHistory().clear(job.id) }
                message = "已取消所列批量任务，保留已下载章节"
            } catch { message = "任务已变化，请刷新后核对" }
        }
    }

    private func complete() {
        progress = [:]
        participants = []
        running = false
        task = nil
        revision = UUID()
    }

    func start(books:[LibraryRecord], pending:[OfflineJob]? = nil, entire:Bool = true,
               sources:[SourceDocument], repository:SourceRepository,
               transport:AnonymousSearchTransport, cache:ChapterCache) {
        guard task == nil else { return }
        let ids = pending?.map(\.bookID) ?? books.map(\.id)
        guard !ids.isEmpty else { return }
        guard !ids.contains(where:{ BookDownloadActivity.session($0).work != nil }) else {
            message = "所选书籍中有单本下载正在运行，请暂停后再试"
            return
        }
        participants = Set(ids)
        running = true
        message = "正在核对下载范围"
        let titles = Dictionary(uniqueKeysWithValues:books.map { ($0.id,$0.title) })
        task = Task {
            defer { complete() }
            do {
                let jobs: [OfflineJob]
                if let pending { jobs = pending }
                else { jobs = try await repository.enqueueOfflineBatch(books:books,sources:sources,entire:entire) }
                participants = Set(jobs.map(\.bookID))
                revision = UUID()
                guard !jobs.isEmpty else {
                    message = "没有新任务，请检查已有任务、书源或可下载章节"
                    return
                }
                let skipped = ids.count - jobs.count
                #if DEBUG && targetEnvironment(simulator)
                let pages: any BookPageTransport = ReaderSimulatorLibrary.batchTransport() ?? transport
                #else
                let pages: any BookPageTransport = transport
                #endif
                let runner = OfflineBatchRunner(repository:repository,transport:pages,cache:cache,
                                                grants:transport.authorizationStore)
                let result = try await runner.run(jobs:jobs,approved:sources,resuming:pending != nil) { [self] job,value in
                    await self.received(job:job,value:value,title:titles[job.bookID] ?? "书籍")
                }
                try Task.checkCancellation()
                var summary = "本次完成 \(result.finished) 本"
                if result.pending > 0 { summary += "，\(result.pending) 本未完成" }
                let changed = jobs.count - result.finished - result.pending
                if changed > 0 { summary += "，\(changed) 本任务已变更" }
                if skipped > 0 { summary += "，跳过 \(skipped) 本已有任务或不可下载的书籍" }
                let quotaCount=result.pauses.values.filter { if case .quota = $0 { return true }; return false }.count
                if quotaCount > 0 { summary += "\n\(quotaCount) 本因书源限制暂停，进度已保留" }
                if let reason = jobs.compactMap({ result.pauses[$0.bookID] }).first(where:{
                    if case .quota = $0 { return false }
                    return true
                }) {
                    summary += "\n" + reason.message
                }
                message = summary
            } catch is CancellationError { message = "批量下载已暂停，已保存章节会自动跳过" }
            catch ReadingStateError.limit { message = "下载范围过大，请减少本次选择的书籍或章节" }
            catch ReadingStateError.conflict { message = "目录、分组或任务已变化，请核对当前章节后重试" }
            catch { message = "批量任务已变化，请刷新并核对书源和下载范围" }
        }
    }

    private func received(job:OfflineJob,value:OfflineProgress,title:String) {
        if value.issue != progress[job.bookID]?.issue || value.completed == value.total {
            OfflineIssueHistory().update(value,for:job.id)
        }
        progress[job.bookID] = value
        message = title + " · " + value.summary
    }
}
