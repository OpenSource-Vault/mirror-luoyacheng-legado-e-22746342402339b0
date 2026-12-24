import XCTest
import Foundation
import ContentCore
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore

private actor PagingFixture:BookPageTransport {
    let loop:Bool
    let redirect:Bool
    private var paths:[String]=[]
    init(loop:Bool=false,redirect:Bool=false){self.loop=loop;self.redirect=redirect}
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        paths.append(request.url.path)
        let body=request.url.path=="/one" ? #"{"body":"第一段","next":"/two"}"# : (loop ? #"{"body":"第二段","next":"/one"}"# : #"{"body":"第二段","next":"/chapter2"}"#)
        return SourceResponse(data:Data(body.utf8),url:redirect && request.url.path=="/two" ? URL(string:"https://example.test/chapter2")! : request.url,status:200,contentType:"application/json",charset:nil)
    }
    func requests()->[String]{paths}
}
final class CleanupPagingReviewTests:XCTestCase {
    private func setup()throws->(SourceDocument,LibraryRecord,[ChapterRecord],SearchPermission){
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","ruleContent":{"content":"$.body","nextContentUrl":"$.next"},"ruleReview":{"reviewUrl":"/reviews?chapter={{chapterUrl}}","contentRule":"$.items[*].text"}}"#.utf8))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url)])
        let chapters=["one","chapter2"].enumerated().map{index,name in ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/"+name),"index":.integer(Int64(index)),"title":.string(name)])}
        let permission=SearchPermission(sourceID:source.id,origin:try XCTUnwrap(HTTPSOrigin(try XCTUnwrap(URL(string:source.url)))))
        return (source,book,chapters,permission)
    }
    func testLiteralCleanupAndScope()throws{
        var prefs=CleanupPreferences()
        var rule=LiteralReplacement(name:"remove",pattern:"广告")
        rule.scope="书"
        prefs.rules=[rule]
        let original=ChapterContent(title:"广告标题",text:"正文广告。")
        XCTAssertEqual(try TextCleanup.apply(original,preferences:prefs,bookTitle:"书",sourceName:"源").text,"正文。")
        XCTAssertEqual(try TextCleanup.apply(original,preferences:prefs,bookTitle:"别的书",sourceName:"源"),original)
        XCTAssertEqual(original.text,"正文广告。")
        prefs.rules=[LiteralReplacement(name:"empty",pattern:original.text)]
        XCTAssertThrowsError(try TextCleanup.apply(original,preferences:prefs,bookTitle:"书",sourceName:"源"))
    }
    func testImportAndConversion()throws{
        XCTAssertThrowsError(try CleanupPreferences.importLiteral(#"{"pattern":"a","isRegex":true}"#))
        let rules=try CleanupPreferences.importLiteral(#"{"pattern":"廣告","isRegex":false,"replacement":""}"#)
        var prefs=CleanupPreferences();prefs.rules=rules;prefs.conversion = .simplified
        XCTAssertEqual(try TextCleanup.apply(ChapterContent(title:"書",text:"閱讀廣告"),preferences:prefs,bookTitle:"",sourceName:"").text,"阅读")
    }
    func testImportedScopeExclusionAndOrder()throws{
        var prefs=CleanupPreferences()
        prefs.rules=try CleanupPreferences.importCompatible(#"[{"pattern":"B","replacement":"C","isRegex":false,"scope":"甲书,https://example.test","order":2},{"pattern":"A","replacement":"B","isRegex":false,"scope":"甲书,https://example.test","excludeScope":"乙书","order":1}]"#)
        let original=ChapterContent(title:"标题",text:"A")
        XCTAssertEqual(try TextCleanup.apply(original,preferences:prefs,bookTitle:"甲书",sourceName:"源",sourceURL:"https://example.test").text,"C")
        XCTAssertEqual(try TextCleanup.apply(original,preferences:prefs,bookTitle:"乙书",sourceName:"源",sourceURL:"https://example.test").text,"A")
        XCTAssertEqual(try TextCleanup.apply(original,preferences:prefs,bookTitle:"其他",sourceName:"源",sourceURL:"https://other.test").text,"A")
        XCTAssertThrowsError(try CleanupPreferences.importCompatible(#"{"pattern":"a","isRegex":false,"scopeSource":true}"#))
    }
    func testSubscriptionReplacementIdempotence()throws{
        let raw=#"{"name":"clean","pattern":"ad","replacement":"","isRegex":false}"#
        let a=try CleanupPreferences.importCompatible(raw),b=try CleanupPreferences.importCompatible(raw)
        XCTAssertNotEqual(a[0].id,b[0].id)
        XCTAssertEqual(try CleanupPreferences.appendingUnique(b,to:a),a)
    }
    func testBoundedRegexCleanup()throws{
        let rules=try CleanupPreferences.importCompatible(#"{"name":"id","pattern":"ID:([0-9]{1,3})","replacement":"[$1]","isRegex":true}"#)
        var prefs=CleanupPreferences();prefs.rules=rules
        let value=try TextCleanup.apply(ChapterContent(title:"标题",text:"ID:123 ID:5"),preferences:prefs,bookTitle:"",sourceName:"")
        XCTAssertEqual(value.text,"[123] [5]")
        XCTAssertThrowsError(try CleanupPreferences.importCompatible(#"{"pattern":"(a+)+","replacement":"","isRegex":true}"#))
        XCTAssertThrowsError(try CleanupPreferences.importCompatible(#"{"pattern":"a","replacement":"$2","isRegex":true}"#))
        let decoded=CleanupPreferences.decode(try JSONEncoder().encode(prefs))
        XCTAssertTrue(decoded.rules.first?.usesRegex==true)
    }
    func testOriginalReplacementMetadataRoundTrip()throws{
        let raw=#"[{"id":42,"name":"净化","group":"广告,测试","pattern":"ad","replacement":"","isRegex":false,"isEnabled":true,"timeoutMillisecond":500,"order":2}]"#
        let imported=try CleanupPreferences.importCompatible(raw)
        XCTAssertEqual(imported[0].originalID,42)
        XCTAssertEqual(imported[0].groups,["广告","测试"])
        XCTAssertEqual(imported[0].timeoutMillisecond,500)
        let data=try CleanupPreferences.exportOriginal(imported)
        let again=try CleanupPreferences.importCompatible(String(decoding:data,as:UTF8.self))
        XCTAssertEqual(again[0].originalID,42)
        XCTAssertEqual(again[0].group,imported[0].group)
        var changed=again[0];changed.enabled=false
        let merged=try CleanupPreferences.mergingOriginal([changed],into:imported)
        XCTAssertEqual(merged.count,1)
        XCTAssertEqual(merged[0].id,imported[0].id)
        XCTAssertFalse(merged[0].enabled)
    }
    func testGrowthLimit()throws{
        var prefs=CleanupPreferences();prefs.rules=[LiteralReplacement(name:"grow",pattern:"a",replacement:String(repeating:"b",count:4096))]
        XCTAssertThrowsError(try TextCleanup.apply(ChapterContent(title:"",text:String(repeating:"a",count:1000)),preferences:prefs,bookTitle:"",sourceName:""))
    }
    func testWholeContentReplacementAfterMergeAndSharedPagination()async throws{
        let (original,book,chapters,grant)=try setup()
        var fields=original.fields
        fields["ruleContent"] = .object([
            "content":.string("@js:globalThis.link=JSON.parse(result).next; JSON.parse(result).body"),
            "nextContentUrl":.string("@js:link"),
            "title":.string("@js:page===1 ? '标题' : '后页'"),
            "replaceRegex":.string("##段\\n\\n第##段连接第")
        ])
        let source=SourceDocument(kind:.book,fields:fields)
        let plan=try ChapterContentPlan(source:source,book:book,chapter:chapters[0],permission:grant.grantingScript(true),knownChapters:chapters)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let fixture=PagingFixture(),cache=ChapterCache(folder:folder)
        let value=try await ChapterLoader(transport:fixture,cache:cache).load(plan)
        XCTAssertEqual(value.title,"标题")
        XCTAssertEqual(value.text,"第一段连接第二段")
        let cached=try await cache.read(plan.cacheKey)
        XCTAssertEqual(cached,value)
        let paths=await fixture.requests();XCTAssertEqual(paths,["/one","/two"])
    }
    func testPagingStopsAtNextChapter()async throws{
        let (source,book,chapters,permission)=try setup()
        let plan=try ChapterContentPlan(source:source,book:book,chapter:chapters[0],permission:permission,knownChapters:chapters)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let fixture=PagingFixture(),cache=ChapterCache(folder:folder)
        let value=try await ChapterLoader(transport:fixture,cache:cache).load(plan)
        XCTAssertEqual(value.text,"第一段\n\n第二段")
        let paths=await fixture.requests();XCTAssertEqual(paths,["/one","/two"])
    }
    func testLoopDoesNotCachePartialContent()async throws{
        let (source,book,chapters,permission)=try setup()
        let plan=try ChapterContentPlan(source:source,book:book,chapter:chapters[0],permission:permission,knownChapters:chapters)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let cache=ChapterCache(folder:folder)
        do{_ = try await ChapterLoader(transport:PagingFixture(loop:true),cache:cache).load(plan);XCTFail("expected loop rejection")}catch{}
        let value=try await cache.read(plan.cacheKey);XCTAssertNil(value)
    }
    func testRedirectCannotEnterOtherChapter()async throws{
        let (source,book,chapters,permission)=try setup()
        let plan=try ChapterContentPlan(source:source,book:book,chapter:chapters[0],permission:permission,knownChapters:chapters)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let cache=ChapterCache(folder:folder)
        do{_ = try await ChapterLoader(transport:PagingFixture(redirect:true),cache:cache).load(plan);XCTFail("expected redirect rejection")}catch{}
        let value=try await cache.read(plan.cacheKey);XCTAssertNil(value)
        let response=SourceResponse(data:Data(#"{"body":"正文","next":"https://other.test/next"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertThrowsError(try plan.nextPage(response))
    }
    func testReviewParagraphMatchesOnlyUniqueWholeText(){
        let items=[ReviewParagraphSummary(index:12,count:5,text:"独立段落"),ReviewParagraphSummary(index:1,count:2,text:"重复"),ReviewParagraphSummary(index:2,count:1,text:"独立"),ReviewParagraphSummary(index:3,count:4)]
        let matches=ReviewParagraphMatcher.matches(items,in:"重复\n  独立段落\n重复")
        XCTAssertEqual(matches.map{ $0.summary.index },[12])
        XCTAssertEqual(matches.first?.range,NSRange(location:5,length:4))
        XCTAssertTrue(ReviewParagraphMatcher.matches([items[0],ReviewParagraphSummary(index:99,count:3,text:"独立段落")],in:"独立段落").isEmpty)
    }
    func testReviewAvailabilityRequiresRealEndpoints() throws {
        let (original,_,chapters,permission) = try setup()
        func available(_ rules:[String:JSONValue]) -> ReviewAvailability {
            var fields = original.fields
            fields["ruleReview"] = .object(rules)
            return ReviewAvailability(source:SourceDocument(kind:.book,fields:fields),chapter:chapters[0],permission:permission)
        }
        XCTAssertFalse(available([:]).available)
        XCTAssertTrue(ReviewAvailability(source:original,chapter:chapters[0],permission:permission).chapterComments)
        var rules:[String:JSONValue] = ["reviewSummaryUrl":.string("/summary?chapter={{chapterUrl}}"),
            "summaryListRule":.string("$.items[*]"),"summaryParagraphIndexRule":.string("$.index"),"summaryCountRule":.string("$.count")]
        XCTAssertTrue(available(rules).summaries)
        XCTAssertFalse(available(rules).chapterComments)
        XCTAssertFalse(available(rules).threads)
        rules["reviewUrl"] = .string("/reviews?chapter={{chapterUrl}}&p={{paragraphIndex}}")
        rules["contentRule"] = .string("$.items[*].text")
        XCTAssertTrue(available(rules).threads)
        rules["enabled"] = .bool(false)
        XCTAssertFalse(available(rules).available)
    }
    func testReviewSummaryStaticSubset()throws{
        let (original,_,chapters,permission)=try setup()
        var fields=original.fields
        fields["ruleReview"] = .object(["reviewSummaryUrl":.string("/summary?chapter={{chapterUrl}}"),"summaryListRule":.string("$.items[*]"),"summaryParagraphIndexRule":.string("$.index"),"summaryCountRule":.string("$.count")])
        let source=SourceDocument(kind:.book,fields:fields)
        let plan=try ChapterReviewSummaryPlan(source:source,chapter:chapters[0],permission:permission)
        let response=SourceResponse(data:Data(#"{"items":[{"index":3,"count":12},{"index":0,"count":2}]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        let result=try plan.parse(response)
        XCTAssertEqual(result.map(\.index),[0,3])
        XCTAssertEqual(result.map(\.count),[2,12])
        let invalid=SourceResponse(data:Data(#"{"items":[{"index":0,"count":-1}]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertThrowsError(try plan.parse(invalid))
    }
    func testReviewDetailAndReplies()throws{
        let (original,_,chapters,permission)=try setup()
        var fields=original.fields
        fields["ruleReview"] = .object(["reviewDetailUrl":.string("/detail?chapter={{chapterUrl}}&p={{paragraphIndex}}"),"detailListRule":.string("$.items[*]"),"detailIdRule":.string("$.id"),"detailContentRule":.string("$.body"),"replyListRule":.string("$.replies[*]"),"replyIdRule":.string("$.id"),"replyContentRule":.string("$.body")])
        let plan=try ReviewDetailPlan(source:SourceDocument(kind:.book,fields:fields),chapter:chapters[0],permission:permission,paragraphIndex:2)
        let response=SourceResponse(data:Data(#"{"items":[{"id":"1","body":"评论","replies":[{"id":"2","body":"回复"}]}]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        let values=try plan.parse(response)
        XCTAssertEqual(values.first?.content,"评论")
        XCTAssertEqual(values.first?.replies.first?.content,"回复")
    }
    func testReviewStaticSubset()throws{
        let (source,_,chapters,permission)=try setup()
        let plan=try ChapterReviewPlan(source:source,chapter:chapters[0],permission:permission)
        XCTAssertTrue(plan.request.url.absoluteString.contains("chapter=https%3A%2F%2F"))
        let response=SourceResponse(data:Data(#"{"items":[{"text":"评论甲"},{"text":"评论乙"}]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try plan.parse(response),["评论甲","评论乙"])
        XCTAssertThrowsError(try ChapterReviewPlan(source:source,chapter:chapters[0],permission:permission,paragraphIndex:0))
    }
}
