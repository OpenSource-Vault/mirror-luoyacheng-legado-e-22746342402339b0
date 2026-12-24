// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore
import SourceCore
import StorageCore
import BookSearchCore
import ContentCore

/// A directory preview never writes shelf history or marks chapters as read.
@MainActor struct ChapterPreview: View {
    let detail: BookDetail
    let chapter: ChapterRecord
    let source: SourceDocument
    let permission: SearchPermission
    let repository: SourceRepository
    let transport: AnonymousSearchTransport
    let cache: ChapterCache
    let saved: Bool
    let beginReading: () -> Void
    @State private var content: ChapterContent?
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let content {
                ScrollView {
                    Text(content.text)
                        .font(.body).lineSpacing(7)
                        .frame(maxWidth: 720, alignment: .leading)
                        .padding()
                }
                .safeAreaInset(edge: .bottom) {
                    Button(saved ? "从本章阅读" : "加入书架并从本章阅读", action: beginReading)
                        .controlSize(.large).readerGlassProminentButton().padding()
                }
            } else if let failure {
                ContentUnavailableView {
                    Label("暂时无法试读", systemImage: "book.closed")
                } description: {
                    Text(failure)
                } actions: {
                    Button("重试") { attempt += 1 }
                }
            } else { ProgressView("正在加载正文") }
        }
        .navigationTitle(chapter.title)
        .navigationBarTitleDisplayMode(.inline)
        .readerThemedNavigation()
        .task(id: attempt) {
            failure = nil
            do {
                if saved, let local = try await repository.offlineChapter(bookID: detail.book.id, url: chapter.url) {
                    content = ChapterContent(title: local.title, text: local.text)
                    return
                }
                guard try await repository.load().contains(source),
                      permission.isReusable(for: source, issuer: transport.authorizationStore) else {
                    throw SearchFailure.permission
                }
                let plan = try ChapterContentPlan(source: source, book: detail.book, chapter: chapter,
                                                  permission: permission, knownChapters: detail.chapters)
                let loaded = try await ChapterLoader(transport: transport, cache: cache).load(plan)
                try Task.checkCancellation()
                guard permission.isReusable(for: source, issuer: transport.authorizationStore) else {
                    throw SearchFailure.permission
                }
                content = loaded
            } catch {
                if !Task.isCancelled { failure = SearchDiagnostic.message(error) }
            }
        }
    }
}
