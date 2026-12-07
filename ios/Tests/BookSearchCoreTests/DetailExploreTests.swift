import XCTest
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore

final class DetailExploreTests:XCTestCase {
    func source(_ changes:[String:Any]=[:])throws->SourceDocument {
        var fields:[String:Any]=["bookSourceUrl":"https://books.example.test","bookSourceName":"test","searchUrl":"/search?q={{key}}",
          "exploreUrl":"推荐::/popular?p={{page}}\n其他::https://other.test",
          "ruleSearch":["bookList":"$.books[*]","name":"$.name","bookUrl":"$.url"],
          "ruleExplore":["bookList":"$.items[*]","name":"$.title","bookUrl":"$.url"],
          "ruleBookInfo":["name":"$.name","tocUrl":"$.toc","coverUrl":"$.cover"],
          "ruleToc":["chapterList":"-$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url"]]
        fields.merge(changes){_,new in new}
        return try SourceCodec.decode(JSONSerialization.data(withJSONObject:fields))[0]
    }
    func permission(_ source:SourceDocument)throws->SearchPermission {
        SearchPermission(sourceID:source.id,origin:try XCTUnwrap(HTTPSOrigin(try XCTUnwrap(URL(string:source.url)))))
    }
    func response(_ url:URL,_ body:String)->SourceResponse {
        SourceResponse(data:Data(body.utf8),url:url,status:200,contentType:"application/json",charset:nil)
    }
    func testOnlineSearchAndTOCRetainParentAndSiblingContext()async throws{
        let src=try source([
            "ruleSearch":["bookList":"@CSS:div.book > a","name":"@js:result.parent().selectFirst('span').text()","bookUrl":"@js:result.attr('href')"],
            "ruleBookInfo":["init":"@CSS:main > h1","name":"@js:result.parent().selectFirst('h1').text()","tocUrl":"@js:result.nextElementSibling().attr('href')"],
            "ruleToc":["chapterList":"@CSS:li > a","chapterName":"@js:result.nextElementSibling().text()","chapterUrl":"@js:result.attr('href')"]
        ])
        let grant=try permission(src).grantingScript(true)
        let search=try SearchPlan(source:src,keyword:"fixture",permission:grant)
        let hits=try await search.parseOnline(response(search.request.url,"<div class='book'><a href='/book'>open</a><span>Book title</span></div>"))
        let hit=try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.name,"Book title")
        let plan=try BookDetailPlan(source:src,hit:hit,permission:grant)
        let book=try await plan.parseInfoOnline(response(plan.request.url,"<main><h1>Detail</h1><a href='/toc'>TOC</a></main>"))
        XCTAssertEqual(book.title,"Detail")
        let request=try plan.tocRequest(book)
        let chapters=try await plan.parseTOCOnline(response(request.url,"<ul><li><a href='/one'>link</a><span>Chapter one</span></li><li><a href='/two'>link</a><span>Chapter two</span></li></ul>"),book:book)
        XCTAssertEqual(chapters.map(\.title),["Chapter one","Chapter two"])
    }
    func testOnlineScriptListResultKeepsDOMForFieldRules()async throws{
        let src=try source(["ruleSearch":["bookList":"@js:Jsoup.parse(result).select('div.book > a')","name":"@js:result.parent().selectFirst('span').text()","bookUrl":"@js:result.attr('href')"]])
        let grant=try permission(src).grantingScript(true)
        let plan=try SearchPlan(source:src,keyword:"fixture",permission:grant)
        let hits=try await plan.parseOnline(response(plan.request.url,"<div class='book'><a href='/book'>open</a><span>Book title</span></div>"))
        XCTAssertEqual(hits.map(\.name),["Book title"])
    }
    func testStaticLinkOptionsSurviveSearchDetailTOCAndRoundTrip()async throws{
        let src=try source()
        let base=try permission(src)
        let grant=SearchPermission(sourceID:src.id,origin:base.origin,allowPOST:true)
        let search=try SearchPlan(source:src,keyword:"x",permission:grant)
        let data=try JSONSerialization.data(withJSONObject:["books":[["name":"Book","url":#"/detail,{"method":"POST","body":"id=1"}"#]]])
        let response=SourceResponse(data:data,url:search.request.url,status:200,contentType:"application/json",charset:nil)
        let hits=try await search.parseOnline(response)
        let hit=try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.bookURL.absoluteString,"https://books.example.test/detail")
        let detail=try BookDetailPlan(source:src,hit:hit,permission:grant)
        XCTAssertEqual(detail.request.method,.post)
        XCTAssertEqual(detail.request.body,Data("id=1".utf8))
        let bookData=try JSONSerialization.data(withJSONObject:["name":"Book","toc":#"/toc,{"method":"POST","body":"id=1"}"#])
        let book=try await detail.parseInfoOnline(SourceResponse(data:bookData,url:detail.request.url,status:200,contentType:"application/json",charset:nil))
        let restored=try JSONDecoder().decode(LibraryRecord.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(try BookDetailPlan(source:src,book:restored,permission:grant).request.body,Data("id=1".utf8))
        let toc=try detail.tocRequest(restored)
        XCTAssertEqual(toc.method,.post)
        let tocData=try JSONSerialization.data(withJSONObject:["chapters":[["name":"one","url":#"/read,{"method":"POST","body":"id=1"}"#],["name":"two","url":#"/read,{"method":"POST","body":"id=2"}"#]]])
        let chapters=try await detail.parseTOCOnline(SourceResponse(data:tocData,url:toc.url,status:200,contentType:"application/json",charset:nil),book:restored)
        XCTAssertEqual(chapters.count,2)
        XCTAssertNotEqual(chapters[0].url,chapters[1].url)
        XCTAssertNotNil(chapters[0].fields["readerChapterRequestRule"])
        XCTAssertThrowsError(try BookDetailPlan(source:src,book:restored,permission:base))
        XCTAssertThrowsError(try RuleRequestAddress.request(url:hit.bookURL,rule:#"https://other.test/detail,{"method":"POST"}"#,source:src,permission:grant))
    }
    func testAutomaticNetworkPolicyDistinguishesOrdinaryAndNetworkRules()throws{
        let ordinary=try source(["ruleContent":["content":"$.body"]])
        XCTAssertFalse(MainSourceEngine.needsNetwork(ordinary,contentOnly:true))
        let network=try source(["ruleContent":["content":"@js:java.ajax(result)"]])
        XCTAssertTrue(MainSourceEngine.needsNetwork(network,contentOnly:true))
        let searchOnly=try source(["ruleSearch":["name":"@js:java.ajax(result)"],"ruleContent":["content":"$.body"]])
        XCTAssertTrue(MainSourceEngine.needsNetwork(searchOnly))
        XCTAssertFalse(MainSourceEngine.needsNetwork(searchOnly,contentOnly:true))
    }
    func testExploreStaticFormats()throws{
        let source=try source()
        let categories=try ExploreCategory.categories(source)
        XCTAssertEqual(categories.map(\.title),["推荐"])
        let plan=try SearchPlan(source:source,keyword:"",page:2,permission:permission(source),category:categories[0])
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/popular?p=2")
        XCTAssertEqual(try plan.parse(response(plan.request.url,#"{"items":[{"title":"发现书籍","url":"/book"}]}"#)).map(\.name),["发现书籍"])
        let json=try self.source(["exploreUrl":#"[{"title":"分类","url":"/list"},{"title":"按钮","url":"/list","type":"button"}]"#])
        XCTAssertEqual(try ExploreCategory.categories(json).map(\.title),["分类"])
    }
    func testDisabledAndDynamicExplore()throws{
        XCTAssertTrue(try ExploreCategory.categories(source(["enabledExplore":false])).isEmpty)
        XCTAssertThrowsError(try ExploreCategory.categories(source(["exploreUrl":"@js:result"])))
    }
    func hit(_ source:SourceDocument)throws->SearchHit {
        let plan=try SearchPlan(source:source,keyword:"book",permission:permission(source))
        return try XCTUnwrap(plan.parse(response(plan.request.url,#"{"books":[{"name":"旧书名","url":"/book"}]}"#)).first)
    }
    func testOptionalCoverRuleDoesNotBreakSearchOrDetail()async throws{
        let src=try source(["ruleSearch":["bookList":"$.books[*]","name":"$.name","bookUrl":"$.url","coverUrl":"@js:throw new Error('bad cover')"],"ruleBookInfo":["name":"$.name","tocUrl":"$.toc","coverUrl":"@js:throw new Error('bad cover')"]])
        let grant=try permission(src)
        let search=try SearchPlan(source:src,keyword:"书",permission:grant)
        let fixture=response(search.request.url,#"{"books":[{"name":"书","url":"/book"}]}"#)
        let hits=try await search.parseOnline(fixture)
        let hit=try XCTUnwrap(hits.first)
        XCTAssertNil(hit.coverURL)
        let plan=try BookDetailPlan(source:src,hit:hit,permission:grant)
        let book=try await plan.parseInfoOnline(response(plan.request.url,#"{"name":"书","toc":"/toc"}"#))
        XCTAssertEqual(book.title,"书")
        XCTAssertNil(book.fields["coverUrl"])
    }
    func testCoverMetadataDoesNotGrantCrossOriginPageAccess()async throws{
        let src=try source(["ruleSearch":["bookList":"$.books[*]","name":"$.name","bookUrl":"$.url","coverUrl":"$.cover"]])
        let grant=try permission(src)
        let search=try SearchPlan(source:src,keyword:"书",permission:grant)
        let fixture=response(search.request.url,#"{"books":[{"name":"书","url":"/book","cover":"https://cdn.example.test/a.jpg"}]}"#)
        let hit=try XCTUnwrap(try search.parse(fixture).first)
        let online=try await search.parseOnline(fixture)
        XCTAssertEqual(hit.coverURL?.absoluteString,"https://cdn.example.test/a.jpg")
        XCTAssertEqual(online.first?.coverURL,hit.coverURL)
        let plan=try BookDetailPlan(source:src,hit:hit,permission:grant)
        let bookResponse=response(plan.request.url,#"{"name":"书","toc":"/toc","cover":"https://cdn.example.test/b.jpg"}"#)
        let book=try plan.parseInfo(bookResponse)
        let onlineBook=try await plan.parseInfoOnline(bookResponse)
        XCTAssertEqual(book.fields["coverUrl"]?.string,"https://cdn.example.test/b.jpg")
        XCTAssertEqual(onlineBook.fields["coverUrl"],book.fields["coverUrl"])
        XCTAssertFalse(grant.allows(SourceRequest(url:try XCTUnwrap(hit.coverURL))))
        XCTAssertThrowsError(try plan.parseInfo(response(plan.request.url,#"{"toc":"https://cdn.example.test/toc"}"#)))
    }
    func testInfoAndTOC()throws{
        let source=try source(),hit=try hit(source)
        let plan=try BookDetailPlan(source:source,hit:hit,permission:permission(source))
        let book=try plan.parseInfo(response(plan.request.url,#"{"name":"书名","toc":"/toc","cover":"/cover.jpg"}"#))
        XCTAssertEqual(book.title,"书名")
        let request=try plan.tocRequest(book)
        let chapters=try plan.parseTOC(response(request.url,#"{"chapters":[{"name":"二","url":"/2"},{"name":"一","url":"/1"},{"name":"跨站","url":"https://other.test/"}]}"#),book:book)
        XCTAssertEqual(chapters.map(\.title),["一","二"])
        XCTAssertEqual(chapters.map(\.index),[0,1])
    }
    func testRepeatedURLDistinctChapterIdentity()async throws{
        let source=try source(),hit=try hit(source)
        let plan=try BookDetailPlan(source:source,hit:hit,permission:permission(source))
        let book=try plan.parseInfo(response(plan.request.url,#"{"name":"书名","toc":"/toc"}"#))
        let request=try plan.tocRequest(book)
        let fixture=response(request.url,#"{"chapters":[{"name":"二","url":"/same"},{"name":"一","url":"/same"},{"name":"一","url":"/same"},{"name":"三","url":"/unique"}]}"#)
        let chapters=try plan.parseTOC(fixture,book:book)
        XCTAssertEqual(chapters.map(\.title),["三","一","二"])
        XCTAssertEqual(Set(chapters.map(\.url)).count,3)
        XCTAssertEqual(chapters[0].url,chapters[0].requestURL)
        XCTAssertEqual(chapters[1].requestURL,chapters[2].requestURL)
        XCTAssertTrue(chapters[1].url.hasPrefix("reader-chapter://sha256/"))
        XCTAssertEqual(chapters[1].fields["url"]?.string,chapters[1].requestURL)
        let online=try await plan.parseTOCOnline(fixture,book:book)
        XCTAssertEqual(online,chapters)
        let reversed=try ChapterIdentity.normalize(Array(chapters.reversed()))
        XCTAssertEqual(Set(reversed.map(\.url)),Set(chapters.map(\.url)))
        XCTAssertEqual(try ChapterIdentity.normalize(chapters+chapters),chapters)
    }
    func testRejectCrossOriginAndDynamicTOC()throws{
        let source=try source(),hit=try hit(source)
        let plan=try BookDetailPlan(source:source,hit:hit,permission:permission(source))
        XCTAssertThrowsError(try plan.parseInfo(response(plan.request.url,#"{"toc":"https://other.test/toc"}"#)))
        let bad=try self.source(["ruleToc":["chapterList":"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url","nextTocUrl":"@js:result"]])
        XCTAssertThrowsError(try BookDetailPlan(source:bad,hit:hit,permission:permission(bad)))
    }
}
