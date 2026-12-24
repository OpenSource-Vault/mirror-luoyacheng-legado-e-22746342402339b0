import XCTest
import Foundation
import RSSCore
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import StorageCore
private actor FeedPagingFixture:BookPageTransport{
    let pages:[String:String]
    var paths:[String]=[]
    init(_ pages:[String:String]){self.pages=pages}
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        paths.append(request.url.path)
        guard permission.allows(request),let body=pages[request.url.path] else{throw SearchFailure.invalidResponse}
        return SourceResponse(data:Data(body.utf8),url:request.url,status:200,contentType:"application/xml",charset:nil)
    }
    func visited()->[String]{paths}
}
private actor RevokingFeedFixture:BookPageTransport{
    let store:SourceAuthorizationStore
    var count=0
    init(_ store:SourceAuthorizationStore){self.store=store}
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        guard permission.authorization != nil,permission.allows(request) else{throw SearchFailure.permission}
        count+=1
        try store.revoke(sourceKey:source.id)
        return SourceResponse(data:Data("<feed><link rel='next' href='/two'/><entry><id>1</id><title>one</title></entry></feed>".utf8),url:request.url,status:200,contentType:"application/xml",charset:nil)
    }
    func visits()->Int{count}
}
final class FeedTests:XCTestCase{
    func testRevokedFeedResponseNeverReturnsArticlesOrNextPage()async throws{
        let source=try source(),store=SourceAuthorizationStore()
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!))
        let lease=try store.grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(60))
        let plan=try FeedPlan(source:source,authorization:lease),fixture=RevokingFeedFixture(store)
        do{_=try await plan.load(using:fixture);XCTFail("revoked response must be discarded")}catch SearchFailure.permission{}
        let count=await fixture.visits()
        XCTAssertEqual(count,1)
    }
    func testAuthorizedRSSCommitRejectsWrongIssuerAndRevokedLease()async throws{
        let src=try source(),folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let db=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        _=try db.merge([src])
        let repository=SourceRepository(store:db),issuer=SourceAuthorizationStore(),other=SourceAuthorizationStore()
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:src.url)!))
        let lease=try issuer.grant(sourceKey:src.id,origin:origin,expiresAt:Date().addingTimeInterval(60))
        let items=try parse(FeedPlan(source:src),"<rss><channel><item><guid>1</guid><title>原文</title><link>/one</link></item></channel></rss>")
        try await repository.mergeAuthorizedFeed(expected:src,incoming:items,lease:lease,issuer:issuer)
        do{try await repository.mergeAuthorizedFeed(expected:src,incoming:[],lease:lease,issuer:other);XCTFail("wrong issuer")}
        catch NetworkError.authorizationDenied{}
        try issuer.revoke(sourceKey:src.id)
        do{try await repository.mergeAuthorizedFeed(expected:src,incoming:[],lease:lease,issuer:issuer);XCTFail("revoked merge")}
        catch NetworkError.authorizationDenied{}
        catch SourceAuthorizationError.denied{}
        do{_=try await repository.saveAuthorizedFeedBody(expected:src,id:items[0].id,link:items[0].link,body:"不应保存",lease:lease,issuer:issuer);XCTFail("revoked body")}
        catch NetworkError.authorizationDenied{}
        catch SourceAuthorizationError.denied{}
        XCTAssertEqual(try db.feedArticles(),items)
        let fresh=try issuer.grant(sourceKey:src.id,origin:origin,expiresAt:Date().addingTimeInterval(60))
        let updated=try await repository.saveAuthorizedFeedBody(expected:src,id:items[0].id,link:items[0].link,body:"正文",lease:fresh,issuer:issuer)
        XCTAssertEqual(updated.displayBody,"正文")
    }
    private func source(_ raw:String = #"{"sourceUrl":"https://example.test/feed.xml","sourceName":"订阅"}"#)throws->SourceDocument{try SourceCodec.decode(Data(raw.utf8))[0]}
    private func parse(_ plan:FeedPlan,_ text:String)throws->[FeedArticle]{
        try plan.parse(SourceResponse(data:Data(text.utf8),url:plan.request.url,status:200,contentType:"application/xml",charset:nil))
    }
    func testRSSAndStableIdentity()throws{
        let plan=try FeedPlan(source:source())
        let raw="<rss version='2.0'><channel><item><guid>1</guid><title>标题</title><description><![CDATA[<p>正文</p><script>BAD</script>]]></description><link>/article</link></item></channel></rss>"
        let values=try parse(plan,raw)
        XCTAssertEqual(values.count,1);XCTAssertEqual(values[0].body,"正文")
        XCTAssertEqual(values[0].link,"https://example.test/article")
        XCTAssertEqual(try parse(plan,raw.replacingOccurrences(of:"标题",with:"新标题"))[0].id,values[0].id)
    }
    func testAtomAndExternalLinks()throws{
        let plan=try FeedPlan(source:source())
        let raw="<feed xmlns='http://www.w3.org/2005/Atom'><entry><id>abc</id><title>Atom</title><link rel='self' href='/api'/><link href='https://another.test/story'/><summary>摘要</summary><content type='xhtml'><div xmlns='http://www.w3.org/1999/xhtml'><p>正文</p><script>BAD</script></div></content></entry></feed>"
        let values=try parse(plan,raw)
        XCTAssertEqual(values.first?.body,"正文");XCTAssertEqual(values.first?.link,"https://another.test/story")
        XCTAssertNil(FeedArticle.externalURL("javascript:alert(1)"))
    }
    func testAtomInheritedBaseAndUnsafeEntryIsolation() throws {
        let plan = try FeedPlan(source:source())
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom" xml:base="/stories/">
          <entry xml:base="today/"><title>甲</title><link href="a"/><enclosure type="image/png" url="../a.png"/></entry>
          <entry xml:base="https://user:pass@example.test/"><title>乙</title><link href="b"/></entry>
          <entry><title>丙</title><link href="c"/></entry>
        </feed>
        """
        let values = try parse(plan,xml)
        XCTAssertEqual(values.map(\.link),["https://example.test/stories/today/a",nil,"https://example.test/stories/c"])
        XCTAssertEqual(values.first?.imageURL,"https://example.test/stories/a.png")
    }
    func testStaticAndRejection()throws{
        let plan=try FeedPlan(source:source(#"{"sourceUrl":"https://example.test/feed","ruleArticles":"$.items[*]","ruleTitle":"$.title","ruleLink":"$.link","ruleDescription":"$.body"}"#))
        XCTAssertEqual(try parse(plan,#"{"items":[{"title":"标题","link":"/one","body":"内容"}]}"#).first?.body,"内容")
        XCTAssertThrowsError(try FeedPlan(source:source(#"{"sourceUrl":"https://example.test/feed","ruleArticles":"@js:result"}"#)))
        let standard=try FeedPlan(source:source())
        XCTAssertThrowsError(try parse(standard,"<!DOCTYPE rss [<!ENTITY x 'x'>]><rss/>"))
        XCTAssertThrowsError(try parse(standard,"<html/>"))
        XCTAssertThrowsError(try parse(standard,"<rss/>"))
        XCTAssertTrue(try parse(standard,"<rss><channel/></rss>").isEmpty)
    }
    func testExplicitOfflineScriptFeed()async throws{
        let source=try source(#"{"sourceUrl":"https://example.test/feed","ruleArticles":"@js:JSON.parse(result).items","ruleTitle":"@js:JSON.parse(result).title","ruleDescription":"$.body"}"#)
        XCTAssertThrowsError(try FeedPlan(source:source))
        let plan=try FeedPlan(source:source,allowScript:true)
        let fixture=FeedPagingFixture(["/feed":#"{"items":[{"title":"动态","body":"正文"}]}"#])
        let items=try await plan.load(using:fixture)
        XCTAssertEqual(items.map(\.title),["动态"])
        XCTAssertEqual(items.first?.body,"正文")
        let paths=await fixture.visited();XCTAssertEqual(paths,["/feed"])
    }
    func testAtomPaginationAndOverlap()async throws{
        let plan=try FeedPlan(source:source())
        let fixture=FeedPagingFixture([
            "/feed.xml":"<feed><link rel='next' href='/second'/><entry><id>1</id><title>一</title></entry></feed>",
            "/second":"<feed><entry><id>1</id><title>重复</title></entry><entry><id>2</id><title>二</title></entry></feed>"
        ])
        let articles=try await plan.load(using:fixture)
        XCTAssertEqual(articles.map(\.title),["一","二"])
        let paths=await fixture.visited()
        XCTAssertEqual(paths,["/feed.xml","/second"])
    }
    func testCustomPaginationAndUnsafeNext()async throws{
        let plan=try FeedPlan(source:source(#"{"sourceUrl":"https://example.test/feed","ruleArticles":"$.items[*]","ruleTitle":"$.title","ruleNextPage":"$.next"}"#))
        let fixture=FeedPagingFixture(["/feed":#"{"items":[{"title":"一"}],"next":"/two"}"#,"/two":#"{"items":[{"title":"二"}]}"#])
        let articles=try await plan.load(using:fixture)
        XCTAssertEqual(articles.map(\.title),["一","二"])
        for next in ["/feed","https://other.test/two"]{
            let body=String(decoding:try JSONSerialization.data(withJSONObject:["items":[["title":"一"]],"next":next]),as:UTF8.self)
            let unsafe=FeedPagingFixture(["/feed":body])
            do{_ = try await plan.load(using:unsafe);XCTFail("unsafe pagination")}catch{}
            let paths=await unsafe.visited()
            XCTAssertEqual(paths,["/feed"])
        }
    }
    func testPaginationRequestOptionsAndNoScriptReplay()async throws{
        let plan=try FeedPlan(source:source(#"{"sourceUrl":"https://example.test/feed","ruleArticles":"$.items[*]","ruleTitle":"$.title","ruleNextPage":"$.next"}"#))
        let next = #"/two,{"method":"GET","retry":1}"#
        let body=String(decoding:try JSONSerialization.data(withJSONObject:["items":[["title":"一"]],"next":next]),as:UTF8.self)
        let fixture=FeedPagingFixture(["/feed":body,"/two":#"{"items":[{"title":"二"}]}"#])
        let result=try await plan.load(using:fixture)
        XCTAssertEqual(result.map(\.title),["一","二"])
        let script=String(decoding:try JSONSerialization.data(withJSONObject:["items":[["title":"一"]],"next":"/two,{{java.ajax('https://other.test')}}"]),as:UTF8.self)
        let unsafe=FeedPagingFixture(["/feed":script])
        do{_ = try await plan.load(using:unsafe);XCTFail("executed server-supplied script")}catch{}
        let visits=await unsafe.visited();XCTAssertEqual(visits,["/feed"])
    }
    func testPaginationPageBudget()async throws{
        let plan=try FeedPlan(source:source())
        let fixture=FeedPagingFixture(["/feed.xml":"<feed><link rel='next' href='/2'/></feed>","/2":"<feed><link rel='next' href='/3'/></feed>","/3":"<feed><link rel='next' href='/4'/></feed>","/4":"<feed><link rel='next' href='/5'/></feed>"])
        do{_ = try await plan.load(using:fixture);XCTFail("page budget")}catch SearchFailure.limit{}
        let paths=await fixture.visited()
        XCTAssertEqual(paths,["/feed.xml","/2","/3","/4"])
    }
    func testEditedSourceRejectsStaleRefresh()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let src=try source()
        _=try store.merge([src])
        let items=try parse(FeedPlan(source:src),"<rss><channel><item><title>文章</title></item></channel></rss>")
        try store.mergeFeed(expected:src,incoming:items)
        _=try store.patchSources(ids:[src.id],patch:SourceMetadataPatch(enabled:false))
        XCTAssertThrowsError(try store.mergeFeed(expected:src,incoming:[]))
        XCTAssertEqual(try store.feedArticles(),items)
    }
    func testOriginalCategoriesAndIndependentBody()async throws{
        let src=try source(#"{"sourceUrl":"https://example.test/feed","sortUrl":"甲::/a&&乙::/b","ruleArticles":"-$.items[*]","ruleTitle":"$.title","ruleLink":"$.link","ruleDescription":"$.summary","ruleContent":"@CSS:article@text","ruleImage":"$.image"}"#)
        let categories=try OriginalFeedCategory.categories(src)
        XCTAssertEqual(categories.map(\.title),["甲","乙"])
        let transport=FeedPagingFixture([
            "/a":#"{"items":[{"title":"共享","link":"/story","summary":"摘要","image":"/cover.jpg"},{"title":"独有甲","link":"/a1"}]}"#,
            "/b":#"{"items":[{"title":"共享","link":"/story","summary":"摘要"},{"title":"独有乙","link":"/b1"}]}"#,
            "/story":"<article>独立正文</article>"
        ])
        let planA=try FeedPlan(source:src,category:categories[0]),planB=try FeedPlan(source:src,category:categories[1])
        let a=try await planA.load(using:transport),b=try await planB.load(using:transport)
        XCTAssertEqual(a.map(\.title),["独有甲","共享"])
        let shared=try XCTUnwrap(a.first(where:{$0.title=="共享"}))
        XCTAssertEqual(shared.body,"摘要");XCTAssertEqual(shared.imageURL,"https://example.test/cover.jpg")
        let body=try await OriginalFeedContentPlan(source:src,article:shared).load(using:transport)
        XCTAssertEqual(body,"独立正文")
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        _=try store.merge([src])
        try store.mergeFeed(expected:src,incoming:a,categoryID:planA.categoryID)
        _=try store.saveFeedBody(expected:src,id:shared.id,link:shared.link,body:body)
        try store.mergeFeed(expected:src,incoming:b,categoryID:planB.categoryID)
        let saved=try store.feedArticles()
        XCTAssertEqual(saved.count,3)
        XCTAssertEqual(saved.filter{$0.belongs(to:planA.categoryID)}.count,2)
        XCTAssertEqual(saved.filter{$0.belongs(to:planB.categoryID)}.count,2)
        XCTAssertEqual(saved.first{$0.id==shared.id}?.displayBody,"独立正文")
        try store.mergeFeed(expected:src,incoming:[],categoryID:planA.categoryID)
        XCTAssertEqual(try store.feedArticles().count,2)
        XCTAssertEqual(try store.feedArticles().filter{$0.belongs(to:planA.categoryID)}.count,0)
        XCTAssertEqual(try store.feedArticles().filter{$0.belongs(to:planB.categoryID)}.count,2)
    }
    func testIndependentFavoriteGroupPersistsAcrossRefresh()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db")),src=try source()
        _=try store.merge([src])
        let items=try parse(FeedPlan(source:src),"<rss><channel><item><guid>1</guid><title>甲</title></item><item><guid>2</guid><title>乙</title></item></channel></rss>")
        try store.mergeFeed(expected:src,incoming:items)
        for item in items{try store.setFeedState(sourceID:src.id,id:item.id,read:nil,favorite:true)}
        try store.moveFeedFavorite(sourceID:src.id,id:items[0].id,group:"资料")
        try store.mergeFeed(expected:src,incoming:items)
        XCTAssertEqual(try store.feedArticles().first{$0.id==items[0].id}?.resolvedFavoriteGroup,"资料")
        try store.clearFeedFavoriteGroup("资料")
        XCTAssertEqual(try store.feedArticles().filter(\.favorite).map(\.id),[items[1].id])
    }
    func testPersistenceFavoritesAndSourceDeletion()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db"))
        let src=try source(),plan=try FeedPlan(source:src)
        _=try store.merge([src])
        let one=try parse(plan,"<rss><channel><item><guid>1</guid><title>第一篇</title></item></channel></rss>")
        try store.mergeFeed(expected:src,incoming:one)
        try store.setFeedState(sourceID:src.id,id:one[0].id,read:true,favorite:true)
        let changed=try parse(plan,"<rss><channel><item><guid>1</guid><title>新标题</title></item></channel></rss>")
        try store.mergeFeed(expected:src,incoming:changed)
        XCTAssertEqual(try store.feedArticles().first?.title,"新标题")
        XCTAssertEqual(try store.feedArticles().first?.isRead,true)
        try store.mergeFeed(expected:src,incoming:[])
        XCTAssertEqual(try store.feedArticles().first?.favorite,true)
        try store.clearFeed(sourceID:src.id)
        XCTAssertEqual(try store.feedArticles().count,1)
        _=try store.deleteSources(ids:[src.id])
        XCTAssertEqual(try store.feedArticles().count,1)
        XCTAssertEqual(try store.feedArticles().first?.favorite,true)
        XCTAssertThrowsError(try store.mergeFeed(expected:src,incoming:one))
        try store.moveFeedFavorite(sourceID:src.id,id:one[0].id,group:"资料")
        let backup=try store.exportBackup()
        let restored=SQLiteSourceStore(file:folder.appendingPathComponent("restored"))
        _=try restored.restoreBackup(backup,preview:restored.previewBackup(backup))
        XCTAssertEqual(try restored.feedArticles(),try store.feedArticles())
        XCTAssertTrue(try restored.load().isEmpty)
        _=try restored.merge([src])
        try restored.mergeFeed(expected:src,incoming:one)
        XCTAssertEqual(try restored.feedArticles().count,1)
        XCTAssertEqual(try restored.feedArticles().first?.resolvedFavoriteGroup,"资料")
        _=try restored.deleteSources(ids:[src.id])
        try restored.setFeedState(sourceID:src.id,id:one[0].id,read:nil,favorite:false)
        XCTAssertTrue(try restored.feedArticles().isEmpty)
    }
}
