// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SourceCore
import StorageCore

@main
struct ReaderApp: App {
    var body: some Scene { WindowGroup { RootView() } }
}

struct RootView: View {
    @State private var sources: [SourceDocument] = []
    @State private var importing = false
    @State private var status: String?
    private var store: SQLiteSourceStore {
        let folder = URL.applicationSupportDirectory.appendingPathComponent("Reader", isDirectory: true)
        return SQLiteSourceStore(file: folder.appendingPathComponent("sources.sqlite"), legacyFile: folder.appendingPathComponent("sources.json"))
    }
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
                        Button("导入 JSON 文件", systemImage: "square.and.arrow.down") { importing = true }
                        NavigationLink("书源（\(sources.filter { $0.kind == .book }.count)）") {
                            List(sources.filter { $0.kind == .book }) { source in
                                VStack(alignment: .leading) { Text(source.name); Text(source.url).font(.caption).foregroundStyle(.secondary) }
                            }.navigationTitle("书源")
                        }
                        LabeledContent("订阅源", value: String(sources.filter { $0.kind == .rss }.count))
                    }
                    Section("关于") { LabeledContent("阅读", value: "0.2.0 · 核心开发版"); Text("当前仅支持源文件导入和保存，不执行脚本。").font(.footnote) }
                }.navigationTitle("我的")
            }.tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
        .task { do { sources = try store.load() } catch { status = "读取失败：\(error.localizedDescription)" } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let incoming = try SourceCodec.decode(Data(contentsOf: url))
                let merged = try store.merge(incoming)
                sources = merged
                status = "已导入 \(incoming.count) 条源记录（相同地址及类型更新）。未验证可用性。"
            } catch { status = "导入失败：\(error.localizedDescription)" }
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
