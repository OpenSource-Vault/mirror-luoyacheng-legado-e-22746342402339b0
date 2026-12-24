import SwiftUI
import SigmaCore
import SourceCore
import StorageCore
import BookSearchCore
import NetworkCore
import ContentCore
import OfflineCore

// Each active task retains its controller until it finishes, even when
// navigation removes the view. A reopened screen observes the same task.
@MainActor final class BookDownloadActivity: ObservableObject {
    private static let sessions = NSMapTable<NSString, BookDownloadActivity>.strongToWeakObjects()
    static func session(_ bookID: String) -> BookDownloadActivity {
        if let existing = sessions.object(forKey: bookID as NSString) { return existing }
        let created = BookDownloadActivity()
        sessions.setObject(created, forKey: bookID as NSString)
        return created
    }
    @Published var work: Task<Void, Never>?
    @Published var job: OfflineJob?
    @Published var stored = Set<String>()
    @Published var message = ""
    @Published var progress: OfflineProgress?
    @Published var ready = false

    func reload(_ repository: SourceRepository, bookID: String) async {
        do {
            let current = try await repository.offlineJob(bookID: bookID)
            let urls = try await repository.offlineURLs(bookID: bookID)
            job = current
            stored = urls
            if message.isEmpty, let current, !urls.isSuperset(of: current.urls),
               let issue = OfflineIssueHistory().issue(for:current.id) {
                message = "上次下载遇到问题，" + issue
            }
            ready = true
        } catch {
            ready = false
            message = "读取下载记录失败，请重新打开下载页"
        }
    }

    func cancel(_ repository: SourceRepository, bookID: String) {
        guard work == nil, let job else { return }
        work = Task {
            defer { work = nil }
            do {
                try await repository.cancelOfflineJob(job)
                OfflineIssueHistory().clear(job.id)
                message = "任务已取消，已下载章节仍可阅读"
            } catch { message = "下载记录已变化，请核对后重试" }
            await reload(repository, bookID: bookID)
        }
    }

    func start(book: LibraryRecord, chapters: [ChapterRecord], source: SourceDocument,
               repository: SourceRepository, transport: AnonymousSearchTransport,
               cache: ChapterCache, range: Range<Int>?) {
        guard work == nil, ready, !BatchDownloadActivity.shared.participants.contains(book.id) else { return }
        let urls: [String]
        if let range {
            guard range.lowerBound >= 0, range.upperBound <= chapters.count else { return }
            urls = chapters[range].filter(SourceSwitch.isReadable).map(\.url)
        } else {
            guard let job, job.origin == source.url else { message = "书源已更换，请重新选择范围"; return }
            urls = job.urls
        }
        guard !urls.isEmpty else { message = "没有可下载的章节"; return }
        guard urls.count <= OfflineJob.maximumChapters else { message = "请缩小下载范围"; return }
        let prior = job
        let current: OfflineJob
        if range == nil, let prior, prior.batch == nil { current = prior }
        else { current = OfflineJob(bookID: book.id, origin: source.url, urls: urls) }
        message = "正在准备下载"
        work = Task {
            defer { work = nil; progress = nil }
            do {
                guard let base = URL(string: source.url), let origin = HTTPSOrigin(base),
                      try await repository.load().contains(source) else { throw SearchFailure.permission }
                let saved = try await repository.offlineURLs(bookID:book.id)
                if range == nil, saved.isSuperset(of:urls), try await repository.finishOfflineJob(prior ?? current) {
                    OfflineIssueHistory().clear((prior ?? current).id)
                    message = "下载完成"
                    await reload(repository,bookID:book.id)
                    return
                }
                let batch = BatchChapterLoader.size(for: source) != nil
                let network = batch || MainSourceEngine.needsNetwork(source, contentOnly: true)
                let lease = try transport.authorize(sourceID: source.id, origin: origin, allowPOST: !batch,
                                                    allowScriptNetwork: network, purpose: .detail, explicitDownloadResume: range == nil)
                try Task.checkCancellation()
                if prior != current {
                    try await repository.replaceOfflineJob(current, expected: prior)
                    if let prior { OfflineIssueHistory().clear(prior.id) }
                }
                job = current
                let runner = OfflineDownloader(repository: repository, transport: transport, cache: cache)
                try await runner.run(job: current, book: book, chapters: chapters, source: source,
                                     allowBatchScript: batch, allowScript: true, allowPOST: !batch,
                                     allowScriptNetwork: network, authorization: lease) { [self] value in
                    await MainActor.run {
                        if value.issue != self.progress?.issue || value.completed == value.total {
                            OfflineIssueHistory().update(value,for:current.id)
                        }
                        self.progress = value
                        if case .quota? = value.pause { self.message = "下载已暂停，进度已保留" }
                        else { self.message = value.summary }
                    }
                }
                if progress?.completed == urls.count {
                    guard try await repository.finishOfflineJob(current) else { throw ReadingStateError.conflict }
                }
            } catch is CancellationError { message = "已暂停，已下载章节仍可阅读" }
            catch SourceAuthorizationError.quota {
                message = "下载已暂停，进度已保留"
            }
            catch SourceAuthorizationError.denied { message = "书源访问已撤销，请检查书源后重新开始下载" }
            catch is ReadingStateError { message = "目录或任务已改变，请核对下载范围" }
            catch { message = "下载失败，" + SearchDiagnostic.message(error) }
            await reload(repository, bookID: book.id)
        }
    }
}

