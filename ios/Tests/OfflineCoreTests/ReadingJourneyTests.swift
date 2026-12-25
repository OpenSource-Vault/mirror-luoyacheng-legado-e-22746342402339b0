// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import SigmaCore
import SourceCore
import StorageCore
import NetworkCore
import ContentCore
import BookSearchCore
import OfflineCore

private actor JourneyTransport: BookPageTransport {
    private var paths: [String] = []
    func history() -> [String] { paths }
    func fetchPage(_ request: SourceRequest, source: SourceDocument, permission: SearchPermission) async throws -> SourceResponse {
        guard permission.allows(request) else { throw SearchFailure.permission }
        let path = request.url.path
        paths.append(path)
        let body: String
        switch path {
        case "/find": body = #"<div class="result"><a href="/b">远航</a></div>"#
        case "/b": body = #"{"toc":"toc","cover":"img/cover.jpg"}"#
        case "/toc": body = #"{"items":[{"t":"出发","u":"one"}],"next":"more"}"#
        case "/more": body = #"{"items":[{"t":"抵达","u":"two"}],"next":""}"#
        case "/one": body = #"{"body":"晨光照亮甲板。","next":"continued"}"#
        case "/continued": body = #"{"body":"船离开了港口。","next":""}"#
        case "/two": body = #"{"body":"看见了陆地。","next":""}"#
        default: throw URLError(.notConnectedToInternet)
        }
        return SourceResponse(data: Data(body.utf8), url: request.url, status: 200,
                              contentType: path == "/find" ? "text/html" : "application/json", charset: nil)
    }
}

final class ReadingJourneyTests: XCTestCase {
    func testRestoreUniqueParagraphAfterTextChanges() throws {
        let line = "甲板上的🌊浪花逐渐平静。"
        let before = "旧标题\n\n" + line + "\n\n结尾"
        let after = "后来增加的标题和说明\n\n" + line + "\n\n新的尾声"
        let offset = (before as NSString).range(of:"浪花").location
        let anchor = try XCTUnwrap(ParagraphAnchor.capture(before,offset:offset))
        let position = ReadingPosition(chapterURL:"chapter",chapterIndex:0,chapterTitle:"开始",offset:offset,paragraphAnchor:anchor)
        let saved = try LibraryRecord(fields:["bookUrl":.string("book")]).updatingReading(position:position)
        let restored = try JSONDecoder().decode(LibraryRecord.self,from:JSONEncoder().encode(saved))
        XCTAssertEqual(ParagraphAnchor.restore(restored.readingPosition?.paragraphAnchor,in:after),(after as NSString).range(of:"浪花").location)
        XCTAssertNil(ParagraphAnchor.restore(anchor,in:after+"\n"+line))
        XCTAssertNil(ParagraphAnchor.restore(anchor,in:"原段落已删除"))
        XCTAssertNil(ParagraphAnchor.restore("-1:invalid",in:after))
        XCTAssertNil(ParagraphAnchor.capture(before,offset:Int.max))
    }

    func testSwitchUsesOnlyVerifiedUniqueParagraphInMatchedChapter()throws{
        let line="海风吹动帆布，船只正驶向码头。"
        let oldText="出发\n"+line
        let offset=(oldText as NSString).range(of:"船只").location
        let position=ReadingPosition(chapterURL:"old-c",chapterIndex:0,chapterTitle:"第一章 出发",offset:offset,
                                     paragraphAnchor:ParagraphAnchor.capture(oldText,offset:offset))
        let old=try LibraryRecord(fields:["bookUrl":.string("old"),"origin":.string("a"),"name":.string("远航"),"author":.string("海")]).updatingReading(position:position)
        let book=LibraryRecord(fields:["bookUrl":.string("new"),"origin":.string("b"),"name":.string("远航"),"author":.string("海")])
        let original=ChapterRecord(fields:["bookUrl":.string("old"),"index":.integer(0),"url":.string("old-c"),"title":.string("第一章 出发")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("new"),"index":.integer(0),"url":.string("new-c"),"title":.string("第1章 出发")])
        let candidate=try SourceSwitch.replacement(previous:old,detail:BookDetail(book:book,chapters:[chapter]),selectedIndex:0)
        func restored(_ body:String)throws->LibraryRecord{
            try SourceSwitch.restoringPosition(in:candidate,previous:old,oldChapters:[original],newChapters:[chapter],verifiedText:body)
        }
        let updated="新的开场白\n\n"+line
        let match=try restored(updated)
        XCTAssertEqual(match.characterOffset,(updated as NSString).range(of:"船只").location)
        XCTAssertNotNil(match.readingPosition?.contentDigest)
        XCTAssertEqual(try restored(updated+"\n"+line).characterOffset,0)
        XCTAssertEqual(try restored("不同的一章").characterOffset,0)
        XCTAssertEqual(old.readingPosition,position)
    }

