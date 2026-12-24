// SPDX-License-Identifier: GPL-3.0-only
#if DEBUG && targetEnvironment(simulator)
import Foundation
import SigmaCore
import StorageCore
import SourceCore
import BookSearchCore
import NetworkCore

/// Isolated, generated test data. The batch fixture never performs network I/O.
/// A relaunch with the same suite UUID must read the existing position.
enum ReaderSimulatorLibrary {
    static func make(_ id: UUID) -> SourceRepository {
        let root = URL.cachesDirectory.appendingPathComponent("ReaderUITests",isDirectory:true)
        let store = SQLiteSourceStore(file:root.appendingPathComponent(id.uuidString + ".sqlite"))
        do {
            if let mode = ProcessInfo.processInfo.environment["READER_UI_TEST_BATCH"], ["create","hold","finish"].contains(mode) {
                try prepareBatch(id,store:store,enqueue:mode != "create")
                return SourceRepository(store:store)
            }
            let origin = "https://offline.example.test"
            var book = LibraryRecord(fields:["bookUrl":.string(origin+"/book"),"origin":.string(origin),
                                             "name":.string("海边的信"),"author":.string("测试书库")])
            if ProcessInfo.processInfo.environment["READER_UI_TEST_SCROLL"] == "1" {
                book = try book.updatingReaderPageAnimation("scroll")
            }
            if try store.book(id:book.id) == nil {
                let chapter = ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(origin+"/1"),
                                                     "index":.integer(0),"title":.string("清晨的码头")])
                let body = (1...120).map { n in
                    "第 \(n) 封信。潮水退去的时候，石阶上留着一排小小的贝壳。渡船还没到，远处的灯塔在薄雾里亮了一下。"
                }.joined(separator:"\n\n")
                try store.addBookWithChapters(book,chapters:[chapter])
                let job = OfflineJob(bookID:book.id,origin:origin,urls:[chapter.url])
                try store.setOfflineJob(job)
                try store.saveOffline(OfflineChapter(title:chapter.title,text:body),chapter:chapter,job:job)
                try store.cancelOfflineJob(job)
            }
        } catch {
            assertionFailure("Could not prepare the isolated simulator library")
        }
        return SourceRepository(store:store)
    }

    private static func batchOrigin(_ id:UUID) -> String {
        "https://\(id.uuidString.lowercased()).example.test"
    }

    private static func prepareBatch(_ id:UUID,store:SQLiteSourceStore,enqueue:Bool) throws {
        let origin = batchOrigin(id)
        guard try store.book(id:origin+"/a") == nil else { return }
        let source = SourceDocument(kind:.book,fields:["bookSourceUrl":.string(origin),
            "bookSourceName":.string("离线测试"),"ruleContent":.object(["content":.string("$.body")])])
        _ = try store.merge([source])
        var books: [LibraryRecord] = []
        for (path,title) in [("a","海上的灯塔"),("b","回到港口")] {
            let book = LibraryRecord(fields:["bookUrl":.string(origin+"/"+path),"origin":.string(origin),
                                             "name":.string(title),"canUpdate":.bool(false)])
            let chapters = (1...2).map { i in
                ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(book.id+"/\(i)"),
                                      "index":.integer(Int64(i-1)),"title":.string("第\(i)章")])
            }
            try store.addBookWithChapters(book,chapters:chapters,expectedSource:source)
            books.append(book)
        }
        if enqueue { _ = try store.enqueueOfflineBatch(books:books,sources:[source],entire:true) }
    }

    static func batchTransport() -> (any BookPageTransport)? {
        let env = ProcessInfo.processInfo.environment
        guard let input = env["READER_UI_TEST_LIBRARY"], let id = UUID(uuidString:input),
              let mode = env["READER_UI_TEST_BATCH"], ["create","hold","finish"].contains(mode) else { return nil }
        return FixtureTransport(origin:batchOrigin(id),hold:mode != "finish")
    }

    private struct FixtureTransport: BookPageTransport {
        let origin: String
        let hold: Bool
        func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission) async throws -> SourceResponse {
            guard source.url == origin, permission.allows(request), let lease = permission.authorization,
                  ["/a/1","/a/2","/b/1","/b/2"].contains(request.url.path) else { throw SearchFailure.permission }
            let ticket = try lease.reserveRequest(request,capability:.page)
            defer { ticket.release() }
            if hold && request.url.path.hasSuffix("/2") { try await Task.sleep(nanoseconds:180_000_000_000) }
            return SourceResponse(data:Data(#"{"body":"天亮时分，远处的灯塔熄灭了。"}"#.utf8),url:request.url,
                                  status:200,contentType:"application/json",charset:nil)
        }
    }
}
#endif
