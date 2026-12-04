import XCTest
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore

private struct TOCFixture:BookPageTransport {
    let pages:[String:String]
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        guard permission.allows(request),let body=pages[request.url.path] else{throw SearchFailure.invalidResponse}
        return SourceResponse(data:Data(body.utf8),url:request.url,status:200,contentType:"application/json",charset:nil)
    }
}
final class StageBTests:XCTestCase{
    func source(search:String="/search?q={{key}}",reverse:Bool=false)throws->SourceDocument{
        try XCTUnwrap(SourceCodec.decode(JSONSerialization.data(withJSONObject:[
            "bookSourceUrl":"https://books.example.test","bookSourceName":"fixture","searchUrl":search,
            "ruleSearch":["bookList":"$.books[*]","name":"$.name","bookUrl":"$.url"],
            "ruleBookInfo":["name":"$.name","tocUrl":"$.toc"],
            "ruleToc":["chapterList":(reverse ? "-" : "")+"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url","nextTocUrl":"$.next"]
        ])).first)
    }
    func permission(_ source:SourceDocument)throws->SearchPermission{
        SearchPermission(sourceID:source.id,origin:try XCTUnwrap(HTTPSOrigin(try XCTUnwrap(URL(string:source.url)))))
    }
    func testExplicitScriptURL()async throws{
        let source=try source(search:"@js:'/search?q=' + encodeURIComponent(key) + '&p=' + page"),grant=try permission(source)
        do{_ = try await SearchPlan.prepare(source:source,keyword:"甲 &",permission:grant);XCTFail("no implicit script execution")}catch{}
        let plan=try await SearchPlan.prepare(source:source,keyword:"甲 &",page:2,permission:grant,allowScript:true)
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/search?q=%E7%94%B2%20%26&p=2")
        XCTAssertEqual(plan.source,source)
        let bad=try self.source(search:"@js:'https://other.test/'")
        do{_ = try await SearchPlan.prepare(source:bad,keyword:"x",permission:permission(bad),allowScript:true);XCTFail("cross origin")}catch{}
    }
    func testScriptDiscoveryAndRuleComposition()async throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://books.example.test","exploreUrl":"@js:[{title:'推荐',url:'/popular?p={{page}}'},{title:'拒绝',url:'https://other.test/'}]","ruleExplore":{"bookList":"$.books[*]","name":"$.missing||$.name","bookUrl":"$.url"}}"#.utf8))[0]
        let grant=try permission(source)
        do{_ = try await ExploreCategory.prepare(source,permission:grant);XCTFail("no implicit execution")}catch{}
        let categories=try await ExploreCategory.prepare(source,permission:grant,allowScript:true)
        XCTAssertEqual(categories.map(\.title),["推荐"])
        let category=try XCTUnwrap(categories.first)
        let plan=try await SearchPlan.prepareDiscovery(source:source,category:category,page:2,permission:grant,allowScript:true)
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/popular?p=2")
        let response=SourceResponse(data:Data(#"{"books":[{"name":"书","url":"/book"}]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try plan.parse(response).map(\.name),["书"])
        XCTAssertThrowsError(try OnlineSelector.validate("$.name||@js:result",list:false))
    }
    func testScriptSearchDetailAndTOC()async throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://books.example.test","searchUrl":"/search?q={{key}}","ruleSearch":{"bookList":"@js:JSON.parse(result).books","name":"@js:JSON.parse(result).name","bookUrl":"@js:JSON.parse(result).url"},"ruleBookInfo":{"name":"@js:JSON.parse(result).name","tocUrl":"@js:JSON.parse(result).toc"},"ruleToc":{"chapterList":"@js:JSON.parse(result).chapters","chapterName":"@js:JSON.parse(result).name","chapterUrl":"@js:JSON.parse(result).url","isPay":"@js:JSON.parse(result).paid","nextTocUrl":"@js:JSON.parse(result).next || null"}}"#.utf8))[0]
        let grant=try permission(source)
        XCTAssertThrowsError(try SearchPlan(source:source,keyword:"x",permission:grant))
        let plan=try await SearchPlan.prepare(source:source,keyword:"x",permission:grant,allowScript:true)
        let fixture=TOCFixture(pages:["/search":#"{"books":[{"name":"书","url":"/book"}]}"#,"/book":#"{"name":"详情","toc":"/toc"}"#,"/toc":#"{"chapters":[{"name":"一","url":"/1","paid":false}],"next":"/toc2"}"#,"/toc2":#"{"chapters":[{"name":"二","url":"/2","paid":true}]}"#])
        let response=try await fixture.fetchPage(plan.request,source:source,permission:plan.permission)
        let hits=try await plan.parseOnline(response)
        let hit=try XCTUnwrap(hits.first)
        XCTAssertThrowsError(try BookDetailPlan(source:source,hit:hit,permission:grant))
        let detail=try await BookDetailPlan(source:source,hit:hit,permission:plan.permission).load(using:fixture)
        XCTAssertEqual(detail.book.title,"详情")
        XCTAssertEqual(detail.chapters.map(\.title),["一","二"])
        XCTAssertEqual(detail.chapters.last?.fields["isPay"],.bool(true))
    }
    func detail(_ source:SourceDocument)throws->BookDetailPlan{
        let grant=try permission(source),plan=try SearchPlan(source:source,keyword:"x",permission:grant)
        let hit=try XCTUnwrap(plan.parse(SourceResponse(data:Data(#"{"books":[{"name":"书","url":"/book"}]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)).first)
        return try BookDetailPlan(source:source,hit:hit,permission:grant)
    }
    func testMultiPageTOC()async throws{
        let plan=try detail(source())
        let fixture=TOCFixture(pages:["/book":#"{"name":"书","toc":"/toc"}"#,"/toc":#"{"chapters":[{"name":"一","url":"/1"},{"name":"二","url":"/2"}],"next":"/toc2"}"#,"/toc2":#"{"chapters":[{"name":"二","url":"/2"},{"name":"三","url":"/3"}]}"#])
        let result=try await plan.load(using:fixture)
        XCTAssertEqual(result.chapters.map(\.title),["一","二","三"])
        XCTAssertEqual(result.chapters.map(\.index),[0,1,2])
        let reversed=try await detail(source(reverse:true)).load(using:fixture)
        XCTAssertEqual(reversed.chapters.map(\.title),["三","二","一"])
    }
    func testTOCCycleAndCrossOrigin()async throws{
        let plan=try detail(source())
        for next in ["/toc","https://other.test/toc"]{
            let fixture=TOCFixture(pages:["/book":#"{"name":"书","toc":"/toc"}"#,"/toc":"{\"chapters\":[{\"name\":\"一\",\"url\":\"/1\"}],\"next\":\"\(next)\"}"])
            do{_ = try await plan.load(using:fixture);XCTFail("unsafe next page")}catch{}
        }
    }
}
