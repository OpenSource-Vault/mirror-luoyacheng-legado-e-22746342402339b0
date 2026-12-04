// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SourceCore
import StorageCore
import RuleEngine
import WebLoginCore
import NetworkCore

@main
struct ReaderApp: App {
    var body: some Scene { WindowGroup { RootView() } }
}

struct RootView: View {
    @State private var sources: [SourceDocument] = []
    @State private var importing = false
    @State private var status: String?
    @State private var busy = false
    @State private var loginRegistry = LoginRegistry(vault: KeychainCookieVault())
    @State private var repository = SourceRepository(store: SQLiteSourceStore(file: URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.sqlite"), legacyFile: URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.json")))
    var body: some View {
        TabView {
            placeholder("书架", icon: "books.vertical", message: "阅读引擎将在后续阶段移植")
                .tabItem { Label("书架", systemImage: "books.vertical") }
            placeholder("发现", icon: "safari", message: "书源搜索和发现尚未实现")
                .tabItem { Label("发现", systemImage: "safari") }
            NavigationStack {
                List(sources.filter { $0.kind == .rss }) { source in
                    VStack(alignment: .leading) { Text(source.name); Text(source.url).font(.caption).foregroundStyle(.secondary) }
                }.navigationTitle("订阅")
            }.tabItem { Label("订阅", systemImage: "newspaper") }
            NavigationStack {
                List {
                    Section("书源与订阅") {
                        Button("导入 JSON 文件", systemImage: "square.and.arrow.down") { importing = true }.disabled(busy)
                        NavigationLink("书源（\(sources.filter { $0.kind == .book }.count)）") {
                            List(sources.filter { $0.kind == .book }) { source in
                                if let policy = try? LoginPolicy(source:source) {
                                    NavigationLink { WebLoginView(policy:policy,registry:loginRegistry) } label: {
                                        VStack(alignment:.leading) { Text(source.name); Text("手动登录 · "+policy.origin.display).font(.caption).foregroundStyle(.secondary) }
                                    }
                                } else {
                                    VStack(alignment: .leading) { Text(source.name); Text(source.url).font(.caption).foregroundStyle(.secondary) }
                                }
                            }.navigationTitle("书源")
                        }
                        LabeledContent("订阅源", value: String(sources.filter { $0.kind == .rss }.count))
                    }
                    Section("诊断") { NavigationLink("离线规则调试") { RuleDebugView() }; NavigationLink("离线脚本调试") { ScriptDebugView() } }
                    Section("关于") { LabeledContent("阅读", value: "0.4.6 · WebView 兼容开发版"); Text("支持源文件导入、离线调试和受限手动登录；不自动执行书源脚本。").font(.footnote) }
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
                    let outcome = try await repository.importFile(url)
                    sources = outcome.records
                    status = "已导入 \(outcome.imported) 条源记录。未验证可用性。"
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
