import XCTest
import Foundation
import SigmaCore
import JavaScriptRuntime
import ScriptContextCore
import RuleEngine
import ScriptNetworkCore
import NetworkCore

private actor Fixture:ScriptHTTPTransport {
    var requests:[SourceRequest]=[]
    func send(_ request:SourceRequest) async throws->SourceResponse {
        requests.append(request)
        if request.url.path=="/slow" { try await Task.sleep(nanoseconds:5_000_000_000) }
        return SourceResponse(data:Data((request.method == .head ? "" : "body:"+request.url.path).utf8),url:request.url,status:request.url.path=="/missing" ? 404:200,contentType:"text/plain; charset=utf-8",charset:nil,headers:["content-type":"text/plain","set-cookie":"secret=1"])
    }
    func count()->Int { requests.count }
}
final class ScriptIntegrationTests:XCTestCase {
    let base=URL(string:"https://example.test")!
    func testBoundedJsoupSiblingAndPseudoSelectors()async throws{
        let session=SourceScriptSession(sourceID:"dom")
        let context=SourceScriptContext(result:.string("<ul><li class='skip'>A</li><li><b>Beta</b></li><li>gamma</li></ul>"))
        let value=try await session.evaluate("var doc=Jsoup.parse(result);[doc.select('li:not(.skip)').size(),doc.select('li:has(b)').text(),doc.select('li:contains(BETA)').size(),doc.select('li:first-child + li').text(),doc.select('li:nth-child(3)').text(),doc.select('li:first-child ~ li').size()]",context:context)
        XCTAssertEqual(value,.array([.integer(2),.string("Beta"),.integer(1),.string("Beta"),.string("gamma"),.integer(2)]))
    }
    func testLiveDOMOwnTextAndUnescapeOverload()async throws{
        let session=SourceScriptSession(sourceID:"dom")
        let html="<div>甲<span>hidden</span>乙</div><p data-text='&amp;lt;'>x</p>"
        let arena=ScriptDOMArena()
        let node=try XCTUnwrap(arena.selectRule("@CSS:p",in:.string(html))?.first)
        let context=SourceScriptContext(result:.string(html),src:node,preserveDOM:true)
        let value=try await session.evaluate("var doc=Jsoup.parse(result);var p=doc.selectFirst('p');[doc.selectFirst('div').ownText(),java.getString('@CSS:p@data-text',p),java.getString('@CSS:p@data-text',false),java.getString(null,p)]",context:context,domArena:arena)
        XCTAssertEqual(value,.array([.string("甲乙"),.string("<"),.string("&lt;"),.string("")]))
    }
    func testJsoupDocumentBaseAndOwnText()async throws{
        let session=SourceScriptSession(sourceID:"dom")
        let html="<html><head><base href='/nested/'></head><body><div>A<b>x</b>B<br>C</div><a href='one'>link</a></body></html>"
        let context=SourceScriptContext(result:.string(html),baseURL:URL(string:"https://example.test/original/")!)
        let value=try await session.evaluate("var d=Jsoup.parse(result,baseUrl);[d.selectFirst('div').ownText(),d.selectFirst('a').absUrl('href')]",context:context)
        XCTAssertEqual(value,.array([.string("AB C"),.string("https://example.test/nested/one")]))
    }
    func testJsoupDocumentElementElementsChain()async throws{
        let session=SourceScriptSession(sourceID:"dom")
        let html="<main><div class='book' id='one'><a href='/book/1'>甲<b>乙</b></a><span>作者</span></div><div class='book'>第二本</div></main>"
        let context=SourceScriptContext(result:.string(html),baseURL:base)
        let code="""
        var doc=org.jsoup.Jsoup.parse(result,baseUrl);
        var items=doc.select('div.book');
        var first=items.get(0), link=first.selectFirst('a');
        [items.size(),items.eachText(),first.id(),link.text(),link.ownText(),link.attr('href'),link.absUrl('href'),
          link.parent().id(),link.nextElementSibling().text(),first.children().size(),first.nextElementSibling().text(),
          doc.select("div[id='one'] > a").size(),java.getString('a@href',first,true)]
        """
        let result=try await session.evaluate(code,context:context)
        XCTAssertEqual(result,.array([.integer(2),.array([.string("甲乙作者"),.string("第二本")]),.string("one"),.string("甲乙"),.string("甲"),.string("/book/1"),.string("https://example.test/book/1"),.string("one"),.string("作者"),.integer(2),.string("第二本"),.integer(1),.string("https://example.test/book/1")]))
    }
    func testNestedCSSDOMHandlesAndUnsupportedMethod()async throws{
        let session=SourceScriptSession(sourceID:"dom",sharedScope:true)
        let context=SourceScriptContext(result:.string("<div id='p'><a href='/a'>A</a><a href='/b'>B</a></div>"))
        let result=try await session.evaluate("globalThis.saved=java.getElement('@CSS:a'); [saved.parent().id(),saved.nextElementSibling().text(),java.getElements('@CSS:a').size(),typeof Packages.java.util.ArrayList,typeof Packages.java.io,typeof Packages.java.net,typeof Packages.java.lang.Class]",context:context)
        XCTAssertEqual(result,.array([.string("p"),.string("B"),.integer(2),.string("function"),.string("undefined"),.string("undefined"),.string("undefined")]))
        do{_=try await session.evaluate("saved.parent()",context:context);XCTFail("cross-evaluation handle")}catch{}
        do{_=try await session.evaluate("Jsoup.parse(result).remove()",context:context);XCTFail("unregistered method")}catch{}
        do{_=try await session.evaluate("Jsoup.parse(result).select(':unknown(a)')",context:context);XCTFail("unsupported CSS")}catch{}
    }
    func testReadOnlyResponseAndListMethods()async throws{
        let fixture=Fixture()
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base]),transport:fixture,baseURL:base)
        let session=SourceScriptSession(sourceID:"test")
        let value=try await session.evaluate("var r=java.connect('/a'); var h=r.headers(); var bytes=java.strToBytes('ab');[h.get('content-type'),h.size(),h.containsKey('set-cookie'),bytes.size(),bytes.get(0),h.isEmpty(),h.containsValue('text/plain'),h.values().get(0),bytes.contains(98),bytes.indexOf(98),bytes.subList(1,2).toArray()]",context:SourceScriptContext(baseURL:base),additional:network)
        XCTAssertEqual(value,.array([.string("text/plain"),.integer(1),.bool(false),.integer(2),.integer(97),.bool(false),.bool(true),.string("text/plain"),.bool(true),.integer(1),.array([.integer(98)])]))
    }
    func testAjaxTestAllAuthorized()async throws{
        let fixture=Fixture()
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base]),transport:fixture,baseURL:base)
        let session=SourceScriptSession(sourceID:"test")
        let value=try await session.evaluate("java.ajaxTestAll(['/a','/b'],500,false).map(x=>x.body())",context:SourceScriptContext(baseURL:base),additional:network)
        XCTAssertEqual(value,.array([.string("body:/a"),.string("body:/b")]))
        let count=await fixture.count()
        XCTAssertEqual(count,2)
    }
    func testContextAndLibrary() async throws {
        let session=SourceScriptSession(sourceID:"a")
        let context=SourceScriptContext(result:.string("正文"),key:"词",page:3,book:["name":.string("书"),"password":.string("secret")],chapter:["title":.string("章")],source:["bookSourceName":.string("源"),"header":.string("secret")],baseURL:base)
        let output=try await session.evaluate("@js:[decorate(result),key,page,book.name,title,source.bookSourceName,typeof source.header,typeof book.password]",context:context,library:"function decorate(s){return s+'!'}")
        XCTAssertEqual(output,.array([.string("正文!"),.string("词"),.integer(3),.string("书"),.string("章"),.string("源"),.string("undefined"),.string("undefined")]))
    }
    func testSharedContextRebindsHostState()async throws{
        let session=SourceScriptSession(sourceID:"a",sharedScope:true)
        let first=SourceScriptContext(result:.string("first"),source:["bookSourceUrl":.string("https://example.test")])
        _=try await session.evaluate("globalThis.counter=1;cache.put('x','saved');source.put('key','value')",context:first)
        let second=SourceScriptContext(result:.string("second"),source:first.source)
        let next=try await session.evaluate("[++counter,result,cache.get('x'),source.get('key')]",context:second)
        XCTAssertEqual(next,.array([.integer(2),.string("second"),.string("saved"),.string("value")]))
        do{_ = try await session.evaluate("counter=99;source.put('key','bad');throw Error('stop')",context:second);XCTFail("expected error")}catch{}
        let after=try await session.evaluate("[typeof counter,source.get('key'),cache.get('x')]",context:second)
        XCTAssertEqual(after,.array([.string("undefined"),.string("value"),.string("saved")]))
    }
    func testVariablesAndRollback() async throws {
        let session=SourceScriptSession(sourceID:"a")
        let other=SourceScriptSession(sourceID:"b")
        let context=SourceScriptContext(book:["bookUrl":.string("book"),"name":.string("name")],chapter:["url":.string("chapter"),"title":.string("title")])
        _=try await session.evaluate("source.put('x','source');java.put('x','chapter')",context:context)
        let value=try await session.evaluate("[java.get('x'),source.get('x'),java.get('bookName'),java.get('title')]",context:context)
        XCTAssertEqual(value,.array([.string("chapter"),.string("source"),.string("name"),.string("title")]))
        do { _=try await session.evaluate("java.put('x','bad');throw Error('fail')",context:context);XCTFail("expected failure") } catch {}
        let after=try await session.evaluate("java.get('x')",context:context)
        let isolated=try await other.evaluate("java.get('x')",context:context)
        XCTAssertEqual(after,.string("chapter"));XCTAssertEqual(isolated,.string(""))
    }
    func testSourceVariableContractAndRollback()async throws{
        let session=SourceScriptSession(sourceID:"a")
        let context=SourceScriptContext(source:["bookSourceUrl":.string("https://example.test")])
        let initial=try await session.evaluate("source.putVariable('whole');source.put('named','entry');[source.getVariable(),source.get('named'),source.getKey()]",context:context)
        XCTAssertEqual(initial,.array([.string("whole"),.string("entry"),.string("https://example.test")]))
        do{_ = try await session.evaluate("source.setVariable('bad');throw Error('rollback')",context:context);XCTFail("expected rollback")}catch{}
        let after=try await session.evaluate("source.getVariable()",context:context)
        XCTAssertEqual(after,.string("whole"))
        let cleared=try await session.evaluate("source.setVariable(null);[source.getVariable(),source.get('named')]",context:context)
        XCTAssertEqual(cleared,.array([.string(""),.string("entry")]))
    }
    func testNestedSelectorsWithSyntheticData()async throws{
        let session=SourceScriptSession(sourceID:"a")
        let context=SourceScriptContext(result:.string("unused"),baseURL:base,src:.string(#"{"items":[{"name":"alpha"},{"name":"beta"}]}"#))
        let value=try await session.evaluate(#"[java.getString('$.items[0].name'),java.getStringList('$.items[*].name'),java.getElements('$.items[*]').map(x=>x.name),java.getElement('$.items[1]').name,java.getString('$.title',{title:'explicit'})]"#,context:context)
        XCTAssertEqual(value,.array([.string("alpha"),.array([.string("alpha"),.string("beta")]),.array([.string("alpha"),.string("beta")]),.string("beta"),.string("explicit")]))
        let html=SourceScriptContext(result:.string("<p class='entry'>hello</p>"))
        let result=try await session.evaluate("java.getString('p.entry@text')",context:html)
        XCTAssertEqual(result,.string("hello"))
        do{_ = try await session.evaluate("java.getString('@js:1')",context:context);XCTFail("nested JS must be rejected")}catch{}
    }
    func testOriginalNativeObjectPropertyContracts()async throws{
        let session=SourceScriptSession(sourceID:"fixture")
        let context=SourceScriptContext(baseURL:base)
        let result=try await session.evaluate(#"[java.getString('name',{name:'甲'}),java.getString('count',{count:42}),java.getString('missing',{}),java.getStringList('names',{names:['甲','乙']}),java.getStringList('name',{name:'a\nb'}),java.getStringList(null),java.getString(null),java.getString('path',{path:'/book'},true)]"#,context:context)
        XCTAssertEqual(result,.array([.string("甲"),.string("42"),.string(""),.array([.string("甲"),.string("乙")]),.array([.string("a"),.string("b")]),.null,.string(""),.string("https://example.test/book")]))
        do{_ = try await session.evaluate("java.getString('name',{name:{x:1}})",context:context);XCTFail("nested object conversion not supported")}catch{}
        let later=try await session.evaluate("java.getString('ok',{ok:true})",context:context)
        XCTAssertEqual(later,.string("true"))
    }
    func testNativeObjectBlankURLAndVariableFallback()async throws{
        let session=SourceScriptSession(sourceID:"fixture")
        let book:[String:JSONValue]=["bookUrl":.string("book"),"name":.string("name")]
        let chapter:[String:JSONValue]=["url":.string("chapter"),"title":.string("title")]
        let bookContext=SourceScriptContext(book:book,baseURL:base)
        _=try await session.evaluate("source.put('x','source');java.put('x','book')",context:bookContext)
        let chapterContext=SourceScriptContext(book:book,chapter:chapter,baseURL:base)
        let value=try await session.evaluate("java.put('x','');[java.get('x'),java.getString('path',{path:''},true),java.getString('missing',{},true)]",context:chapterContext)
        XCTAssertEqual(value,.array([.string("book"),.string(base.absoluteString),.string(base.absoluteString)]))
        let other=try await session.evaluate("java.get('x')",context:SourceScriptContext(book:["bookUrl":.string("other")]))
        XCTAssertEqual(other,.string("source"))
    }
    func testHTML4GetStringOverload()async throws{
        let session=SourceScriptSession(sourceID:"fixture")
        let context=SourceScriptContext(result:.object(["value":.string("&lt;b&gt; &amp;amp; &euro; &#x1F600; &apos; &unknown;")]),baseURL:base)
        let value=try await session.evaluate(#"[java.getString('value'),java.getString('value',false),java.getString('value',true),java.getString('$.missing',{},true)]"#,context:context)
        XCTAssertEqual(value,.array([.string("<b> &amp; € 😀 &apos; &unknown;"),.string("&lt;b&gt; &amp;amp; &euro; &#x1F600; &apos; &unknown;"),.string("<b> &amp; € 😀 &apos; &unknown;"),.string(base.absoluteString)]))
    }
    func testNetworkStatusHeadersAndRevocation()async throws{
        let fixture=Fixture(),session=SourceScriptSession(sourceID:"a")
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base]),transport:fixture,baseURL:base)
        let result=try await session.evaluate(#"""
        const errors=[];
        try{java.ajax('/missing')}catch(e){errors.push(e.message)}
        try{java.get('/a',{Accept:'a',accept:'b'})}catch(e){errors.push(e.message)}
        try{java.get('/a',{Accept:'a\u0000b'})}catch(e){errors.push(e.message)}
        errors.push(java.connect('/a,{"headers":{"Accept":"a"}}',{accept:'b'}).body())
        errors
        """#,context:SourceScriptContext(),additional:network)
        XCTAssertEqual(result,.array([.string("NETWORK_HTTP_STATUS"),.string("NETWORK_DENIED"),.string("NETWORK_DENIED"),.string("body:/a")]))
        network.revoke()
        let denied=try await session.evaluate("try{java.ajax('/a')}catch(e){e.message}",context:SourceScriptContext(),additional:network)
        XCTAssertEqual(denied,.string("NETWORK_DENIED"))
        let count=await fixture.count();XCTAssertEqual(count,2)
    }
    func testOriginPolicyRejectsNondefaultPortsAndLocalNames() throws {
        for raw in ["https://example.test:444/","https://127.0.0.1/","https://device.local/","https://user@example.test/"] {
            let url=try XCTUnwrap(URL(string:raw))
            let policy=ScriptNetworkPolicy(approvedOrigins:[url])
            XCTAssertFalse(policy.allows(SourceRequest(url:url)),raw)
        }
        let policy=ScriptNetworkPolicy(approvedOrigins:[base])
        XCTAssertTrue(policy.allows(SourceRequest(url:URL(string:"https://example.test:443/a")!)))
    }
    func testNetworkDefaultDisabled() async throws {
        let fixture=Fixture()
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(),transport:fixture,baseURL:base)
        do { _=try await SourceScriptSession(sourceID:"a").evaluate("java.ajax('/a')",context:SourceScriptContext(),additional:network);XCTFail("expected denial") } catch {}
        let count=await fixture.count();XCTAssertEqual(count,0)
    }
    func testRedactedNetworkDenialAndQuota() async throws {
        let fixture=Fixture(),session=SourceScriptSession(sourceID:"a")
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base],maxRequests:1),transport:fixture,baseURL:base)
        let value=try await session.evaluate("""
        const errors=[];
        for(const url of ['https://other.test/private?token=secret','/a','/b']){
            try{java.ajax(url)}catch(e){errors.push(String(e.message))}
        }
        errors
        """,context:SourceScriptContext(),additional:network)
        XCTAssertEqual(value,.array([.string("NETWORK_DENIED"),.string("NETWORK_QUOTA")]))
        let count=await fixture.count();XCTAssertEqual(count,1)
    }
    func testAjaxConnectAndHeaders() async throws {
        let fixture=Fixture()
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base]),transport:fixture,baseURL:base)
        let value=try await SourceScriptSession(sourceID:"a").evaluate("[java.ajax('/a'),java.connect('/missing').code(),java.get('/b',{}).header('set-cookie'),java.head('/a',{}).body()]",context:SourceScriptContext(),additional:network)
        XCTAssertEqual(value,.array([.string("body:/a"),.integer(404),.null,.string("")]))
        let count=await fixture.count();XCTAssertEqual(count,4)
    }
    func testBatchAndQuota() async throws {
        let fixture=Fixture(),session=SourceScriptSession(sourceID:"a")
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base],maxRequests:2),transport:fixture,baseURL:base)
        let value=try await session.evaluate("java.ajaxAll(['/a','/b']).map(r=>r.body())",context:SourceScriptContext(),additional:network)
        XCTAssertEqual(value,.array([.string("body:/a"),.string("body:/b")]))
        do { _=try await session.evaluate("java.ajax('/c')",context:SourceScriptContext(),additional:network);XCTFail("expected quota") } catch {}
        let count=await fixture.count();XCTAssertEqual(count,2)
    }
    func testCrossOriginAndCredentialsDenied() async throws {
        let fixture=Fixture(),session=SourceScriptSession(sourceID:"a")
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base]),transport:fixture,baseURL:base)
        for script in ["java.ajax('https://other.test/a')","java.ajax('http://example.test/a')","java.get('/a',{Authorization:'secret'})","java.post('/a','x',{})","java.ajaxAll(['/a','https://other.test/b'])","java.ajaxAll(['/a'],true)"] {
            do { _=try await session.evaluate(script,context:SourceScriptContext(),additional:network);XCTFail("expected denial") } catch {}
        }
        let count=await fixture.count();XCTAssertEqual(count,0)
    }
    func testGetOverload() async throws {
        let fixture=Fixture(),session=SourceScriptSession(sourceID:"a")
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base]),transport:fixture,baseURL:base)
        let value=try await session.evaluate("java.put('x','saved');[java.get('x'),java.get('/a',{}).body()]",context:SourceScriptContext(),additional:network)
        XCTAssertEqual(value,.array([.string("saved"),.string("body:/a")]))
        let count=await fixture.count();XCTAssertEqual(count,1)
    }
    func testPOSTAndCancellation() async throws {
        let fixture=Fixture(),session=SourceScriptSession(sourceID:"a")
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[base],allowPOST:true),transport:fixture,baseURL:base)
        let value=try await session.evaluate("java.post('/a','q=x',{'Content-Type':'application/x-www-form-urlencoded'}).body()",context:SourceScriptContext(),additional:network)
        XCTAssertEqual(value,.string("body:/a"))
        let task=Task{try await session.evaluate("java.ajax('/slow')",context:SourceScriptContext(),limits:ScriptLimits(milliseconds:3000),additional:network)}
        try await Task.sleep(nanoseconds:50_000_000);task.cancel()
        do { _=try await task.value;XCTFail("expected cancellation") } catch {}
        let recovered=try await session.evaluate("2+2",context:SourceScriptContext())
        XCTAssertEqual(recovered,.integer(4))
    }
}