    func testImportThroughOfflineReopen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = folder.appendingPathComponent("reader.sqlite")
        let store = SQLiteSourceStore(file: db)
        let raw = #"""
        {"bookSourceUrl":"https://journey.example.test","bookSourceName":"航海",
         "searchUrl":"/find?q={{key}}","extensionField":{"keep":42},
         "ruleSearch":{"bookList":"@CSS:div.result","name":"@CSS:a@text","bookUrl":"@CSS:a@href"},
         "ruleBookInfo":{"tocUrl":"$.toc","coverUrl":"$.cover","downloadUrls":"$.files[*]"},
         "ruleToc":{"preUpdateJs":"throw Error('only on refresh')","chapterList":"$.items[*]","chapterName":"$.t","chapterUrl":"$.u","nextTocUrl":"$.next"},
         "ruleContent":{"content":"$.body","nextContentUrl":"$.next"}}
        """#
        let documents = try SourceCodec.decode(Data(raw.utf8))
        _ = try store.merge(documents)
        XCTAssertEqual(try SourceCodec.decode(SourceCodec.encode(store.load())), documents)
        let source = try XCTUnwrap(store.load().first)
        let origin = try XCTUnwrap(HTTPSOrigin(XCTUnwrap(URL(string: source.url))))
        let permission = SearchPermission(sourceID: source.id, origin: origin)
        let transport = JourneyTransport()
        let search = try SearchPlan(source: source, keyword: "远航", permission: permission)
        let response = try await transport.fetchPage(search.request, source: source, permission: permission)
        let hits = try await search.parseOnline(response)
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.name, "远航")
        let plan = try BookDetailPlan(source: source, hit: hit, permission: permission)
        let detail = try await plan.load(using: transport)
        XCTAssertEqual(detail.book.fields["coverUrl"]?.string, source.url + "/img/cover.jpg")
        XCTAssertEqual(detail.chapters.map(\.title), ["出发", "抵达"])
        let first = try XCTUnwrap(detail.chapters.first)
        let cache = ChapterCache(folder: folder.appendingPathComponent("temporary"))
        let contentPlan = try ChapterContentPlan(source: source, book: detail.book, chapter: first,
                                                 permission: permission, knownChapters: detail.chapters)
        let content = try await ChapterLoader(transport: transport, cache: cache).load(contentPlan)
        XCTAssertEqual(content.text, "晨光照亮甲板。\n\n船离开了港口。")
        try store.addBookWithChapters(detail.book, chapters: detail.chapters, expectedSource: source)
        let position = ReadingPosition(chapterURL: first.url, chapterIndex: first.index, chapterTitle: first.title, offset: 3)
        _ = try store.updateReading(expected: detail.book, position: position, bookmark: .add(ReadingBookmark(position: position)))
        let reopened = SQLiteSourceStore(file: db)
        let book = try XCTUnwrap(reopened.book(id: detail.book.id))
        XCTAssertEqual(book.readingPosition, position)
        XCTAssertTrue(book.completedChapterURLs.isEmpty)
        let chapters = try reopened.chapters(bookID: book.id)
        let job = OfflineJob(bookID: book.id, origin: source.url, urls: chapters.map(\.url))
        try reopened.setOfflineJob(job)
        let runner = OfflineDownloader(repository: SourceRepository(store: reopened), transport: transport, cache: cache)
        try await runner.run(job: job, book: book, chapters: chapters, source: source) { _ in }
        try await cache.clear()
        let offline = SQLiteSourceStore(file: db)
        XCTAssertEqual(try offline.offlineChapter(bookID: book.id, url: position.chapterURL)?.text, content.text)
        XCTAssertEqual(try offline.offlineChapter(bookID: book.id, url: XCTUnwrap(chapters.last).url)?.text, "看见了陆地。")
        XCTAssertEqual(try offline.book(id: book.id)?.readingBookmarks.first?.position, position)
        let backup = try offline.exportBackup()
        let restored = SQLiteSourceStore(file: folder.appendingPathComponent("restored.sqlite"))
        _ = try restored.restoreBackup(backup, preview: restored.previewBackup(backup))
        XCTAssertEqual(try restored.offlineJob(bookID: book.id), job)
        XCTAssertEqual(try restored.book(id: book.id)?.readingPosition, position)
        XCTAssertEqual(try restored.offlineChapter(bookID: book.id, url: first.url)?.text, content.text)
        let paths = await transport.history()
        XCTAssertEqual(paths.filter { $0 == "/two" }.count, 1)
    }
}
