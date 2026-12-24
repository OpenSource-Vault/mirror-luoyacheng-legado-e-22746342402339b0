import XCTest
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore

private actor EndToEndFixture:BookSearchTransport,BookPageTransport {
    let includeUnrelated:Bool
    init(includeUnrelated:Bool=false){self.includeUnrelated=includeUnrelated}
    func fetch(_ plan:SearchPlan)async throws->SourceResponse{
        try await fetchPage(plan.request,source:plan.source,permission:plan.permission)
    }
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        guard permission.allows(request) else{throw SearchFailure.permission}
        let raw:String
        switch request.url.path {
        case "/search":raw = includeUnrelated ? #"{"books":[{"name":"其他","url":"/unrelated"},{"name":"小说","author":"作者","url":"/book"}]}"# : #"{"books":[{"name":"小说","author":"作者","url":"/book"}]}"#
        case "/book":raw = #"{"name":"小说","author":"作者","toc":"/toc"}"#
        case "/toc":raw = #"{"chapters":[{"name":"一","url":"/chapter"}]}"#
        default:throw SearchFailure.invalidResponse
        }
        return SourceResponse(data:Data(raw.utf8),url:request.url,status:200,contentType:"application/json",charset:nil)
    }
}
final class GroupingSwitchTests:XCTestCase {
    private func source(_ host:String)throws->SourceDocument{
        let raw:[String:Any]=["bookSourceUrl":"https://"+host,"searchUrl":"/search?q={{key}}","ruleSearch":["bookList":"$.books[*]","name":"$.name","author":"$.author","bookUrl":"$.url"],"ruleBookInfo":["name":"$.name","author":"$.author","tocUrl":"$.toc"],"ruleToc":["chapterList":"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url"]]
        return try SourceCodec.decode(JSONSerialization.data(withJSONObject:raw))[0]
    }
    private func plan(_ source:SourceDocument)throws->SearchPlan{
        try SearchPlan(source:source,keyword:"小说",permission:SearchPermission(sourceID:source.id,origin:XCTUnwrap(HTTPSOrigin(XCTUnwrap(URL(string:source.url))))))
    }
    private func hits(_ plan:SearchPlan,_ raw:String)throws->[SearchHit]{
        try plan.parse(SourceResponse(data:Data(raw.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil))
    }
    func testSourceCheckPrefersExactTitle()async throws{
        let src=try source("example.test"),p=try plan(src)
        let checked=try await SourceChecker(transport:EndToEndFixture(includeUnrelated:true)).check(source:src,keyword:"小说",permission:p.permission,includeDetail:true)
        XCTAssertEqual(checked.stage.rawValue,"detailAndTOC")
        XCTAssertEqual(checked.count,2)
        XCTAssertEqual(checked.chapters,1)
    }
    func testGroupingPreservesAlternatives()throws{
        let a=try plan(source("a.example.test")),b=try plan(source("b.example.test"))
        let first=try hits(a,#"{"books":[{"name":"Ａ书","author":"Writer","url":"/1"},{"name":"Ａ书","url":"/2"}]}"#)
        let second=try hits(b,#"{"books":[{"name":"A书","author":"writer","url":"/1"},{"name":"A书","author":"other","url":"/2"},{"name":"A书","url":"/3"}]}"#)
        let grouped=SearchGrouping.groups(first+second+first,sort:.sourceCount)
        XCTAssertEqual(grouped.count,4);XCTAssertEqual(grouped.first?.editions.count,2)
    }
    func testSwitchIdentityCoverageAndChapterNumber()throws{
        XCTAssertTrue(SourceSwitch.matchesBook(title:"《小说》",author:"作者：张三",otherTitle:"小说",otherAuthor:"张三 著"))
        XCTAssertFalse(SourceSwitch.matchesBook(title:"小说",author:"张三",otherTitle:"小说续集",otherAuthor:"张三"))
        XCTAssertFalse(SourceSwitch.matchesBook(title:"小说",author:"佚名",otherTitle:"小说",otherAuthor:"佚名"))
        let old=LibraryRecord(fields:["bookUrl":.string("old"),"durChapterTitle":.string("第一十二章：归来")])
        func ch(_ i:Int,_ title:String)->ChapterRecord{ChapterRecord(fields:["bookUrl":.string("new"),"url":.string("c\(i)"),"title":.string(title),"index":.integer(Int64(i))])}
        let same=ch(11,"第12章 归来")
        // Standard numeral spelling, not substring similarity.
        let normal=LibraryRecord(fields:["bookUrl":.string("old"),"durChapterTitle":.string("第十二章：归来")])
        XCTAssertEqual(SourceSwitch.suggestedChapter(previous:normal,oldChapters:[],newChapters:[same]),11)
        XCTAssertNil(SourceSwitch.suggestedChapter(previous:normal,oldChapters:[],newChapters:[ch(12,"第13章 归来")]))
        XCTAssertNil(SourceSwitch.suggestedChapter(previous:old,oldChapters:[],newChapters:[same,same]))
        let catalog=(0..<10).map{ch($0,"章 \($0)")}
        XCTAssertFalse(SourceSwitch.catalogCoverage(old:catalog,new:Array(catalog.prefix(7))))
        XCTAssertTrue(SourceSwitch.catalogCoverage(old:catalog,new:Array(catalog.prefix(8))))
        XCTAssertEqual(SearchDiagnostic.message(NetworkError.httpStatus(429)),"站点拒绝或限流（HTTP 429）")
    }
    func testVolumeAndExplicitAuthorConfirmation() throws {
        let previous = LibraryRecord(fields:["bookUrl":.string("old"),"origin":.string("a"),"name":.string("远航"),"durChapterTitle":.string("第二卷 第十二章 靠岸")])
        let new = LibraryRecord(fields:["bookUrl":.string("new"),"origin":.string("b"),"name":.string("远航"),"author":.string("甲")])
        let chapters = ["第1卷","第12章 靠岸","第2卷","第12章 靠岸"].enumerated().map { index, title in
            ChapterRecord(fields:["bookUrl":.string(new.id),"url":.string("c\(index)"),"title":.string(title),"index":.integer(Int64(index)),"isVolume":.bool(index % 2 == 0)])
        }
        XCTAssertEqual(SourceSwitch.suggestedChapter(previous:previous,oldChapters:[],newChapters:chapters),3)
        let detail = BookDetail(book:new,chapters:chapters)
        XCTAssertThrowsError(try SourceSwitch.replacement(previous:previous,detail:detail,selectedIndex:3))
        XCTAssertNoThrow(try SourceSwitch.replacement(previous:previous,detail:detail,selectedIndex:3,confirmUnknownAuthor:true))
        XCTAssertFalse(SourceSwitch.requiresAuthorConfirmation(title:"远航",author:"甲",otherTitle:"远航",otherAuthor:"乙"))
        XCTAssertFalse(SourceSwitch.requiresAuthorConfirmation(title:"远航",author:"",otherTitle:"远航续",otherAuthor:"甲"))
    }
    func testSwitchPosition()throws{
        let old=LibraryRecord(fields:["bookUrl":.string("old"),"origin":.string("a"),"name":.string("小说"),"author":.string("作者"),"durChapterTitle":.string("一"),"durChapterIndex":.integer(5),"durChapterPos":.integer(123),"customTag":.string("favorite")])
        let new=LibraryRecord(fields:["bookUrl":.string("new"),"origin":.string("b"),"name":.string("小说"),"author":.string("作者")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("new"),"url":.string("1"),"title":.string("一"),"index":.integer(0)])
        XCTAssertEqual(SourceSwitch.suggestedChapter(previous:old,oldChapters:[],newChapters:[chapter]),0)
        XCTAssertNil(SourceSwitch.suggestedChapter(previous:old,oldChapters:[],newChapters:[chapter,chapter]))
        let changed=try SourceSwitch.replacement(previous:old,detail:BookDetail(book:new,chapters:[chapter]),selectedIndex:0)
        XCTAssertEqual(changed.characterOffset,0);XCTAssertEqual(changed.fields["customTag"],.string("favorite"))
        guard case .object(let snapshot)=changed.fields["readerPreviousPosition"] else{return XCTFail("missing snapshot")}
        XCTAssertEqual(snapshot["characterOffset"],.integer(123))
        XCTAssertThrowsError(try SourceSwitch.replacement(previous:old,detail:BookDetail(book:new,chapters:[chapter]),selectedIndex:9))
    }
    func testSwitchArchivesBookmarks()throws{
        let old=LibraryRecord(fields:["bookUrl":.string("old"),"origin":.string("a"),"name":.string("小说"),"author":.string("作者")])
        let mark=ReadingBookmark(position:ReadingPosition(chapterURL:"old-chapter",chapterIndex:0,chapterTitle:"一",offset:12))
        let saved=try old.updatingReading(bookmark:.add(mark))
        let new=LibraryRecord(fields:["bookUrl":.string("new"),"origin":.string("b"),"name":.string("小说"),"author":.string("作者")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("new"),"url":.string("new-chapter"),"title":.string("一"),"index":.integer(0)])
        let changed=try SourceSwitch.replacement(previous:saved,detail:BookDetail(book:new,chapters:[chapter]),selectedIndex:0)
        XCTAssertTrue(changed.readingBookmarks.isEmpty)
        XCTAssertEqual(changed.readingPosition?.chapterURL,"new-chapter")
        guard case .array(let archives)=changed.fields["readerArchivedBookmarks"],case .object(let item)=archives.first else{return XCTFail("missing archive")}
        XCTAssertEqual(item["bookmarks"],saved.fields["readerBookmarks"])
        XCTAssertEqual(item["bookUrl"],.string("old"))
    }
    func testSwitchArchivesAnnotationsWithoutReanchoring()throws{
        let old=LibraryRecord(fields:["bookUrl":.string("old"),"origin":.string("a"),"name":.string("小说"),"author":.string("作者")])
        let position=ReadingPosition(chapterURL:"old-chapter",chapterIndex:0,chapterTitle:"一",offset:0,contentDigest:String(repeating:"a",count:64))
        let item=ReadingAnnotation(position:position,length:2,quote:"正文",note:"笔记")
        let saved=try old.updatingReading(bookmark:.addAnnotation(item))
        let new=LibraryRecord(fields:["bookUrl":.string("new"),"origin":.string("b"),"name":.string("小说"),"author":.string("作者")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("new"),"url":.string("new-chapter"),"title":.string("一"),"index":.integer(0)])
        let changed=try SourceSwitch.replacement(previous:saved,detail:BookDetail(book:new,chapters:[chapter]),selectedIndex:0)
        XCTAssertTrue(changed.readingAnnotations.isEmpty)
        guard case .array(let archives)=changed.fields["readerArchivedAnnotations"],case .object(let entry)=archives.first else{return XCTFail("missing archive")}
        XCTAssertEqual(entry["annotations"],saved.fields["readerAnnotations"])
    }
    func testFixtureEndToEnd()async throws{
        let source=try source("a.example.test"),plan=try plan(source)
        let result=try await SourceChecker(transport:EndToEndFixture()).check(source:source,keyword:"小说",permission:plan.permission,includeDetail:true)
        XCTAssertEqual(result.stage,.detailAndTOC);XCTAssertEqual(result.count,1);XCTAssertEqual(result.chapters,1)
    }
}
