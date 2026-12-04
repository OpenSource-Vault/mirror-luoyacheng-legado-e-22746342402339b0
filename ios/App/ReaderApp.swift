// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SourceCore
import StorageCore
import RuleEngine
import WebLoginCore
import NetworkCore
import BookSearchCore

@main
struct ReaderApp: App {
    var body: some Scene { WindowGroup { RootView() } }
}

struct RootView: View {
    @State private var sources: [SourceDocument] = []
    @State private var searchTransport=AnonymousSearchTransport()
    @State private var importing = false
    @State private var status: String?
    @State private var busy = false
    @State private var loginRegistry = LoginRegistry(vault: KeychainCookieVault())
    @State private var repository = SourceRepository(store: SQLiteSourceStore(file: URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.sqlite"), legacyFile: URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.json")))
    var body: some View {
        TabView {
            NavigationStack { LocalShelfView(repository:repository,records:sources,transport:searchTransport) }
                .tabItem { Label("书架", systemImage: "books.vertical") }
            NavigationStack { BookSearchView(records:sources,repository:repository,transport:searchTransport) }
                .tabItem { Label("发现", systemImage: "safari") }
            NavigationStack {
                SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry)
            }.tabItem { Label("订阅", systemImage: "newspaper") }
            NavigationStack {
                List {
                    Section("书源与订阅") {
                        Button("导入 JSON 文件", systemImage: "square.and.arrow.down") { importing = true }.disabled(busy)
                        NavigationLink("书源（\(sources.filter { $0.kind == .book }.count)）") {
                            SourceManagerView(kind:.book,records:$sources,repository:repository,loginRegistry:loginRegistry)
                        }
                        NavigationLink("订阅源（\(sources.filter { $0.kind == .rss }.count)）") {
                            SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry)
                        }
                    }
                    Section("诊断") { NavigationLink("离线规则调试") { RuleDebugView() }; NavigationLink("离线脚本调试") { ScriptDebugView() } }
                    Section("关于") { LabeledContent("阅读", value: "0.5.6 · 换源与联调开发版"); Text("支持来源管理、离线调试、受限手动登录和经授权的静态在线搜索。").font(.footnote) }
                }.navigationTitle("我的")
            }.tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
        .task {
            busy = true
            defer { busy = false }
            do { sources = try await repository.load() } catch { status = "读取失败：\(error.localizedDescription)" }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            busy = true
            Task { @MainActor in
                defer { busy = false }
                do {
                    let url = try result.get()
                    let outcome = try await repository.importManagedFile(url,mode:.keepExisting)
                    sources = outcome.records
                    status = "新增 \(outcome.inserted) 条，跳过 \(outcome.skipped) 条，文件内重复 \(outcome.duplicates) 条。未验证可用性。"
                } catch { status = "导入失败：\(error.localizedDescription)" }
            }
        }
        .alert("阅读", isPresented: Binding(get: { status != nil }, set: { if !$0 { status = nil } })) {
            Button("确定") { status = nil }
        } message: { Text(status ?? "") }
    }
    private func placeholder(_ title: String, icon: String, message: String) -> some View {
        NavigationStack {
            ContentUnavailableView(title, systemImage: icon, description: Text(message))
                .navigationTitle(title)
        }
    }
}
