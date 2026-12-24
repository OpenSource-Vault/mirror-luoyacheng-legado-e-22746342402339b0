import XCTest
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore
import ContentCore
private actor ContentFixture:BookPageTransport {
    var count=0
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        count+=1
        return SourceResponse(data:Data(#"{"body":"第一段\n第二段","title":"新标题"}"#.utf8),url:request.url,status:200,contentType:"application/json",charset:nil)
    }
    func requests()->Int{count}
}
private actor FailedPageFixture:BookPageTransport{
    private var paths:[String]=[]
    func requestedPaths()->[String]{paths}
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        paths.append(request.url.path)
        let body=request.url.path=="/chapter" ? #"{"body":"正常小说内容","next":"/page2"}"# : #"{"body":"403 Forbidden"}"#
        return SourceResponse(data:Data(body.utf8),url:request.url,status:200,contentType:"application/json",charset:nil)
    }
}
final class ContentTests:XCTestCase{
    private func plan(rule:[String:String]=["content":"$.body","title":"$.title"],chapterURL:String="https://example.test/chapter",paid:Bool=false,allowScript:Bool=false,allowLogin:Bool=false,includeKnownChapters:Bool=false)throws->ChapterContentPlan{
        let source=try SourceCodec.decode(JSONSerialization.data(withJSONObject:["bookSourceUrl":"https://example.test","ruleContent":rule]))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(chapterURL),"title":.string("旧标题"),"index":.integer(0),"isPay":.bool(paid)])
        return try ChapterContentPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:XCTUnwrap(HTTPSOrigin(XCTUnwrap(URL(string:source.url)))),allowScript:allowScript,allowLogin:allowLogin),knownChapters:includeKnownChapters ? [chapter]:nil)
    }
    func testLaterErrorPageCannotBecomeChapter()async throws{
        let request=try plan(rule:["content":"$.body","nextContentUrl":"$.next"],includeKnownChapters:true)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let fixture=FailedPageFixture(),cache=ChapterCache(folder:folder)
        do{
            _=try await ChapterLoader(transport:fixture,cache:cache).load(request,refresh:true)
            XCTFail("Later error page accepted")
        }catch SearchFailure.invalidResponse{}
        let paths=await fixture.requestedPaths()
        XCTAssertEqual(paths,["/chapter","/page2"],"Must reach the invalid second page")
        let cached=try await cache.read(request.cacheKey)
        XCTAssertNil(cached,"Rejected pages must not populate the chapter cache")
    }
    func testHighConfidenceBadChapterResponse()throws{
        XCTAssertThrowsError(try ChapterResponseQuality.validate("上一章\n目录\n下一章"))
        XCTAssertThrowsError(try ChapterResponseQuality.validate("403 Forbidden"))
        XCTAssertThrowsError(try ChapterResponseQuality.validate("请先登录"))
        XCTAssertNoThrow(try ChapterResponseQuality.validate("完。"))
        XCTAssertNoThrow(try ChapterResponseQuality.validate("上一章\n他终于回家了。\n下一章"))
        XCTAssertNoThrow(try ChapterResponseQuality.validate("The end."))
    }
    func testStoredChapterRequestRuleRevalidatesPostAndIdentity()throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body"}}"#.utf8))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!))
        let grant=SearchPermission(sourceID:source.id,origin:origin,allowPOST:true)
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/read"),"index":.integer(0),"readerChapterRequestRule":.string(#"https://example.test/read,{"method":"POST","body":"id=1"}"#)])
        let restored=try JSONDecoder().decode(ChapterRecord.self,from:JSONEncoder().encode(chapter))
        let plan=try ChapterContentPlan(source:source,book:book,chapter:restored,permission:grant)
        XCTAssertEqual(plan.request.method,.post)
        XCTAssertEqual(plan.request.body,Data("id=1".utf8))
        XCTAssertThrowsError(try ChapterContentPlan(source:source,book:book,chapter:restored,permission:SearchPermission(sourceID:source.id,origin:origin)))
    }
    func testRequestFingerprintSeparatesSameURLPostPages()throws{
        let url=URL(string:"https://example.test/read")!
        let one=SourceRequest(url:url,method:.post,body:Data("p=1".utf8))
        let two=SourceRequest(url:url,method:.post,body:Data("p=2".utf8))
        XCTAssertNotEqual(RuleRequestAddress.fingerprint(one),RuleRequestAddress.fingerprint(two))
        XCTAssertEqual(RuleRequestAddress.fingerprint(one),RuleRequestAddress.fingerprint(one,canonicalURL:URL(string:"https://example.test/read#top")!))
    }
    func testSameAddressPOSTChapterBoundary()async throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body","nextContentUrl":"$.next"}}"#.utf8))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let grant=SearchPermission(sourceID:source.id,origin:try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!)),allowPOST:true)
        func row(_ index:Int,_ body:String)->ChapterRecord{
            ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/read"),"title":.string("chapter"+String(index)),"index":.integer(Int64(index)),"readerChapterRequestRule":.string("https://example.test/read,{\"method\":\"POST\",\"body\":\""+body+"\"}")])
        }
        let chapters=try ChapterIdentity.normalize([row(0,"p=1"),row(1,"p=3")])
        let plan=try ChapterContentPlan(source:source,book:book,chapter:chapters[0],permission:grant,knownChapters:chapters)
        let directory = try ChapterContentPlan.Directory(source:source,book:book,permission:grant,chapters:chapters)
        let indexed = try ChapterContentPlan(directory:directory,chapter:chapters[0])
        XCTAssertEqual(plan.cacheKey,indexed.cacheKey)
        XCTAssertThrowsError(try ChapterContentPlan(directory:directory,chapter:row(0,"p=99")))
        let single = try ChapterContentPlan(source:source,book:book,chapter:chapters[0],permission:grant,knownChapters:[chapters[0]])
        XCTAssertNotEqual(single.cacheKey,indexed.cacheKey)
        func response(_ body:String)throws->SourceResponse{
            let link="https://example.test/read,{\"method\":\"POST\",\"body\":\""+body+"\"}"
            return SourceResponse(data:try JSONSerialization.data(withJSONObject:["body":"text","next":link]),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        }
        let page=try await plan.nextRequestOnline(response("p=2"))
        XCTAssertEqual(page?.body,Data("p=2".utf8))
        let nextChapter=try await plan.nextRequestOnline(response("p=3"))
        XCTAssertNil(nextChapter)
        let second = try ChapterContentPlan(directory:directory,chapter:chapters[1])
        let previousChapter = try await second.nextRequestOnline(response("p=1"))
        XCTAssertNil(previousChapter)
    }
    func testRevokedCacheCommitCannotWrite()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let cache=ChapterCache(folder:folder),store=SourceAuthorizationStore()
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:"https://example.test")!))
        let lease=try store.grant(sourceKey:"source",origin:origin,expiresAt:Date().addingTimeInterval(60))
        try store.revoke(sourceKey:"source")
        let key=String(repeating:"a",count:64)
        do{try await cache.writeAuthorized(ChapterContent(title:"title",text:"body"),key:key,lease:lease);XCTFail("revoked cache write")}
        catch SourceAuthorizationError.denied{}
        let cached=try await cache.read(key)
        XCTAssertNil(cached)
    }
    func testJSON()throws{
        let plan=try plan()
        let response=SourceResponse(data:Data(#"{"body":"第一段\n第二段","title":"新标题"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try plan.parse(response),ChapterContent(title:"新标题",text:"第一段\n\n第二段"))
    }
    func testHTMLInert()throws{
        let plan=try plan(rule:["content":"@CSS:div.content@html"])
        let response=SourceResponse(data:Data("<div class='content'><p>第一段</p><script>BAD</script><p>第二段<br>第三段</p></div>".utf8),url:plan.request.url,status:200,contentType:"text/html",charset:nil)
        let text=try plan.parse(response).text
        XCTAssertTrue(text.contains("第一段"));XCTAssertTrue(text.contains("第二段"));XCTAssertTrue(text.contains("第三段"));XCTAssertFalse(text.contains("BAD"));XCTAssertTrue(text.contains("\n\n"))
    }
    func testRejectUnsupported()throws{
        XCTAssertThrowsError(try plan(rule:["content":"@js:result"]))
        XCTAssertThrowsError(try plan(rule:["content":"$.body","nextContentUrl":"$.next"]))
        XCTAssertThrowsError(try plan(chapterURL:"https://other.test/chapter"))
        XCTAssertThrowsError(try plan(paid:true))
    }
    func testLocalChapterIdentityDoesNotChangeNetworkAddress()throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body"}}"#.utf8))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let origin=try XCTUnwrap(HTTPSOrigin(try XCTUnwrap(URL(string:source.url))))
        let grant=SearchPermission(sourceID:source.id,origin:origin)
        func chapter(_ character:String,_ index:Int)->ChapterRecord{
            ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/same"),"title":.string(character),"index":.integer(Int64(index)),"readerChapterKey":.string("reader-chapter://sha256/"+String(repeating:character,count:64))])
        }
        let a=try ChapterContentPlan(source:source,book:book,chapter:chapter("a",0),permission:grant)
        let b=try ChapterContentPlan(source:source,book:book,chapter:chapter("b",1),permission:grant)
        XCTAssertEqual(a.request.url,b.request.url)
        XCTAssertNotEqual(a.cacheKey,b.cacheKey)
    }
    func testAuthorizedWebDOMChapter()async throws{
        let rule=["content":"@CSS:div.content@text","webJs":"document.querySelector('.content').textContent='网页正文';"]
        XCTAssertThrowsError(try plan(rule:rule))
        XCTAssertThrowsError(try plan(rule:rule,allowScript:true,allowLogin:true))
        let plan=try plan(rule:rule,allowScript:true)
        let response=SourceResponse(data:Data("<html><body><div class='content'>旧正文</div></body></html>".utf8),url:plan.request.url,status:200,contentType:"text/html",charset:nil)
        let value=try await plan.parseOnline(response)
        XCTAssertEqual(value.text,"网页正文")
        XCTAssertThrowsError(try plan.parse(response))
    }
    func testSourceWholeContentReplacement()throws{
        let plan=try plan(rule:["content":"$.body","replaceRegex":"##段##节"])
        let response=SourceResponse(data:Data(#"{"body":"第一段\n第二段"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try plan.parse(response).text,"第一节\n\n第二节")
        XCTAssertThrowsError(try self.plan(rule:["content":"$.body","replaceRegex":"##(a+)+##x"]))
        XCTAssertThrowsError(try self.plan(rule:["content":"$.body","replaceRegex":"@js:result"]))
    }
    func testAuthorizedScriptContent()async throws{
        let rules=["content":"@js:JSON.parse(result).body","title":"@js:JSON.parse(result).title"]
        XCTAssertThrowsError(try plan(rule:rules))
        XCTAssertThrowsError(try plan(rule:rules,paid:true,allowScript:true))
        let plan=try plan(rule:rules,allowScript:true)
        let response=SourceResponse(data:Data(#"{"body":"第一段\n第二段","title":"新标题"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        let result=try await plan.parseOnline(response)
        XCTAssertEqual(result,ChapterContent(title:"新标题",text:"第一段\n\n第二段"))
    }
    func testAuthenticatedContentDoesNotUseAnonymousCache()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let cache=ChapterCache(folder:folder),fixture=ContentFixture()
        let anonymous=try plan(),logged=try plan(allowLogin:true)
        let loader=ChapterLoader(transport:fixture,cache:cache)
        try await cache.write(ChapterContent(title:"old",text:"anonymous"),key:anonymous.cacheKey)
        let hidden=try await loader.cached(logged);XCTAssertNil(hidden)
        let fresh=try await loader.load(logged)
        XCTAssertEqual(fresh.title,"新标题")
        let stored=try await cache.read(anonymous.cacheKey)
        XCTAssertEqual(stored?.text,"anonymous")
    }
    func testCacheReuseAndClear()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let cache=ChapterCache(folder:folder),fixture=ContentFixture(),plan=try plan()
        let loader=ChapterLoader(transport:fixture,cache:cache)
        let a=try await loader.load(plan),b=try await loader.load(plan)
        XCTAssertEqual(a,b)
        let requests=await fixture.requests();XCTAssertEqual(requests,1)
        let reopened=ChapterCache(folder:folder)
        let stored=try await reopened.read(plan.cacheKey);XCTAssertEqual(stored,a)
        let changed=try self.plan(rule:["content":"$.other"])
        let missing=try await cache.read(changed.cacheKey);XCTAssertNil(missing)
        try await cache.clear()
        let cleared=try await cache.read(plan.cacheKey);XCTAssertNil(cleared)
    }
    func testCacheEviction()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let cache=ChapterCache(folder:folder,maxEntries:1)
        let a=String(repeating:"a",count:64),b=String(repeating:"b",count:64)
        try await cache.write(ChapterContent(title:"a",text:"one"),key:a)
        try await Task.sleep(nanoseconds:20_000_000)
        try await cache.write(ChapterContent(title:"b",text:"two"),key:b)
        let removed=try await cache.read(a),kept=try await cache.read(b)
        XCTAssertNil(removed);XCTAssertNotNil(kept)
    }
}
