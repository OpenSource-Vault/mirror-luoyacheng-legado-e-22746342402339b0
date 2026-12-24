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
private actor OrderedLibraryFixture:BookPageTransport{
    let pages:[String:String]
    private var visits:[String]=[]
    init(pages:[String:String]){self.pages=pages}
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        guard permission.allows(request),let body=pages[request.url.path] else{throw SearchFailure.invalidResponse}
        visits.append(request.url.path)
        return SourceResponse(data:Data(body.utf8),url:request.url,status:200,contentType:"application/javascript",charset:nil)
    }
    func paths()->[String]{visits}
}
private struct RevokingLibraryFixture:BookPageTransport{
    let store:SourceAuthorizationStore
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        guard permission.authorization != nil,permission.allows(request) else{throw SearchFailure.invalidResponse}
        try store.revoke(sourceKey:source.id)
        return SourceResponse(data:Data("fixture".utf8),url:request.url,status:200,contentType:"text/plain",charset:nil)
    }
}
final class StageBTests:XCTestCase{
    func testDerivedAuthorizationAndRemoteLibraryRevocation()async throws{
        let initial=try source()
        var fields=initial.fields
        fields["jsLib"] = .string("https://books.example.test/lib.js")
        let src=SourceDocument(kind:.book,fields:fields),base=try permission(src)
        let store=SourceAuthorizationStore()
        let lease=try store.grant(sourceKey:src.id,origin:base.origin,expiresAt:Date().addingTimeInterval(60),allowScriptNetwork:true)
        let parent=SearchPermission(sourceID:src.id,origin:base.origin,allowScript:true,allowScriptNetwork:true,authorization:lease)
        let child=try parent.anonymousScriptGrant()
        let request=SourceRequest(url:URL(string:src.url)!)
        XCTAssertTrue(child.allows(request))
        let wrong=SearchPermission(sourceID:"another-source",origin:base.origin,authorization:lease)
        XCTAssertFalse(wrong.allows(request))
        do{
            _=try await InlineSourceLibrary.resolveAuthorized(src,permission:parent,transport:RevokingLibraryFixture(store:store))
            XCTFail("revoked library response must not be delivered")
        }catch SearchFailure.permission{}
        XCTAssertFalse(child.allows(request))
        XCTAssertThrowsError(try parent.anonymousScriptGrant())
    }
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
    func testLoginResponseCheckRequiresExplicitGrantAndPreservesResponse()async throws{
        let original=try source()
        var fields=original.fields
        fields["loginCheckJs"] = .string("if(result.code()!==200 || result.body()!=='ok')throw Error('secret'); result")
        let source=SourceDocument(kind:.book,fields:fields)
        let base=try XCTUnwrap(URL(string:source.url)),origin=try XCTUnwrap(HTTPSOrigin(base))
        let response=SourceResponse(data:Data("ok".utf8),url:base,status:200,contentType:"text/plain",charset:nil)
        let grant=SearchPermission(sourceID:source.id,origin:origin,allowScript:true,allowLogin:true)
        try await LoginResponseCheck.verify(response,source:source,permission:grant)
        XCTAssertEqual(try response.text(),"ok")
        let denied=SearchPermission(sourceID:source.id,origin:origin,allowLogin:true)
        do{try await LoginResponseCheck.verify(response,source:source,permission:denied);XCTFail("missing script grant")}catch{}
        let failed=SourceResponse(data:Data("expired".utf8),url:base,status:200,contentType:"text/plain",charset:nil)
        do{try await LoginResponseCheck.verify(failed,source:source,permission:grant);XCTFail("expired session")}catch{}
        try await LoginResponseCheck.verify(failed,source:source,permission:SearchPermission(sourceID:source.id,origin:origin))
    }
    func testLoginDiagnosticDoesNotIncludePageOrException() async throws {
        var fields = try source().fields
        fields["loginCheckJs"] = .string("throw Error(result.body())")
        let src = SourceDocument(kind:.book,fields:fields)
        let base = try XCTUnwrap(URL(string:src.url))
        let grant = SearchPermission(sourceID:src.id,origin:try XCTUnwrap(HTTPSOrigin(base)),allowScript:true,allowLogin:true)
        let response = SourceResponse(data:Data("sensitive-page".utf8),url:base,status:200,contentType:"text/plain",charset:nil)
        do {
            try await LoginResponseCheck.verify(response,source:src,permission:grant)
            XCTFail("invalid login must fail")
        } catch {
            let reason = SearchDiagnostic.message(error)
            XCTAssertTrue(reason.contains("重新登录"))
            XCTAssertFalse(reason.contains("sensitive-page"))
        }
    }
    func testLoginCheckPureJavaUtilitiesWithoutNetwork()async throws{
        let original=try source()
        var fields=original.fields
        fields["loginCheckJs"] = .string("java.md5Encode(result.body())==='900150983cd24fb0d6963f7d28e17f72' && typeof java.ajax==='undefined' && typeof Packages.java.net==='undefined'")
        let source=SourceDocument(kind:.book,fields:fields)
        let base=try XCTUnwrap(URL(string:source.url)),origin=try XCTUnwrap(HTTPSOrigin(base))
        let response=SourceResponse(data:Data("abc".utf8),url:base,status:200,contentType:"text/plain",charset:nil)
        let grant=SearchPermission(sourceID:source.id,origin:origin,allowScript:true,allowLogin:true)
        try await LoginResponseCheck.verify(response,source:source,permission:grant)
    }
    func testMainSourceInspectionAndDispatch()async throws{
        let script="""
        const config={bookSourceUrl:'https://books.example.test',bookSourceName:'JS fixture'};
        function search(key,page){return [{name:key,bookUrl:'/book'}]}
        function getBookInfo(book){return {name:book.name+' detail',tocUrl:'/toc'}}
        function getChapters(book){return [{title:'一',url:'/one'},{title:'二',url:'/two',isPay:true}]}
        function getContent(chapter,book,nextChapterUrl){return chapter.title+' '+nextChapterUrl}
        """
        let imported=try await MainSourceEngine.inspect(script)
        XCTAssertFalse(imported.enabled)
        XCTAssertEqual(imported.fields["mainJs"],.string(script))
        let source=try imported.updating(SourceMetadataPatch(enabled:true))
        let grant=try permission(source),fixture=TOCFixture(pages:[:])
        do{_ = try await MainSourceEngine.search(source:source,keyword:"书",permission:grant);XCTFail("no permission")}catch{}
        let approved=grant.grantingScript(true)
        let hits=try await MainSourceEngine.search(source:source,keyword:"书",permission:approved,transport:fixture)
        let hit=try XCTUnwrap(hits.first)
        let detail=try await BookDetailPlan(source:source,hit:hit,permission:approved).load(using:fixture)
        XCTAssertEqual(detail.book.title,"书 detail")
        XCTAssertEqual(detail.chapters.map(\.title),["一","二"])
        let result=try await MainSourceEngine.content(source:source,book:detail.book.fields,chapter:detail.chapters[0],nextChapterURL:detail.chapters[1].url,permission:approved,transport:fixture)
        XCTAssertEqual(result,"一 https://books.example.test/two")
        do{_ = try await MainSourceEngine.content(source:source,book:detail.book.fields,chapter:detail.chapters[1],nextChapterURL:nil,permission:approved,transport:fixture);XCTFail("paid flag")}catch{}
    }
    func testMainSourceNetworkPermission()async throws{
        let script="""
        const config={bookSourceUrl:'https://books.example.test',bookSourceName:'network fixture'};
        function search(key,page){return JSON.parse(java.ajax('/search'))}
        function getChapters(book){return []}
        function getContent(chapter,book,nextChapterUrl){return ''}
        """
        let imported=try await MainSourceEngine.inspect(script)
        let source=try imported.updating(SourceMetadataPatch(enabled:true))
        let grant=try permission(source)
        let fixture=TOCFixture(pages:["/search":#"[{"name":"书","bookUrl":"/book"}]"#])
        do{_ = try await MainSourceEngine.search(source:source,keyword:"x",permission:grant.grantingScript(true),transport:fixture);XCTFail("no network grant")}catch{}
        let approved=SearchPermission(sourceID:source.id,origin:grant.origin,allowScript:true,allowScriptNetwork:true)
        let hits=try await MainSourceEngine.search(source:source,keyword:"x",permission:approved,transport:fixture)
        XCTAssertEqual(hits.map(\.name),["书"])
        let conflict=SearchPermission(sourceID:source.id,origin:grant.origin,allowScript:true,allowLogin:true,allowScriptNetwork:true)
        do{_ = try await MainSourceEngine.search(source:source,keyword:"x",permission:conflict,transport:fixture);XCTFail("credential isolation")}catch{}
    }
    func testBoundedOnlineXPathAndJSONPath()throws{
        let base=try source()
        var fields=base.fields
        fields["ruleSearch"] = .object(["bookList":.string("@XPath://div[@class='book']"),"name":.string("@XPath://h2/text()##广告##"),"bookUrl":.string("@XPath://a/@href")])
        let htmlSource=SourceDocument(kind:.book,fields:fields),grant=try permission(htmlSource)
        let plan=try SearchPlan(source:htmlSource,keyword:"x",permission:grant)
        let html="<html><body><div class='book'><h2>广告小说</h2><a href='/book'>链接</a></div></body></html>"
        let response=SourceResponse(data:Data(html.utf8),url:plan.request.url,status:200,contentType:"text/html",charset:nil)
        XCTAssertEqual(try plan.parse(response).map(\.name),["小说"])
        for rule in ["@XPath://a/ancestor::div","@XPath://a//b","@XPath://a[count(*)>0]","@regex:(a+)+","text##(a+)+##x"]{
            XCTAssertThrowsError(try OnlineSelector.validate(rule,list:false))
        }
        for rule in ["$.books[-1]","$.books[0:3:2]","$.books[0,2]","$['book name']"]{
            XCTAssertNoThrow(try OnlineSelector.validate(rule,list:true))
        }
        fields["ruleSearch"] = .object(["bookList":.string("$.books[0:3:2]"),"name":.string("$.name"),"bookUrl":.string("$.url")])
        let jsonSource=SourceDocument(kind:.book,fields:fields)
        let jsonPlan=try SearchPlan(source:jsonSource,keyword:"x",permission:permission(jsonSource))
        let json=SourceResponse(data:Data(#"{"books":[{"name":"一","url":"/1"},{"name":"二","url":"/2"},{"name":"三","url":"/3"}]}"#.utf8),url:jsonPlan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try jsonPlan.parse(json).map(\.name),["一","三"])
    }
    func testOriginalSearchRulesWithEmbeddedJSONAndAttributes()throws{
        let base=try source()
        var fields=base.fields
        fields["ruleSearch"] = .object(["bookList":.string("$.books[*]"),"name":.string("{$.name}"),"bookUrl":.string("/book/{$.id}")])
        let jsonSource=SourceDocument(kind:.book,fields:fields)
        let jsonPlan=try SearchPlan(source:jsonSource,keyword:"x",permission:permission(jsonSource))
        let json=SourceResponse(data:Data(#"{"books":[{"name":"甲","id":42}]}"#.utf8),url:jsonPlan.request.url,status:200,contentType:"application/json",charset:nil)
        let hits=try jsonPlan.parse(json)
        XCTAssertEqual(hits.map(\.name),["甲"])
        XCTAssertEqual(hits.count,1)
        fields["ruleSearch"] = .object(["bookList":.string("@CSS:div[data-kind='book']"),"name":.string("@CSS:h2@text"),"bookUrl":.string("@CSS:a[data-id]@href")])
        let htmlSource=SourceDocument(kind:.book,fields:fields)
        let htmlPlan=try SearchPlan(source:htmlSource,keyword:"x",permission:permission(htmlSource))
        let html=SourceResponse(data:Data("<div data-kind='book'><h2>甲</h2><a data-id='42' href='/book/42'>链接</a></div><div data-kind='other'><h2>乙</h2></div>".utf8),url:htmlPlan.request.url,status:200,contentType:"text/html",charset:nil)
        XCTAssertEqual(try htmlPlan.parse(html).map(\.name),["甲"])
    }
    func testRemoteLibraryRequiresSeparateGrant()async throws{
        let base=try source()
        var fields=base.fields
        fields["jsLib"] = .string(#"{"helper":"https://books.example.test/lib.js"}"#)
        let src=SourceDocument(kind:.book,fields:fields),grant=try permission(src)
        let fixture=TOCFixture(pages:["/lib.js":"function decorate(s){return s+'!'}"])
        do{_ = try await InlineSourceLibrary.resolveAuthorized(src,permission:grant.grantingScript(true),transport:fixture);XCTFail("missing network permission")}catch{}
        let allowed=SearchPermission(sourceID:src.id,origin:grant.origin,allowScript:true,allowScriptNetwork:true)
        let code=try await InlineSourceLibrary.resolveAuthorized(src,permission:allowed,transport:fixture)
        XCTAssertEqual(code,"function decorate(s){return s+'!'}")
        fields["jsLib"] = .string(#"{"helper":"https://other.test/lib.js"}"#)
        do{_ = try await InlineSourceLibrary.resolveAuthorized(SourceDocument(kind:.book,fields:fields),permission:allowed,transport:fixture);XCTFail("cross origin")}catch{}
    }
    func testOrderedRemoteLibrariesAndPreflight()async throws{
        let base=try source()
        var fields=base.fields
        fields["jsLib"] = .string(#"{"z":"https:\/\/books.example.test\/first.js","a":"https://books.example.test/second.js"}"#)
        let src=SourceDocument(kind:.book,fields:fields),grant=try permission(src)
        let approved=SearchPermission(sourceID:src.id,origin:grant.origin,allowScript:true,allowScriptNetwork:true)
        let fixture=OrderedLibraryFixture(pages:["/first.js":"const prefix='A'","/second.js":"function makeURL(key){return '/search?q='+prefix+key}"])
        let combined=try await InlineSourceLibrary.resolveAuthorized(src,permission:approved,transport:fixture)
        XCTAssertEqual(combined,"const prefix='A'\n;\nfunction makeURL(key){return '/search?q='+prefix+key}")
        let order=await fixture.paths()
        XCTAssertEqual(order,["/first.js","/second.js"])
        fields["jsLib"] = .string(#"{"first":"https://books.example.test/first.js","other":"https://other.test/second.js"}"#)
        let blocked=OrderedLibraryFixture(pages:["/first.js":"1"])
        do{_ = try await InlineSourceLibrary.resolveAuthorized(SourceDocument(kind:.book,fields:fields),permission:approved,transport:blocked);XCTFail("preflight all URLs")}catch{}
        let blockedPaths=await blocked.paths()
        XCTAssertTrue(blockedPaths.isEmpty)
        fields["jsLib"] = .string(#"{"a":"https://books.example.test/first.js","a":"https://books.example.test/second.js"}"#)
        do{_ = try await InlineSourceLibrary.resolveAuthorized(SourceDocument(kind:.book,fields:fields),permission:approved,transport:blocked);XCTFail("duplicate key")}catch{}
        let duplicatePaths=await blocked.paths()
        XCTAssertTrue(duplicatePaths.isEmpty)
    }
    func testRemoteLibraryCombinedBudget()async throws{
        let base=try source()
        var fields=base.fields
        fields["jsLib"] = .string(#"{"a":"https://books.example.test/a.js","b":"https://books.example.test/b.js"}"#)
        let src=SourceDocument(kind:.book,fields:fields),grant=try permission(src)
        let approved=SearchPermission(sourceID:src.id,origin:grant.origin,allowScript:true,allowScriptNetwork:true)
        let payload=String(repeating:"x",count:70*1024)
        let fixture=OrderedLibraryFixture(pages:["/a.js":payload,"/b.js":payload])
        do{_ = try await InlineSourceLibrary.resolveAuthorized(src,permission:approved,transport:fixture);XCTFail("combined byte budget")}catch SearchFailure.limit{}
    }
    func testRuleSourceNetworkAndRemoteLibrary()async throws{
        let raw = #"{"bookSourceUrl":"https://books.example.test","bookSourceName":"rule fixture","searchUrl":"@js:makeURL(key)","jsLib":{"lib":"https://books.example.test/lib.js"},"ruleSearch":{"bookList":"$.books[*]","name":"@js:JSON.parse(java.ajax(JSON.parse(result).extra)).name","bookUrl":"$.url"}}"#
        var fields=try XCTUnwrap(SourceCodec.decode(Data(raw.utf8)).first).fields
        fields["jsLib"] = .string(#"{"lib":"https://books.example.test/lib.js"}"#)
        let source=SourceDocument(kind:.book,fields:fields)
        let grant=try permission(source),fixture=TOCFixture(pages:["/lib.js":"function makeURL(key){return '/search?q='+encodeURIComponent(key)}","/search":#"{"books":[{"extra":"/extra","url":"/book"}]}"#,"/extra":#"{"name":"网络书名"}"#])
        do{_ = try await SearchPlan.prepare(source:source,keyword:"x",permission:grant,allowScript:true,transport:fixture);XCTFail("remote library needs separate network grant")}catch{}
        let approved=SearchPermission(sourceID:source.id,origin:grant.origin,allowScript:true,allowScriptNetwork:true)
        let plan=try await SearchPlan.prepare(source:source,keyword:"x",permission:approved,transport:fixture)
        let response=try await fixture.fetchPage(plan.request,source:source,permission:approved)
        let hits=try await plan.parseOnline(response,transport:fixture)
        XCTAssertEqual(hits.map(\.name),["网络书名"])
        let conflict=SearchPermission(sourceID:source.id,origin:grant.origin,allowScript:true,allowLogin:true,allowScriptNetwork:true)
        do{_ = try await SearchPlan.prepare(source:source,keyword:"x",permission:conflict,transport:fixture);XCTFail("credentials cannot mix with JS network")}catch{}
    }
    func testOnlineAdvancedSelectors()throws{
        for selector in ["$..name","$.books[?(@.price>=5 && @.name!='C')].name",#"##ID:(\d{1,8})##[$1]###"#]{
            XCTAssertNoThrow(try OnlineSelector.validate(selector,list:false))
        }
        XCTAssertThrowsError(try OnlineSelector.validate("$.books[?(@.price==2 || @.name =~ /A/)]",list:true))
        XCTAssertThrowsError(try OnlineSelector.validate("text##(a+)+##x",list:false))
    }
    func testInlineAnalyzeUrlExpressionsBeforePageSelection()async throws{
        let src=try source(search:"/<first,other>?q={{encodeURIComponent(key)}}&p={{page+1}}&v={{({a:'A'}).a}}")
        let grant=try permission(src).grantingScript(true)
        let plan=try await SearchPlan.prepare(source:src,keyword:"甲 &",page:2,permission:grant)
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/other?q=%E7%94%B2%20%26&p=3&v=A")
        do{_=try await SearchPlan.prepare(source:src,keyword:"x",permission:permission(src));XCTFail("missing JS permission")}catch{}
    }
    func testInlineAnalyzeUrlDivisionAndComments()async throws{
        let src=try source(search:"/search?p={{(page /* }} */ + 2) / 2}}&v={{12 / 3}}")
        let grant=try permission(src).grantingScript(true)
        let plan=try await SearchPlan.prepare(source:src,keyword:"x",page:4,permission:grant)
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/search?p=3&v=4")
        do{_ = try await SearchPlan.prepare(source:src,keyword:"x",page:4,permission:permission(src));XCTFail("script grant required")}catch{}
    }
    func testAnalyzeUrlRegexAndNestedTemplate()async throws{
        let src=try source(search:#"/search?r={{/[}]/.test('}')?1:0}}&v={{`a${`b${page}`}`}}"#)
        let plan=try await SearchPlan.prepare(source:src,keyword:"x",page:3,permission:permission(src).grantingScript(true))
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/search?r=1&v=ab3")
        let mixed=try source(search:#"/search<js>var s='</js>';result+'?p='+page</js>"#)
        let mixedPlan=try await SearchPlan.prepare(source:mixed,keyword:"x",page:2,permission:permission(mixed).grantingScript(true))
        XCTAssertEqual(mixedPlan.request.url.absoluteString,"https://books.example.test/search?p=2")
    }
    func testInlineAnalyzeUrlPostOptions()async throws{
        let src=try source(search:#"/search,{"method":"POST","headers":{"Accept":"application/json"},"body":{"count":"{{page*2}}","q":"{{key}}"}}"#)
        let base=try permission(src)
        let grant=SearchPermission(sourceID:src.id,origin:base.origin,allowPOST:true,allowScript:true)
        let plan=try await SearchPlan.prepare(source:src,keyword:"甲 &",page:2,permission:grant)
        XCTAssertEqual(plan.request.method,.post)
        XCTAssertEqual(plan.request.headers["Accept"],"application/json")
        let body=try JSONDecoder().decode([String:String].self,from:XCTUnwrap(plan.request.body))
        XCTAssertEqual(body,["count":"4","q":"甲 &"])
    }
    func testAnalyzeUrlMixedSegmentsAndOptionJS()async throws{
        let src=try source(search:#"/search<js>result+'?p='+page</js>@result,{"js":"result+'&q='+encodeURIComponent(key)"}"#)
        let grant=try permission(src).grantingScript(true)
        let plan=try await SearchPlan.prepare(source:src,keyword:"甲 &",page:2,permission:grant)
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/search?p=2&q=%E7%94%B2%20%26")
    }
    func testAnalyzeUrlOptionScriptMustRespectOrigin()async throws{
        let src=try source(search:#"/search,{"js":"'https://other.test/'"}"#)
        do{_=try await SearchPlan.prepare(source:src,keyword:"x",permission:permission(src).grantingScript(true));XCTFail("cross origin option")}catch SearchFailure.permission{}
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
    func testDynamicDiscoveryNetworkGrant()async throws{
        let src=try XCTUnwrap(SourceCodec.decode(Data(#"{"bookSourceUrl":"https://books.example.test","exploreUrl":"@js:JSON.parse(java.ajax('/categories'))","ruleExplore":{"bookList":"$.books[*]","name":"$.name","bookUrl":"$.url"}}"#.utf8)).first)
        let grant=try permission(src)
        let fixture=OrderedLibraryFixture(pages:["/categories":#"[{"title":"网络分类","url":"/list"},{"title":"越域","url":"https://other.test/"}]"#])
        do{_ = try await ExploreCategory.prepare(src,permission:grant,allowScript:true,transport:fixture);XCTFail("network must be granted")}catch{}
        let before=await fixture.paths();XCTAssertTrue(before.isEmpty)
        let approved=SearchPermission(sourceID:src.id,origin:grant.origin,allowScript:true,allowScriptNetwork:true)
        let categories=try await ExploreCategory.prepare(src,permission:approved,allowScript:true,transport:fixture)
        XCTAssertEqual(categories.map(\.title),["网络分类"])
        let visits=await fixture.paths();XCTAssertEqual(visits,["/categories"])
        let conflict=SearchPermission(sourceID:src.id,origin:grant.origin,allowScript:true,allowLogin:true,allowScriptNetwork:true)
        do{_ = try await ExploreCategory.prepare(src,permission:conflict,allowScript:true,transport:fixture);XCTFail("no credential mixing")}catch{}
    }
    func testDiscoveryUsesExistingScriptGrantAndTrimmedJSON()async throws{
        let src=try XCTUnwrap(SourceCodec.decode(Data(#"{"bookSourceUrl":"https://books.example.test","exploreUrl":"@js:'  [{\"title\":\"推荐\",\"url\":\"/list\"}]  '","ruleExplore":{"bookList":"$.books[*]","name":"$.name","bookUrl":"$.url"}}"#.utf8)).first)
        let grant=try permission(src).grantingScript(true)
        let items=try await ExploreCategory.prepare(src,permission:grant)
        XCTAssertEqual(items.map(\.title),["推荐"])
    }
    func testBookDetailInitializationNode()async throws{
        let src=try XCTUnwrap(SourceCodec.decode(Data(#"{"bookSourceUrl":"https://books.example.test","ruleBookInfo":{"init":"$.detail","name":"$.title","tocUrl":"$.toc"},"ruleToc":{"chapterList":"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url"}}"#.utf8)).first)
        let record=LibraryRecord(fields:["bookUrl":.string("https://books.example.test/book"),"origin":.string(src.url),"name":.string("旧名")])
        let plan=try BookDetailPlan(source:src,book:record,permission:permission(src))
        let response=SourceResponse(data:Data(#"{"title":"错误","detail":{"title":"新名","toc":"/toc"}}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try plan.parseInfo(response).title,"新名")
        let online=try await plan.parseInfoOnline(response)
        XCTAssertEqual(online.title,"新名")
        XCTAssertEqual(online.tocURL,"https://books.example.test/toc")
    }
    func testOriginalSelectorAtJSSuffix()async throws{
        let src=try source(),denied=try permission(src),grant=denied.grantingScript(true)
        let rule="$.name@js:result.toUpperCase()"
        XCTAssertThrowsError(try OnlineRuleSession.validate(rule,list:false,permission:denied))
        XCTAssertThrowsError(try OnlineRuleSession.validate("$.name@js:",list:false,permission:grant))
        let session=OnlineRuleSession(source:src,permission:grant)
        let values=try await session.strings(rule,in:#"{"name":"abc"}"#)
        XCTAssertEqual(values,["ABC"])
        let mixed=try await session.strings("$.name<js>result+'!'</js>@js:result.toUpperCase()",in:#"{"name":"abc"}"#)
        XCTAssertEqual(mixed,["ABC!"])
    }
    func testSelectorThenScriptPipeline()async throws{
        let src=try source()
        let denied=try permission(src)
        let rule="$.name<js>result.toUpperCase()</js>"
        XCTAssertThrowsError(try OnlineRuleSession.validate(rule,list:false,permission:denied))
        let session=OnlineRuleSession(source:src,permission:denied.grantingScript(true))
        let values=try await session.strings(rule,in:#"{"name":"abc"}"#)
        XCTAssertEqual(values,["ABC"])
        let nodes=try await session.elements("$.books[*]<js>result.reverse()</js>",in:#"{"books":[{"name":"a"},{"name":"b"}]}"#)
        XCTAssertEqual(nodes.count,2)
        XCTAssertTrue(nodes.first?.contains("b")==true)
    }
    func testMultiStageRulePreflightAndEvaluation()async throws{
        let src=try source(),grant=try permission(src).grantingScript(true)
        let session=OnlineRuleSession(source:src,permission:grant)
        let result=try await session.strings("$.name<js>JSON.stringify({next:result.toUpperCase()})</js>$.next<js>result+'!'</js>",in:#"{"name":"abc"}"#)
        XCTAssertEqual(result,["ABC!"])
        XCTAssertThrowsError(try OnlineRuleSession.validate("<js>result</js>$.name<js>result",list:false,permission:grant))
        XCTAssertThrowsError(try OnlineRuleSession.validate("<js>result</js>$.name",list:false,permission:permission(src)))
    }
    func testResponseScopedSharedFields()async throws{
        let src=try source(),grant=try permission(src).grantingScript(true)
        let session=OnlineRuleSession(source:src,permission:grant)
        let a=try await session.strings("@js:globalThis.counter=1;result",in:"first")
        XCTAssertEqual(a,["first"])
        let b=try await session.strings("@js:++counter + ':' + result",in:"second")
        XCTAssertEqual(b,["2:second"])
        let other=OnlineRuleSession(source:src,permission:grant)
        let isolated=try await other.strings("@js:typeof counter",in:"")
        XCTAssertEqual(isolated,["undefined"])
    }
    func testDynamicHeaderExplicitPureEvaluation()async throws{
        let original=try source()
        var fields=original.fields
        fields["header"] = .string(#"@js:JSON.stringify({'User-Agent':'ReaderFixture','Referer':baseUrl+'/','Accept':'text/plain'})"#)
        let src=SourceDocument(kind:.book,fields:fields),grant=try permission(src)
        let url=URL(string:"https://books.example.test/book")!
        let request=SourceRequest(url:url,headers:["accept":"application/json"])
        XCTAssertThrowsError(try StaticPageRequest.validate(request,source:src,permission:grant))
        let prepared=try await StaticPageRequest.prepare(request,source:src,permission:grant.grantingScript(true))
        XCTAssertEqual(prepared.headers["User-Agent"],"ReaderFixture")
        XCTAssertEqual(prepared.headers["accept"],"application/json")
        XCTAssertNil(prepared.headers["Accept"])
        fields["header"] = .string("@js:({Authorization:'secret'})")
        let forbidden=SourceDocument(kind:.book,fields:fields)
        do{_ = try await StaticPageRequest.prepare(request,source:forbidden,permission:grant.grantingScript(true));XCTFail("sensitive header")}catch{}
    }
    func testHeadRequiresScriptNetworkGrant()throws{
        let src=try source(),denied=try permission(src)
        let request=SourceRequest(url:URL(string:"https://books.example.test/book")!,method:.head)
        XCTAssertThrowsError(try StaticPageRequest.validate(request,source:src,permission:denied))
        let granted=SearchPermission(sourceID:src.id,origin:denied.origin,allowScript:true,allowScriptNetwork:true)
        XCTAssertEqual(try StaticPageRequest.validate(request,source:src,permission:granted).method,.head)
        XCTAssertThrowsError(try StaticPageRequest.validate(SourceRequest(url:URL(string:"https://other.test/book")!,method:.head),source:src,permission:granted))
    }
    func testInlineLibraryAndPermission()async throws{
        let raw=#"{"bookSourceUrl":"https://books.example.test","jsLib":"function decorate(x){return x+'!';}","searchUrl":"@js:'/search?q='+encodeURIComponent(decorate(key))","ruleSearch":{"bookList":"$.books[*]","name":"@js:decorate(JSON.parse(result).name)","bookUrl":"$.url"}}"#
        let source=try XCTUnwrap(SourceCodec.decode(Data(raw.utf8)).first)
        let grant=try permission(source)
        XCTAssertFalse(grant.allowLogin)
        let logged=SearchPermission(sourceID:source.id,origin:grant.origin,allowLogin:true)
        XCTAssertTrue(logged.grantingScript(true).allowLogin)
        do{_ = try await SearchPlan.prepare(source:source,keyword:"x",permission:grant);XCTFail("no script grant")}catch{}
        let plan=try await SearchPlan.prepare(source:source,keyword:"x",permission:grant,allowScript:true)
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/search?q=x!")
        let response=SourceResponse(data:Data(#"{"books":[{"name":"书","url":"/book"}]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        let hits=try await plan.parseOnline(response)
        XCTAssertEqual(hits.map(\.name),["书!"])
        for value in [#"{"helper":"https://other.test/library.js"}"#,"https://other.test/library.js"]{
            var fields=source.fields;fields["jsLib"] = .string(value)
            let other=SourceDocument(kind:source.kind,fields:fields)
            XCTAssertThrowsError(try InlineSourceLibrary.resolve(other))
        }
        var fields=source.fields;fields["mainJs"] = .string("function search(key,page){return []}")
        XCTAssertThrowsError(try InlineSourceLibrary.resolve(SourceDocument(kind:source.kind,fields:fields)))
    }
    func testAuthenticatedTransportRequiresRegistry()async throws{
        let source=try self.source()
        let grant=try permission(source)
        let transport=AnonymousSearchTransport()
        let lease=try transport.authorize(sourceID:source.id,origin:grant.origin,allowLogin:true)
        let plan=try SearchPlan(source:source,keyword:"x",permission:SearchPermission(sourceID:source.id,origin:grant.origin,allowLogin:true,authorization:lease))
        do{_ = try await transport.fetch(plan);XCTFail("missing registry must not send request")}
        catch let failure as SearchFailure{XCTAssertEqual(failure.errorDescription,SearchFailure.permission.errorDescription)}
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
    func testPaginationRequestContextAndScriptGrant()async throws{
        let src=try source(),base=try permission(src),url=URL(string:"https://books.example.test/toc")!
        let raw="/toc?p={{page}}"
        let simple=try await RuleRequestAddress.preparePagination(raw,base:url,source:src,permission:base,page:2)
        XCTAssertEqual(simple.url.absoluteString,"https://books.example.test/toc?p=2")
        let dynamic=#"/toc?p={{page+1}},{"js":"result+'&v=ok'"}"#
        let grant=base.grantingScript(true)
        do{_=try await RuleRequestAddress.preparePagination(dynamic,base:url,source:src,permission:grant,page:2);XCTFail("untrusted response must not execute code")}catch SearchFailure.permission{}
        let trusted=try source(search:dynamic)
        let trustedGrant=try permission(trusted).grantingScript(true)
        let plan=try await SearchPlan.prepare(source:trusted,keyword:"x",page:2,permission:trustedGrant)
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/toc?p=3&v=ok")
    }
    func testNestedStaticPOSTAddressReplay()throws{
        let src=try source(),base=try permission(src),url=URL(string:"https://books.example.test/toc")!
        let grant=SearchPermission(sourceID:src.id,origin:base.origin,allowPOST:true)
        let raw=#"/toc,{"method":"POST","body":{"filter":{"page":2}}}"#
        let address=try RuleRequestAddress.resolve(raw,base:url,source:src,permission:grant)
        let request=try RuleRequestAddress.request(url:address.url,rule:address.rule,source:src,permission:grant)
        XCTAssertEqual(request.method,.post)
        XCTAssertEqual(request.body,Data(#"{"filter":{"page":2}}"#.utf8))
    }
    func testTOCPageContextReachesNextLink()async throws{
        let src=try source()
        var fields=src.fields
        guard case .object(var rules)=fields["ruleToc"] else{return XCTFail("missing fixture rules")}
        rules["nextTocUrl"] = .string("@js:page===1?'/toc2?p={{page}}':null")
        fields["ruleToc"] = .object(rules)
        let dynamic=SourceDocument(kind:.book,fields:fields),grant=try permission(dynamic).grantingScript(true)
        let search=try SearchPlan(source:dynamic,keyword:"x",permission:grant)
        let hit=try XCTUnwrap(search.parse(SourceResponse(data:Data(#"{"books":[{"name":"书","url":"/book"}]}"#.utf8),url:search.request.url,status:200,contentType:"application/json",charset:nil)).first)
        let fixture=TOCFixture(pages:["/book":#"{"name":"书","toc":"/toc"}"#,"/toc":#"{"chapters":[{"name":"一","url":"/1"}]}"#,"/toc2":#"{"chapters":[{"name":"二","url":"/2"}]}"#])
        let detail=try await BookDetailPlan(source:dynamic,hit:hit,permission:grant).load(using:fixture)
        XCTAssertEqual(detail.chapters.map(\.title),["一","二"])
    }
    func testDetailScriptReceivesBookIdentity()async throws{
        let src=try source()
        var fields=src.fields
        guard case .object(var rules)=fields["ruleBookInfo"] else{return XCTFail("missing fixture")}
        rules["name"] = .string("@js:java.put('detail','value');book.bookUrl+'|'+java.get('detail')")
        fields["ruleBookInfo"] = .object(rules)
        let source=SourceDocument(kind:.book,fields:fields),grant=try permission(source).grantingScript(true)
        let search=try SearchPlan(source:source,keyword:"x",permission:grant)
        let hit=try XCTUnwrap(search.parse(SourceResponse(data:Data(#"{"books":[{"name":"书","url":"/book"}]}"#.utf8),url:search.request.url,status:200,contentType:"application/json",charset:nil)).first)
        let detail=try BookDetailPlan(source:source,hit:hit,permission:grant)
        let book=try await detail.parseInfoOnline(SourceResponse(data:Data(#"{"toc":"/toc"}"#.utf8),url:hit.bookURL,status:200,contentType:"application/json",charset:nil))
        XCTAssertEqual(book.title,"https://books.example.test/book|value")
    }
    func testOptionalBookInfoRuleUsesSearchAndTOCResponse()async throws{
        let initial=try source()
        var fields=initial.fields;fields.removeValue(forKey:"ruleBookInfo")
        let plan=try detail(SourceDocument(kind:.book,fields:fields))
        let fixture=TOCFixture(pages:["/book":#"{"chapters":[{"name":"一","url":"/1"}]}"#])
        let result=try await plan.load(using:fixture)
        XCTAssertEqual(result.book.title,"书")
        XCTAssertEqual(result.chapters.map(\.title),["一"])
    }
    func testSameResponsePOSTTOCReusesRequestAndPreservesOptions()async throws{
        let initial=try source()
        var fields=initial.fields
        fields["ruleBookInfo"] = .object(["name":.string("$.name")])
        let src=SourceDocument(kind:.book,fields:fields)
        let base=try permission(src),grant=SearchPermission(sourceID:src.id,origin:base.origin,allowPOST:true)
        let search=try SearchPlan(source:src,keyword:"书",permission:grant)
        let raw=#"{"books":[{"name":"书","url":"/book,{\"method\":\"POST\",\"body\":\"id=1\"}"}]}"#
        let hit=try XCTUnwrap(search.parse(SourceResponse(data:Data(raw.utf8),url:search.request.url,status:200,contentType:"application/json",charset:nil)).first)
        let plan=try BookDetailPlan(source:src,hit:hit,permission:grant)
        let fixture=OrderedLibraryFixture(pages:["/book":#"{"name":"书","chapters":[{"name":"一","url":"/1"}]}"#])
        let result=try await plan.load(using:fixture)
        let visits=await fixture.paths()
        XCTAssertEqual(visits,["/book"])
        XCTAssertEqual(result.chapters.count,1)
        XCTAssertEqual(try plan.tocRequest(result.book).body,Data("id=1".utf8))
        XCTAssertEqual(try plan.tocRequest(result.book).method,.post)
    }
    func testRefreshOnlyScriptAndOriginChecks() async throws {
        let original = try source()
        func edited(_ js:String) throws -> SourceDocument {
            var fields = original.fields
            guard case .object(var rules) = fields["ruleToc"] else { throw SearchFailure.invalidResponse }
            rules["preUpdateJs"] = .string(js)
            fields["ruleToc"] = .object(rules)
            return SourceDocument(kind:.book,fields:fields)
        }
        let src = try edited("book.tocUrl = '/updated'")
        let fixture = TOCFixture(pages:[
            "/book":#"{"name":"书","toc":"/toc"}"#,
            "/toc":#"{"chapters":[{"name":"一","url":"/1"}]}"#,
            "/updated":#"{"chapters":[{"name":"二","url":"/2"}]}"#
        ])
        let initial = try await detail(src).load(using:fixture)
        XCTAssertEqual(initial.chapters.map(\.title),["一"])
        let grant = try permission(src)
        do {
            _ = try await BookDetailPlan(source:src,book:initial.book,permission:grant).load(using:fixture)
            XCTFail("refresh requires script permission")
        } catch SearchFailure.permission {}
        let allowed = grant.grantingScript(true)
        let refreshed = try await BookDetailPlan(source:src,book:initial.book,permission:allowed).load(using:fixture)
        XCTAssertEqual(refreshed.chapters.map(\.title),["二"])
        do {
            let other = try edited("book.tocUrl = 'https://elsewhere.example.test/toc'")
            _ = try await BookDetailPlan(source:other,book:initial.book,permission:allowed).load(using:fixture)
            XCTFail("cross-origin TOC")
        } catch SearchFailure.permission {}
    }

    func testNinthDirectoryPageAndTotalLimit() async throws {
        let plan = try detail(source())
        var pages = ["/book":#"{"name":"书","toc":"/p1"}"#]
        for i in 1...33 {
            let next = i == 9 ? "" : "/p\(i+1)"
            pages["/p\(i)"] = #"{"chapters":[{"name":"章\#(i)","url":"/c\#(i)"}],"next":"\#(next)"}"#
        }
        let result = try await plan.load(using:TOCFixture(pages:pages))
        XCTAssertEqual(result.chapters.count,9)
        pages["/p9"] = #"{"chapters":[{"name":"章9","url":"/c9"}],"next":"/p10"}"#
        do {
            _ = try await plan.load(using:TOCFixture(pages:pages))
            XCTFail("unbounded directory")
        } catch SearchFailure.limit {}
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
    func testOriginalTOCFormatAfterPageMerge()async throws{
        let original=try source()
        var fields=original.fields
        fields["ruleToc"] = .object(["chapterList":.string("$.chapters[*]"),"chapterName":.string("$.name"),"chapterUrl":.string("$.url"),"nextTocUrl":.string("$.next"),"formatJs":.string("gInt++; index + ':' + gInt + ':' + title")])
        let src=SourceDocument(kind:.book,fields:fields)
        let grant=try permission(src)
        let search=try SearchPlan(source:src,keyword:"书",permission:grant)
        let response=SourceResponse(data:Data(#"{"books":[{"name":"书","url":"/book"}]}"#.utf8),url:search.request.url,status:200,contentType:"application/json",charset:nil)
        let hit=try XCTUnwrap(search.parse(response).first)
        XCTAssertThrowsError(try BookDetailPlan(source:src,hit:hit,permission:grant))
        let plan=try BookDetailPlan(source:src,hit:hit,permission:grant.grantingScript(true))
        let fixture=TOCFixture(pages:["/book":#"{"name":"书","toc":"/toc"}"#,"/toc":#"{"chapters":[{"name":"一","url":"/1"}],"next":"/toc2"}"#,"/toc2":#"{"chapters":[{"name":"一","url":"/1"},{"name":"二","url":"/2"}]}"#])
        let result=try await plan.load(using:fixture)
        XCTAssertEqual(result.chapters.map(\.title),["1:1:一","2:2:二"])
        XCTAssertEqual(result.chapters.map(\.index),[0,1])
        XCTAssertEqual(result.chapters.map(\.requestURL),["https://books.example.test/1","https://books.example.test/2"])
    }
    func testLinklessVolumePreservesOriginalHeading()async throws{
        let original=try source()
        var fields=original.fields
        fields["ruleToc"] = .object(["chapterList":.string("$.chapters[*]"),"chapterName":.string("$.name"),"chapterUrl":.string("$.url"),"isVolume":.string("$.volume"),"updateTime":.string("$.tag")])
        let plan=try detail(SourceDocument(kind:.book,fields:fields))
        let fixture=TOCFixture(pages:["/book":#"{"name":"书","toc":"/toc"}"#,"/toc":#"{"chapters":[{"name":"第一卷","volume":true,"tag":"卷简介"},{"name":"第一章","url":"/1"}]}"#])
        let result=try await plan.load(using:fixture)
        XCTAssertEqual(result.chapters.map(\.title),["第一卷","第一章"])
        XCTAssertEqual(result.chapters.first?.requestURL,"第一卷0")
        XCTAssertEqual(result.chapters.first?.volumeHeadingText,"卷简介")
        XCTAssertEqual(result.chapters.last?.index,1)
        XCTAssertFalse(result.chapters.last?.isLocalVolumeHeading ?? true)
        let response=try await fixture.fetchPage(plan.tocRequest(result.book),source:plan.source,permission:plan.permission)
        XCTAssertEqual(try plan.parseTOC(response,book:result.book),result.chapters)
    }
    func testTOCCycleAndCrossOrigin()async throws{
        let plan=try detail(source())
        for next in ["/toc","https://other.test/toc"]{
            let fixture=TOCFixture(pages:["/book":#"{"name":"书","toc":"/toc"}"#,"/toc":"{\"chapters\":[{\"name\":\"一\",\"url\":\"/1\"}],\"next\":\"\(next)\"}"])
            do{_ = try await plan.load(using:fixture);XCTFail("unsafe next page")}catch{}
        }
    }
}
