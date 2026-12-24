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
            if let mode = ProcessInfo.processInfo.environment["READER_UI_TEST_BATCH"], ["create","hold","finish","group","quota"].contains(mode) {
                try prepareBatch(id,store:store,mode:mode)
                return SourceRepository(store:store)
            }
            let origin = "https://offline.example.test"
            var book = LibraryRecord(fields:["bookUrl":.string(origin+"/book"),"origin":.string(origin),
                                             "name":.string("海边的信"),"author":.string("测试书库")])
            let scroll=ProcessInfo.processInfo.environment["READER_UI_TEST_SCROLL"]
            if scroll == "1" || scroll == "reflow" {
                book = try book.updatingReaderPageAnimation("scroll")
            }
            if try store.book(id:book.id) == nil {
                let titles=scroll == "reflow" ? ["清晨的码头","午后的海岸"] : ["清晨的码头"]
                let chapters=titles.enumerated().map { index,title in
                    ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(origin+"/\(index+1)"),
                                          "index":.integer(Int64(index)),"title":.string(title)])
                }
                try store.addBookWithChapters(book,chapters:chapters)
                let job = OfflineJob(bookID:book.id,origin:origin,urls:chapters.map(\.url))
                try store.setOfflineJob(job)
                for chapter in chapters {
                    let body = (1...120).map { n in
                        if chapter.index==1 { return "午后第 \(n) 封信。白帆靠岸，堤岸上停着一排单车。有人沿着松林小路，慢慢走回了家。" }
                        return "第 \(n) 封信。潮水退去的时候，石阶上留着一排小小的贝壳。渡船还没到，远处的灯塔在薄雾里亮了一下。"
                    }.joined(separator:"\n\n")
                    try store.saveOffline(OfflineChapter(title:chapter.title,text:body),chapter:chapter,job:job)
                }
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

    private static func prepareBatch(_ id:UUID,store:SQLiteSourceStore,mode:String) throws {
        let origin = batchOrigin(id)
        guard try store.book(id:origin+"/a") == nil else { return }
        let source = SourceDocument(kind:.book,fields:["bookSourceUrl":.string(origin),
            "bookSourceName":.string("离线测试"),"ruleContent":.object(["content":.string("$.body")])])
        _ = try store.merge([source])
        var books: [LibraryRecord] = []
        var fixtures=[("a","海上的灯塔"),("b","回到港口")]
        if mode == "group" { fixtures.append(("c","山里的车站")) }
        for (path,title) in fixtures {
            var book = LibraryRecord(fields:["bookUrl":.string(origin+"/"+path),"origin":.string(origin),
                                             "name":.string(title),"canUpdate":.bool(false)])
            if mode == "group" {
                book=try ShelfQuery.updatingGroups(book,groups:path == "c" ? ["山间"]:["海岸"],change:.replace)
                let first=path == "a" ? 2:3
                if path != "c" {
                    book=try book.updatingReading(position:ReadingPosition(chapterURL:book.id+"/\(first)",
                        chapterIndex:first-1,chapterTitle:"第\(first)章",offset:1))
                }
            }
            let count=mode == "group" ? 4:2
            let chapters = (1...count).map { i in
                ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(book.id+"/\(i)"),
                                      "index":.integer(Int64(i-1)),"title":.string("第\(i)章")])
            }
            try store.addBookWithChapters(book,chapters:chapters,expectedSource:source)
            books.append(book)
        }
        if mode == "group" {
            _ = try store.enqueueOfflineBatch(books:Array(books.suffix(1)),sources:[source],entire:true)
        } else if mode != "create" {
            _ = try store.enqueueOfflineBatch(books:books,sources:[source],entire:true)
        }
    }

    static func batchTransport() -> (any BookPageTransport)? {
        let env = ProcessInfo.processInfo.environment
        guard let input = env["READER_UI_TEST_LIBRARY"], let id = UUID(uuidString:input),
              let mode = env["READER_UI_TEST_BATCH"], ["create","hold","finish","group","quota"].contains(mode) else { return nil }
        return FixtureTransport(origin:batchOrigin(id),mode:mode)
    }

    private struct FixtureTransport: BookPageTransport {
        let origin: String
        let mode: String
        func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission) async throws -> SourceResponse {
            let allowed=mode == "group" ? ["/a/2","/a/3","/a/4","/b/3","/b/4"] : ["/a/1","/a/2","/b/1","/b/2"]
            guard source.url == origin, permission.allows(request), let lease = permission.authorization,
                  allowed.contains(request.url.path) else { throw SearchFailure.permission }
            let ticket = try lease.reserveRequest(request,capability:.page)
            defer { ticket.release() }
            if (mode == "hold" || mode == "create") && request.url.path.hasSuffix("/2") { try await Task.sleep(nanoseconds:180_000_000_000) }
            return SourceResponse(data:Data(#"{"body":"天亮时分，远处的灯塔熄灭了。"}"#.utf8),url:request.url,
                                  status:200,contentType:"application/json",charset:nil)
        }
    }
}
#endif
