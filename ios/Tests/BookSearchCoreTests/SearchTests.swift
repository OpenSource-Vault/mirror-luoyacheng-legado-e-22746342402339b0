import XCTest
import Foundation
import SigmaCore
import SourceCore
import NetworkCore
@testable import BookSearchCore

private final class SearchLeaseClock:@unchecked Sendable{
    private let lock=NSLock()
    private var value=Date(timeIntervalSince1970:1000)
    func now()->Date{lock.lock();defer{lock.unlock()};return value}
    func advance(){lock.lock();value=value.addingTimeInterval(120);lock.unlock()}
}
private actor SearchFixture:BookSearchTransport {
    var count=0
    var active=0
    var peak=0
    func fetch(_ plan:SearchPlan) async throws->SourceResponse {
        count+=1;active+=1;peak=max(peak,active);defer{active-=1}
        try await Task.sleep(nanoseconds:20_000_000)
        if plan.source.name=="interrupted"{throw CancellationError()}
        if plan.source.name=="failure"{throw SearchFailure.invalidResponse}
        return SourceResponse(data:Data(#"{"books":[{"name":"示例","author":"作者","url":"/book/1"}]}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
    }
    func stats()->(Int,Int){(count,peak)}
}
private actor BufferedSearch:BookSearchTransport {
    private var pending:CheckedContinuation<Void,Never>?
    var started:Bool{pending != nil}
    func release(){pending?.resume();pending=nil}
    func fetch(_ plan:SearchPlan) async throws -> SourceResponse {
        let old=plan.request.url.query?.contains("q=old")==true
        if old {await withCheckedContinuation{pending=$0}}
        let json=try JSONSerialization.data(withJSONObject:["books":[["name":old ? "旧结果":"新结果","author":"作者","url":"/book"]]])
        return SourceResponse(data:json,url:plan.request.url,status:200,contentType:"application/json",charset:nil)
    }
}
private actor Collector {
    var items:[SearchOutcome]=[]
    func add(_ item:SearchOutcome){items.append(item)}
    func get()->[SearchOutcome]{items}
}
final class SearchTests:XCTestCase {
    func source(_ name:String="test",host:String="books.example.test",html:Bool=false,search:String="/search?q={{key}}&p={{page}}",list:String?=nil,enabled:Bool=true,header:Any?=nil)throws->SourceDocument {
        var fields:[String:Any]=["bookSourceUrl":"https://"+host,"bookSourceName":name,"enabled":enabled,"searchUrl":search,
            "ruleSearch":["bookList":list ?? (html ? "@CSS:div.item":"$.books[*]"),"name":html ? "@CSS:a@text":"$.name","author":html ? "@CSS:span@text":"$.author","bookUrl":html ? "@CSS:a@href":"$.url"]]
        if let header{fields["header"]=header}
        return try SourceCodec.decode(JSONSerialization.data(withJSONObject:fields))[0]
    }
    func permission(_ source:SourceDocument,post:Bool=false)throws->SearchPermission {
        SearchPermission(sourceID:source.id,origin:try XCTUnwrap(HTTPSOrigin(try XCTUnwrap(URL(string:source.url)))),allowPOST:post)
    }
    func testAutomaticEditionFallbackRespectsScopeAndRevocation()throws{
        let first=try source("first",host:"first.example.test")
        let second=try source("second",host:"second.example.test")
        let third=try source("third",host:"third.example.test")
        let issuer=SourceAuthorizationStore()
        func hit(_ source:SourceDocument,_ name:String="书") -> SearchHit{
            SearchHit(sourceID:source.id,sourceName:source.name,name:name,author:"作者",bookURL:URL(string:source.url+"/book")!,coverURL:nil,intro:"",kind:"",lastChapter:"",wordCount:"")
        }
        func grant(_ source:SourceDocument)throws->SearchPermission{
            let origin=try permission(source).origin
            let lease=try issuer.grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(60))
            return SearchPermission(sourceID:source.id,origin:origin,authorization:lease)
        }
        let group=SearchGroup(id:"test",editions:[hit(first),hit(second),hit(third)])
        let permissions=[first.id:try grant(first),second.id:try grant(second)]
        XCTAssertEqual(SearchGrouping.readableEditions(group,sources:[first,second,third],permissions:permissions,issuer:issuer).map(\.sourceID),[first.id,second.id])
        try issuer.revoke(sourceKey:first.id)
        XCTAssertEqual(SearchGrouping.readableEditions(group,sources:[first,second,third],permissions:permissions,issuer:issuer).map(\.sourceID),[second.id])
        let mismatch=SearchGroup(id:"mismatch",editions:[hit(first),hit(second,"别的书")])
        XCTAssertTrue(SearchGrouping.readableEditions(mismatch,sources:[first,second],permissions:permissions,issuer:issuer).isEmpty)
    }
    func testReaderPermissionReuseIsSourceBoundAndRevocable()throws{
        let item=try source()
        let other=try source("other",host:"other.example.test")
        let origin=try permission(item).origin
        let issuer=SourceAuthorizationStore()
        let lease=try issuer.grant(sourceKey:item.id,origin:origin,expiresAt:Date().addingTimeInterval(60),allowPOST:true)
        let shared=SearchPermission(sourceID:item.id,origin:origin,allowPOST:true,allowScript:true,authorization:lease)
        XCTAssertTrue(shared.isReusable(for:item,issuer:issuer))
        XCTAssertFalse(shared.isReusable(for:other,issuer:issuer))
        XCTAssertFalse(shared.isReusable(for:item,issuer:SourceAuthorizationStore()))
        try issuer.revoke(sourceKey:item.id)
        XCTAssertFalse(shared.isReusable(for:item,issuer:issuer))
    }
    func testAnonymousClientRetirementPreservesActiveRateWindow(){
        let rate=RatePolicy(rule:"3/1000")
        XCTAssertFalse(AnonymousSearchTransport.mayRetireAnonymousClient(active:1,elapsed:.seconds(10),rate:rate))
        XCTAssertFalse(AnonymousSearchTransport.mayRetireAnonymousClient(active:0,elapsed:.milliseconds(999),rate:rate))
        XCTAssertTrue(AnonymousSearchTransport.mayRetireAnonymousClient(active:0,elapsed:.seconds(1),rate:rate))
        XCTAssertTrue(AnonymousSearchTransport.mayRetireAnonymousClient(active:0,elapsed:.zero,rate:nil))
    }
    func testJSONAndURL()throws {
        let source=try source()
        let plan=try SearchPlan(source:source,keyword:"中 &",page:2,permission:permission(source))
        XCTAssertEqual(plan.request.url.absoluteString,"https://books.example.test/search?q=%E4%B8%AD%20%26&p=2")
        let body=#"{"books":[{"name":"A","author":"B","url":"/book/1"},{"name":"duplicate","url":"/book/1"},{"name":"bad","url":"https://other.test/"}]}"#
        let results=try plan.parse(SourceResponse(data:Data(body.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil))
        XCTAssertEqual(results.map(\.name),["A"]);XCTAssertEqual(results.first?.author,"B")
        XCTAssertEqual(results.first?.bookURL.absoluteString,"https://books.example.test/book/1")
    }
    func testDistinctPOSTSearchHitsAtSameEndpoint()async throws{
        let src=try source(),grant=try permission(src,post:true)
        let plan=try SearchPlan(source:src,keyword:"x",permission:grant)
        let links=["/book,{\"method\":\"POST\",\"body\":\"id=1\"}","/book,{\"body\":\"id=2\",\"method\":\"POST\"}","/book,{\"body\":\"id=1\",\"method\":\"POST\"}"]
        let data=try JSONSerialization.data(withJSONObject:["books":links.enumerated().map{["name":"书"+String($0.offset),"author":"作者","url":$0.element]}])
        let response=SourceResponse(data:data,url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        let sync=try plan.parse(response),online=try await plan.parseOnline(response)
        XCTAssertEqual(sync,online)
        XCTAssertEqual(sync.count,2)
        XCTAssertEqual(Set(sync.map(\.bookURL)).count,1)
        XCTAssertEqual(Set(sync.map(\.id)).count,2)
        XCTAssertEqual(SearchGrouping.groups(sync).count,2)
    }
    func testHTML()throws {
        let source=try source(html:true)
        let plan=try SearchPlan(source:source,keyword:"A",permission:permission(source))
        let body="<div class='item'><a href='/one'>甲</a><span>作者</span></div><div class='item'><a href='/two'>乙</a></div>"
        let results=try plan.parse(SourceResponse(data:Data(body.utf8),url:plan.request.url,status:200,contentType:"text/html",charset:nil))
        XCTAssertEqual(results.map(\.name),["甲","乙"])
    }
    func testUnsafeRulesAndHeaders()throws {
        for list in ["@js:result","$.books[?(@..x)]",":(a+)+","@CSS:div##a##b","@XPath://a/ancestor::div"]{
            let source=try source(list:list)
            XCTAssertThrowsError(try SearchPlan(source:source,keyword:"x",permission:permission(source)),list)
        }
        let secret=try source(header:["Authorization":"token"])
        XCTAssertThrowsError(try SearchPlan(source:secret,keyword:"x",permission:permission(secret)))
        let other=try source(search:"https://other.test/?q={{key}}")
        XCTAssertThrowsError(try SearchPlan(source:other,keyword:"x",permission:permission(other)))
        let disabled=try source(enabled:false)
        XCTAssertThrowsError(try SearchPlan(source:disabled,keyword:"x",permission:permission(disabled)))
    }
    func testDuplicateSourceHeaderCaseRejected()throws{
        let duplicate=try source(header:["Accept":"a","accept":"b"])
        XCTAssertThrowsError(try SearchPlan(source:duplicate,keyword:"x",permission:permission(duplicate)))
        let override=try source(search:#"/search,{"headers":{"accept":"b"}}"#,header:["Accept":"a"])
        let plan=try SearchPlan(source:override,keyword:"x",permission:permission(override))
        XCTAssertEqual(plan.request.headers,["accept":"b"])
    }
    func testPOSTPermission()throws {
        let source=try source(search:#"/search,{"method":"POST","body":"q={{key}}"}"#)
        XCTAssertThrowsError(try SearchPlan(source:source,keyword:"x",permission:permission(source)))
        XCTAssertEqual(try SearchPlan(source:source,keyword:"x",permission:permission(source,post:true)).request.method,.post)
    }
    func testBoundedMultiSourceAndFailure()async throws {
        let sources=try (0..<5).map{try source($0==2 ? "failure":"test",host:"books\($0).example.test")}
        let permissions=try Dictionary(uniqueKeysWithValues:sources.map{($0.id,try permission($0))})
        let fixture=SearchFixture(),collector=Collector()
        try await SearchCoordinator(transport:fixture).search(sources:sources,keyword:"x",permissions:permissions){await collector.add($0)}
        let result=await collector.get(),stats=await fixture.stats()
        XCTAssertEqual(result.count,5);XCTAssertEqual(result.filter{$0.error != nil}.count,1)
        XCTAssertEqual(result.flatMap(\.hits).count,4);XCTAssertEqual(stats.0,5);XCTAssertLessThanOrEqual(stats.1,3)
    }
    func testSourceInterruptionDoesNotCancelOtherSearches() async throws {
        let sources = try [source("interrupted",host:"first.example.test"), source()]
        let permissions = try Dictionary(uniqueKeysWithValues:sources.map { ($0.id,try permission($0)) })
        let results = Collector()
        try await SearchCoordinator(transport:SearchFixture()).search(sources:sources,keyword:"x",permissions:permissions) {
            await results.add($0)
        }
        let outcomes = await results.get()
        XCTAssertEqual(outcomes.count,2)
        XCTAssertNotNil(outcomes.first { $0.sourceID == sources[0].id }?.error)
        XCTAssertEqual(outcomes.first { $0.sourceID == sources[1].id }?.hits.count,1)
    }
    func testCancellationDuringOutcomeStopsAdditionalDelivery()async throws{
        let sources=try (0..<5).map{try source(host:"cancel\($0).example.test")}
        let permissions=try Dictionary(uniqueKeysWithValues:sources.map{($0.id,try permission($0))})
        let fixture=SearchFixture(),collector=Collector()
        let task=Task{
            try await SearchCoordinator(transport:fixture).search(sources:sources,keyword:"x",permissions:permissions){outcome in
                await collector.add(outcome)
                withUnsafeCurrentTask{$0?.cancel()}
            }
        }
        do{try await task.value;XCTFail("expected cancellation")}catch is CancellationError{}
        let outcomes=await collector.get(),stats=await fixture.stats()
        XCTAssertEqual(outcomes.count,1)
        XCTAssertLessThanOrEqual(stats.0,3)
    }
    func testRealTransportRejectsNilForeignExpiredAndRevokedLease()async throws{
        let source=try source(),base=try permission(source)
        let request=SourceRequest(url:URL(string:source.url)!)
        let clock=SearchLeaseClock()
        let store=SourceAuthorizationStore(now:{clock.now()})
        let transport=AnonymousSearchTransport(authorizationStore:store)
        let foreign=SourceAuthorizationStore()
        let foreignLease=try foreign.grant(sourceKey:source.id,origin:base.origin,expiresAt:Date().addingTimeInterval(60))
        let wrong=try store.grant(sourceKey:"other",origin:base.origin,expiresAt:clock.now().addingTimeInterval(600))
        let revoked=try store.grant(sourceKey:source.id,origin:base.origin,expiresAt:clock.now().addingTimeInterval(600))
        try store.revoke(sourceKey:source.id)
        let expired=try store.grant(sourceKey:source.id,origin:base.origin,expiresAt:clock.now().addingTimeInterval(60))
        clock.advance()
        XCTAssertFalse(expired.isActive(capability:.page))
        XCTAssertTrue(wrong.isActive(capability:.page))
        for lease:SourceAuthorizationLease? in [nil,foreignLease,wrong,expired,revoked]{
            let grant=SearchPermission(sourceID:source.id,origin:base.origin,authorization:lease)
            do{_=try await transport.fetchPage(request,source:source,permission:grant);XCTFail("invalid lease must not reach network")}catch NetworkError.authorizationDenied{}
        }
    }
    func testImageTransportRejectsUnapprovedHostAndForeignLease()async throws{
        let source=try source(),origin=try permission(source).origin
        let cdn=try XCTUnwrap(HTTPSOrigin(URL(string:"https://images.example.test")!))
        let target=URL(string:"https://images.example.test/cover.jpg")!
        let other=URL(string:"https://other.example.test/cover.jpg")!
        let store=SourceAuthorizationStore()
        let transport=AnonymousSearchTransport(authorizationStore:store)
        let plain=try store.grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(60))
        let foreign=try SourceAuthorizationStore().grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(60),approvedImageCDN:cdn)
        let approved=try store.grant(sourceKey:source.id,origin:origin,expiresAt:Date().addingTimeInterval(60),approvedImageCDN:cdn)
        // These cases must fail before touching DNS or URLSession.
        for (url,lease) in [(target,plain),(target,foreign),(other,approved)]{
            do{_ = try await transport.fetchAnonymousImage(url,source:source,authorization:lease);XCTFail("Unapproved image request")}
            catch NetworkError.authorizationDenied{}
        }
        XCTAssertTrue(approved.allows(SourceRequest(url:target),capability:.anonymousImage))
        XCTAssertFalse(approved.allows(SourceRequest(url:target,headers:["Referer":"https://books.example.test"]),capability:.anonymousImage))
        try store.revoke(sourceKey:source.id)
        do{_ = try await transport.fetchAnonymousImage(target,source:source,authorization:approved);XCTFail("Revoked image request")}
        catch NetworkError.authorizationDenied{}
    }
    func testMissingPermissionDoesNotRequest()async throws {
        let source=try source(),fixture=SearchFixture(),collector=Collector()
        try await SearchCoordinator(transport:fixture).search(sources:[source],keyword:"x",permissions:[:]){await collector.add($0)}
        let stats=await fixture.stats(),result=await collector.get()
        XCTAssertEqual(stats.0,0);XCTAssertNotNil(result.first?.error)
    }
    func testLateResponseAfterResubmissionIsNotDelivered()async throws {
        let source=try source(),fixture=BufferedSearch(),collector=Collector()
        let permissions=[source.id:try permission(source)]
        let coordinator=SearchCoordinator(transport:fixture)
        let old=Task{
            try await coordinator.search(sources:[source],keyword:"old",permissions:permissions){await collector.add($0)}
        }
        for _ in 0..<500 {
            if await fixture.started {break}
            try await Task.sleep(for:.milliseconds(10))
        }
        let started=await fixture.started
        old.cancel()
        guard started else{await fixture.release();return XCTFail("slow request never started")}
        do{
            try await coordinator.search(sources:[source],keyword:"new",permissions:permissions){await collector.add($0)}
        }catch{await fixture.release();throw error}
        await fixture.release()
        do{try await old.value;XCTFail("expected cancellation")}catch is CancellationError{}
        let outcomes=await collector.get()
        XCTAssertEqual(outcomes.count,1)
        XCTAssertEqual(outcomes.flatMap(\.hits).map(\.name),["新结果"])
    }
    func testCancellation()async throws {
        let source=try source(),fixture=SearchFixture(),collector=Collector()
        let permission=try permission(source)
        let task=Task{try await SearchCoordinator(transport:fixture).search(sources:[source],keyword:"x",permissions:[source.id:permission]){await collector.add($0)}}
        task.cancel()
        do{try await task.value;XCTFail("expected cancellation")}catch is CancellationError{}
    }
}