@MainActor struct OfflineDownloadView:View{
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let source:SourceDocument?
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    var body: some View {
        DownloadForm(input: self, activity: BookDownloadActivity.session(book.id))
    }
}

@MainActor private struct DownloadForm: View {
    let input: OfflineDownloadView
    @ObservedObject var activity: BookDownloadActivity
    @State private var start = 1
    @State private var end = 1
    @State private var wholeBook = false
    @State private var confirmCancel = false
    @State private var confirmReplace = false
    @State private var appeared = false
    @State private var confirmDetach = false
    @ObservedObject private var batch = BatchDownloadActivity.shared
    private var queued: Bool { batch.participants.contains(input.book.id) }

    private var resumeState:SourceQuotaState {
        guard let source=input.source,let job=activity.job,!activity.stored.isSuperset(of:job.urls) else { return .available }
        return input.transport.authorizationStore.downloadResumeState(sourceKey:source.id)
    }
    private var valid: Bool {
        !input.chapters.isEmpty && (wholeBook || (start >= 1 && end >= start && end <= input.chapters.count))
    }
    private func run(resume: Bool) {
        guard let source = input.source, resume || valid else { return }
        activity.start(book: input.book, chapters: input.chapters, source: source,
                       repository: input.repository, transport: input.transport, cache: input.cache,
                       range: resume ? nil : (wholeBook ? input.chapters.indices : (start - 1)..<end))
    }

