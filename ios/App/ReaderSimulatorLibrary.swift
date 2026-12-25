// SPDX-License-Identifier: GPL-3.0-only
#if DEBUG && targetEnvironment(simulator)
import Foundation
import SigmaCore
import StorageCore
import SourceCore
import BookSearchCore
import NetworkCore
import RSSCore
import AudioCore
import TypographyCore
import LocalBookCore

/// Isolated, generated test data. The batch fixture never performs network I/O.
/// A relaunch with the same suite UUID must read the existing position.
enum ReaderSimulatorLibrary {
    static func make(_ id: UUID) -> SourceRepository {
        let root = URL.cachesDirectory.appendingPathComponent("ReaderUITests",isDirectory:true)
        let store = SQLiteSourceStore(file:root.appendingPathComponent(id.uuidString + ".sqlite"))
        do {
            if ProcessInfo.processInfo.environment["READER_UI_TEST_RULES"] == "1" {
                let engines=[HTTPSpeechPreset(name:"海风测试语音",endpoint:"https://speech.example.test/one",method:.json),
                             HTTPSpeechPreset(name:"松林测试语音",endpoint:"https://speech.example.test/two",method:.form)]
                UserDefaults.standard.register(defaults:["reader.tts.presets.v1":try HTTPSpeechPresets.encode(engines)])
            }
            if let fixture=searchFixture {
                _=try store.merge(fixture.sources)
                return SourceRepository(store:store)
            }
            if ProcessInfo.processInfo.environment["READER_UI_TEST_EPUB"]=="1" {
                let value=try EPUBImporter.prepare(data:EPUBSimulatorSample.build(),fallbackTitle:"潮汐手记")
                if try store.book(id:value.book.id)==nil {
                    try store.addBookWithChapters(value.book,chapters:value.chapters,localBodies:value.bodies,
                                                  localAssets:value.assets,originalEPUB:value.original)
                }
                return SourceRepository(store:store)
            }
            if ProcessInfo.processInfo.environment["READER_UI_TEST_DISCOVERY"] == "1" {
                try prepareDiscovery(store:store)
                return SourceRepository(store:store)
            }
            if let mode = ProcessInfo.processInfo.environment["READER_UI_TEST_BATCH"], ["create","hold","finish","group","quota"].contains(mode) {
                try prepareBatch(id,store:store,mode:mode)
                return SourceRepository(store:store)
            }
            let origin = "https://offline.example.test"
            var book = LibraryRecord(fields:["bookUrl":.string(origin+"/book"),"origin":.string(origin),
                                             "name":.string("海边的信"),"author":.string("测试书库")])
            let scroll=ProcessInfo.processInfo.environment["READER_UI_TEST_SCROLL"]
            let effect=ProcessInfo.processInfo.environment["READER_UI_TEST_EFFECT"]
            if let effect {
                book=try book.updatingReaderPageAnimation(effect)
                var preferences=ReadingPreferences.whiteIndented
                preferences.controls.animationSeconds=0.5
                UserDefaults(suiteName:"ReaderUITests."+id.uuidString)?.register(defaults:[
                    "reader.preferences.v1":try JSONEncoder().encode(preferences)])
            }
            if scroll == "1" || scroll == "reflow" {
                book = try book.updatingReaderPageAnimation("scroll")
            }
            if try store.book(id:book.id) == nil {
                let titles=scroll == "reflow" || effect != nil ? ["清晨的码头","午后的海岸"] : ["清晨的码头"]
                let chapters=titles.enumerated().map { index,title in
                    ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(origin+"/\(index+1)"),
                                          "index":.integer(Int64(index)),"title":.string(title)])
                }
                try store.addBookWithChapters(book,chapters:chapters)
                let job = OfflineJob(bookID:book.id,origin:origin,urls:chapters.map(\.url))
                try store.setOfflineJob(job)
                for chapter in chapters {
                    let selecting=ProcessInfo.processInfo.environment["READER_UI_TEST_SELECTION"] == "1"
                    let body = (1...120).map { n in
                        if selecting { return "第\(n)段，山风吹过竹林，灯塔旁的帆船已归港。📚在这里等你，沿着石阶慢慢走。" }
                        if chapter.index==1 { return "午后第 \(n) 封信。白帆靠岸，堤岸上停着一排单车。有人沿着松林小路，慢慢走回了家。" }
                        return "第 \(n) 封信。潮水退去的时候，石阶上留着一排小小的贝壳。渡船还没到，远处的灯塔在薄雾里亮了一下。"
                    }.joined(separator:selecting ? "\n":"\n\n")
                    let text=effect != nil && chapter.index==0 ? "港口序章，天边亮起第一道光。":body
                    try store.saveOffline(OfflineChapter(title:chapter.title,text:text),chapter:chapter,job:job)
                }
                try store.cancelOfflineJob(job)
            }
        } catch {
            assertionFailure("Could not prepare the isolated simulator library")
        }
        return SourceRepository(store:store)
    }

    /// Static categories and generated, already-saved feed articles. No remote
    /// content, source credentials, or transport bypass is involved in this fixture.
    private static func prepareDiscovery(store:SQLiteSourceStore) throws {
        guard try store.load().isEmpty else{return}
        let coast=SourceDocument(kind:.book,fields:[
            "bookSourceUrl":.string("https://discovery.example.test/coast"),
            "bookSourceName":.string("海岸书单"),"bookSourceGroup":.string("小说"),
            "exploreUrl":.string("最新::/new&&完结::/finished")])
        let mountain=SourceDocument(kind:.book,fields:[
            "bookSourceUrl":.string("https://discovery.example.test/mountain"),
            "bookSourceName":.string("山间书单"),"bookSourceGroup":.string("故事"),
            "exploreUrl":.string("短篇::/short&&长篇::/long")])
        let feed=SourceDocument(kind:.rss,fields:[
            "sourceUrl":.string("https://feeds.example.test/coast"),"sourceName":.string("海岸订阅"),
            "sourceGroup":.string("随笔"),"sortUrl":.string("今日::/today&&往期::/past"),
            "ruleArticles":.string("$.items[*]"),"ruleTitle":.string("$.title"),
            "ruleDescription":.string("$.summary"),"ruleLink":.string("$.link"),
            "ruleContent":.string("@CSS:article@text")])
        let other=SourceDocument(kind:.rss,fields:[
            "sourceUrl":.string("https://feeds.example.test/mountain"),"sourceName":.string("山间订阅"),
            "sourceGroup":.string("旅行")])
        _=try store.merge([coast,mountain,feed,other])
        let categories=try OriginalFeedCategory.categories(feed)
        for (index,category) in categories.enumerated(){
            let items:[[String:String]]=[[
                "title":index==0 ? "海风与灯塔":"山路与晨光",
                "summary":index==0 ? "这是已经保存在本机的文章摘要，返回列表后仍然可读。":"这是另一个分类的本地文章。",
                "link":index==0 ? "/story/today":"/story/past"]]
            let data=try JSONSerialization.data(withJSONObject:["items":items])
            let plan=try FeedPlan(source:feed,category:category)
            let response=SourceResponse(data:data,url:URL(string:feed.url)!,status:200,contentType:"application/json",charset:nil)
            try store.mergeFeed(expected:feed,incoming:plan.parse(response),categoryID:plan.categoryID)
        }
    }

    static let searchFixture:DelayedSearch? = {
        let env=ProcessInfo.processInfo.environment
        guard env["READER_UI_TEST_SEARCH"] == "1",let id=UUID(uuidString:env["READER_UI_TEST_LIBRARY"] ?? "") else{return nil}
        return DelayedSearch(id:id)
    }()

    actor DelayedSearch:BookSearchTransport,BookPageTransport {
        nonisolated let sources:[SourceDocument]
        private var waiting=false
        private var replaced=false

        init(id:UUID) {
            sources=["fast","slow"].map { name in
                SourceDocument(kind:.book,fields:[
                    "bookSourceUrl":.string("https://\(name).\(id.uuidString.lowercased()).example.test"),
                    "bookSourceName":.string(name=="fast" ? "海岸快源":"山谷慢源"),
                    "searchUrl":.string("/search?q={{key}}"),
                    "ruleSearch":.object(["bookList":.string("$.books[*]"),"name":.string("$.name"),
                                          "author":.string("$.author"),"bookUrl":.string("$.url")]),
                    "ruleBookInfo":.object(["name":.string("$.name"),"tocUrl":.string("$.toc")]),
                    "ruleToc":.object(["chapterList":.string("$.chapters[*]"),"chapterName":.string("$.name"),
                                       "chapterUrl":.string("$.url")])])
            }
        }
        func fetch(_ plan:SearchPlan) async throws -> SourceResponse {
            try await fetchPage(plan.request,source:plan.source,permission:plan.permission)
        }
        func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission) async throws -> SourceResponse {
            guard sources.contains(source),permission.sourceID==source.id,permission.allows(request),
                  request.method == .get,let lease=permission.authorization else{throw SearchFailure.permission}
            let ticket=try lease.reserveRequest(request,capability:.page)
            defer{ticket.release()}
            let slow=source.id==sources.last?.id
            let data:Data
            switch request.url.path {
            case "/search":
                let old=request.url.query=="q=1"
                if old && slow {
                    waiting=true
                    // Buffered data outlives cancellation. Release it only
                    // after resubmission, with a bound if the test is interrupted.
                    await Task {
                        for _ in 0..<1200 {
                            if replaced {break}
                            try? await Task.sleep(for:.milliseconds(50))
                        }
                    }.value
                }else if old {
                    for _ in 0..<100 where !waiting {try await Task.sleep(for:.milliseconds(20))}
                    guard waiting else{throw SearchFailure.invalidResponse}
                }else{
                    replaced=true
                    if slow{try await Task.sleep(for:.milliseconds(600))}
                }
                let title=old ? (slow ? "迟到的旧书":"已完成的旧书"):(slow ? "山谷新集":"海岸新集")
                data=try JSONSerialization.data(withJSONObject:["books":[["name":title,"author":"测试书库","url":"/book"]]])
            case "/book":
                data=try JSONSerialization.data(withJSONObject:["name":slow ? "山谷新集":"海岸新集","toc":"/toc"])
            case "/toc":
                data=Data(#"{"chapters":[{"name":"第一章 海风","url":"/1"},{"name":"第二章 港湾","url":"/2"}]}"#.utf8)
            default:throw SearchFailure.permission
            }
            return SourceResponse(data:data,url:request.url,status:200,contentType:"application/json",charset:nil)
        }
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