    var body: some View {
        Form {
            Section("下载范围") {
                Toggle("全本下载", isOn: $wholeBook)
                if !wholeBook {
                    TextField("起始章", value: $start, format: .number).keyboardType(.numberPad)
                    TextField("结束章", value: $end, format: .number).keyboardType(.numberPad)
                }
                Text("共 \(input.chapters.count) 章，跳过卷名和付费章节").font(.footnote)
            }.disabled(activity.work != nil || queued)
            Section {
                if queued {
                    Text("正在批量下载，可在书架的缓存/导出页面管理整批任务")
                    if let value = batch.progress[input.book.id] { Text(value.summary) }
                    Button("暂停批量下载") { batch.pause() }
                } else if activity.work != nil {
                    Button("暂停下载") { activity.work?.cancel() }
                } else {
                    Button("开始下载") {
                        if activity.job == nil { run(resume: false) } else { confirmReplace = true }
                    }.disabled(!activity.ready || input.source == nil || !valid)
                    if activity.job != nil {
                        TimelineView(.periodic(from:.now,by:5)) { _ in
                            let state = resumeState
                            VStack(alignment:.leading,spacing:8) {
                                if state != .available {
                                    Text(OfflinePause.quota(state).message).font(.footnote).foregroundStyle(.secondary)
                                }
                                Button(activity.job?.batch == nil ? "继续下载未完成章节" : "转为单本任务并继续") {
                                    if activity.job?.batch == nil { run(resume:true) } else { confirmDetach = true }
                                }.disabled(!activity.ready || input.source == nil || state != .available)
                            }
                        }
                        Button("取消任务", role: .destructive) { confirmCancel = true }
                    }
                }
                if !queued, let job = activity.job, !job.urls.isEmpty {
                    let done = activity.progress?.completed ?? job.urls.filter { activity.stored.contains($0) }.count
                    ProgressView(value: Double(done), total: Double(job.urls.count))
                    Text("本次已保存 \(done) / \(job.urls.count) 章").font(.caption)
                    if activity.work == nil {
                        let missing = Set(job.urls).subtracting(activity.stored)
                        ForEach(input.chapters.lazy.filter { missing.contains($0.url) }.prefix(5).map { $0 }, id: \.url) { chapter in
                            Text("待下载 · 第 \(chapter.index + 1) 章 \(chapter.title)").font(.caption)
                        }
                    }
                } else if !queued, activity.ready { Text("已下载 \(activity.stored.count) 章") }
                if !queued, !activity.message.isEmpty { Text(activity.message).font(.subheadline) }
                if input.source == nil { Text("当前书源不可用，已下载章节可离线阅读。") }
            } footer: {
                Text("返回阅读时可继续下载。系统可能暂停后台任务，重新打开后可继续未完成的章节。")
            }
        }
        .navigationTitle("离线下载").readerThemedNavigation()
        .confirmationDialog("取消任务并保留已下载章节？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("取消任务", role: .destructive) { activity.cancel(input.repository, bookID: input.book.id) }
        }
        .confirmationDialog("用新范围替换当前任务？已下载章节会保留。", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("替换任务") { run(resume: false) }
        }
        .confirmationDialog("单独继续这本书？",isPresented:$confirmDetach,titleVisibility:.visible) {
            Button("继续单本下载"){run(resume:true)}
        } message: {
            Text("保留原范围和已下载章节。本书将移出批量队列，按当前书源的单本规则下载。")
        }
        .task(id:batch.revision) {
            if !appeared { appeared = true; end = max(1,input.chapters.count) }
            guard activity.work == nil, !queued else { return }
            await activity.reload(input.repository, bookID: input.book.id)
        }
    }
}
@MainActor struct ShelfEditView:View{
    let book:LibraryRecord
    let repository:SourceRepository
    @Environment(\.dismiss) private var dismiss
    @State private var title=""
    @State private var author=""
    @State private var group=""
    @State private var error=""
    @State private var busy=false
    var body:some View{
        NavigationStack{Form{
            TextField("书名",text:$title).disabled(!book.isLocalBook || busy)
            TextField("作者",text:$author).disabled(!book.isLocalBook || busy)
            TextField("书架分组（逗号分隔）",text:$group).disabled(busy)
            if !book.isLocalBook{Text("在线书名与作者保留来源数据，避免影响换源匹配。").font(.caption)}
            Text(error).font(.caption)
        }.navigationTitle("书籍信息").readerThemedNavigation().toolbar{
            ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(busy)}
            ToolbarItem(placement:.confirmationAction){Button("保存"){
                busy=true
                Task{@MainActor in
                    defer{busy=false}
                    do{try await repository.editShelf(bookID:book.id,title:title,author:author,groups:group.replacingOccurrences(of:"，",with:",").components(separatedBy:","));dismiss()}catch{self.error="保存失败"}
                }
            }.disabled(busy || title.isEmpty)}
        }.task{title=book.title;author=book.author;group=book.shelfGroups.joined(separator:", ")}}.interactiveDismissDisabled(busy)
    }
}
