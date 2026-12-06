import XCTest
import Foundation
import WebKit
import NetworkCore
import SourceCore
@testable import WebLoginCore

private final class MemoryVault:CookieVault,@unchecked Sendable {
    private let lock=NSLock()
    private var values:[String:Data]=[:]
    func load(sourceID:String)throws->Data? { lock.lock();defer{lock.unlock()};return values[sourceID] }
    func save(_ data:Data,sourceID:String)throws { lock.lock();defer{lock.unlock()};values[sourceID]=data }
    func remove(sourceID:String)throws { lock.lock();defer{lock.unlock()};values.removeValue(forKey:sourceID) }
}
private final class ScriptLoginHTTPFixture:URLProtocol,@unchecked Sendable{
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        guard let url=request.url,url.host=="books.example.test",url.path=="/session",request.httpMethod=="POST",
              let response=HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"application/json"]) else{
            client?.urlProtocol(self,didFailWithError:URLError(.badServerResponse));return
        }
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data("{\"accepted\":true}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
private final class CredentialHTTPFixture:URLProtocol,@unchecked Sendable{
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        guard let url=request.url,url.host=="books.example.test",url.path=="/book",
              request.value(forHTTPHeaderField:"Authorization")=="Bearer fixture-token",
              let response=HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/plain"]) else{
            client?.urlProtocol(self,didFailWithError:URLError(.badServerResponse));return
        }
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data("authorized".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
final class LoginTests:XCTestCase {
    let base=URL(string:"https://books.example.test")!
    func policy(_ id:String="a")throws->LoginPolicy { try LoginPolicy(sourceID:id,sourceURL:base,loginURL:base.appendingPathComponent("login")) }
    func cookie(_ name:String,domain:String="books.example.test",secure:Bool=true,persistent:Bool=true)throws->HTTPCookie {
        var fields:[HTTPCookiePropertyKey:Any]=[.name:name,.value:"test",.domain:domain,.path:"/"]
        if secure { fields[.secure]="TRUE" }
        if persistent { fields[.expires]=Date(timeIntervalSinceNow:3600) }
        return try XCTUnwrap(HTTPCookie(properties:fields))
    }
    func testManualCredentialPersistenceAndIsolation()async throws{
        let vault=MemoryVault(),p=try policy(),other=try policy("other")
        let registry=LoginRegistry(vault:vault,protocolClasses:[CredentialHTTPFixture.self])
        try await registry.saveManualCredential(kind:.bearer,value:"fixture-token",for:p,persist:true)
        let configured=try await registry.hasManualCredential(for:p)
        let isolated=try await registry.hasManualCredential(for:other)
        XCTAssertTrue(configured);XCTAssertFalse(isolated)
        let reopened=LoginRegistry(vault:vault,protocolClasses:[CredentialHTTPFixture.self])
        let authorized=try reopened.authorize(p)
        let result=try await reopened.performAuthenticated(SourceRequest(url:base.appendingPathComponent("book")),for:authorized)
        XCTAssertEqual(try result.text(),"authorized")
        do{_ = try await reopened.performAuthenticated(SourceRequest(url:URL(string:"https://other.test/book")!),for:authorized);XCTFail("cross origin")}catch WebLoginError.denied{}
        do{_ = try await reopened.performAuthenticated(SourceRequest(url:base.appendingPathComponent("book"),headers:["authorization":"injected"]),for:authorized);XCTFail("overridden credential")}catch WebLoginError.denied{}
        do{try await reopened.saveManualCredential(kind:.bearer,value:"bad\r\nheader",for:p,persist:true);XCTFail("injection")}catch WebLoginError.denied{}
        try await reopened.clearManualCredential(for:p)
        let fresh=LoginRegistry(vault:vault,protocolClasses:[CredentialHTTPFixture.self])
        let cleared=try await fresh.hasManualCredential(for:p)
        XCTAssertFalse(cleared)
        let freshPolicy=try fresh.authorize(p)
        do{_ = try await fresh.performAuthenticated(SourceRequest(url:base.appendingPathComponent("book")),for:freshPolicy);XCTFail("empty session")}catch WebLoginError.notReady{}
        try await fresh.saveManualCredential(kind:.apiKey,value:"temporary",for:p,persist:false)
        let temporary=try await fresh.hasManualCredential(for:p)
        XCTAssertTrue(temporary)
        let notSaved=try await LoginRegistry(vault:vault).hasManualCredential(for:p)
        XCTAssertFalse(notSaved)
        try await fresh.clear(p)
        let removed=try await fresh.hasManualCredential(for:p)
        XCTAssertFalse(removed)
    }
    func testRevokedLoginLeaseRejectsCookiesAndRequests()async throws{
        let vault=MemoryVault(),store=SourceAuthorizationStore()
        let registry=LoginRegistry(vault:vault,protocolClasses:[CredentialHTTPFixture.self],authorizationStore:store)
        let original=try policy(),authorized=try registry.authorize(original)
        try await registry.save([try cookie("session")],for:authorized,persist:true)
        let values=try await registry.cookies(for:authorized)
        XCTAssertEqual(values.map(\.name),["session"])
        try store.revoke(sourceKey:original.sourceID)
        XCTAssertFalse(authorized.permits(base,hasTargetFrame:true))
        do{_=try await registry.cookies(for:authorized);XCTFail("revoked cookies")}catch WebLoginError.denied{}
        do{_=try await registry.performAuthenticated(SourceRequest(url:base),for:authorized);XCTFail("revoked request")}catch WebLoginError.denied{}
        // The observer must remove persistent data without another authorized request.
        for _ in 0..<100{
            if try vault.load(sourceID:original.vaultID)==nil{break}
            try await Task.sleep(nanoseconds:10_000_000)
        }
        XCTAssertNil(try vault.load(sourceID:original.vaultID))
        let fresh=try registry.authorize(original)
        let afterRevocation=try await registry.cookies(for:fresh)
        XCTAssertTrue(afterRevocation.isEmpty)
        XCTAssertNil(try vault.load(sourceID:original.vaultID))
        try await registry.clear(original)
        XCTAssertNil(try vault.load(sourceID:original.vaultID))
    }
    func testPersistedCredentialsRejectOldEpochAcrossRegistryRecreation()async throws{
        let vault=MemoryVault(),epochs=MemoryVault(),p=try policy()
        let store=SourceAuthorizationStore(persistence:epochs),registry=LoginRegistry(vault:vault,authorizationStore:store)
        let first=try registry.authorize(p)
        try await registry.save([try cookie("old")],for:first,persist:true)
        try await registry.saveManualCredential(kind:.bearer,value:"old-token",for:first,persist:true)
        // Simulate a process dying before its async invalidation listener runs:
        // use a separate store to write the durable revocation record.
        let writer=SourceAuthorizationStore(persistence:epochs)
        try writer.revoke(sourceKey:p.sourceID)
        let reopenedStore=SourceAuthorizationStore(persistence:epochs)
        let reopened=LoginRegistry(vault:vault,authorizationStore:reopenedStore)
        let next=try reopened.authorize(p)
        let cookies=try await reopened.cookies(for:next)
        let manual=try await reopened.hasManualCredential(for:next)
        XCTAssertTrue(cookies.isEmpty);XCTAssertFalse(manual)
        try await reopened.save([try cookie("new")],for:next,persist:true)
        let third=LoginRegistry(vault:vault,authorizationStore:SourceAuthorizationStore(persistence:epochs))
        let newLease=try third.authorize(p)
        let saved=try await third.cookies(for:newLease)
        XCTAssertEqual(saved.map(\.name),["new"])
    }
    func testOriginBoundary() throws {
        let policy=try policy()
        XCTAssertTrue(policy.permits(URL(string:"https://books.example.test:443/path"),hasTargetFrame:true))
        for url in ["http://books.example.test/","https://books.example.test.evil.test/","https://example.test/","https://books.example.test:444/","https://user@books.example.test/","file:///tmp/example"] {
            XCTAssertFalse(policy.permits(URL(string:url),hasTargetFrame:true),url)
        }
        XCTAssertFalse(policy.permits(base,hasTargetFrame:false))
        XCTAssertNil(HTTPSOrigin(URL(string:"https://127.0.0.1/")!))
        XCTAssertNil(HTTPSOrigin(URL(string:"https://device.local/")!))
    }
    func testImportedLoginValidation() throws {
        let valid=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://books.example.test","loginUrl":"/login"}"#.utf8))[0]
        XCTAssertEqual(try LoginPolicy(source:valid).loginURL.absoluteString,"https://books.example.test/login")
        for login in ["@js:result","https://other.test/login","/login?x={{key}}","http://books.example.test/login"] {
            let data=try JSONSerialization.data(withJSONObject:["bookSourceUrl":base.absoluteString,"loginUrl":login])
            let source=try SourceCodec.decode(data)[0]
            XCTAssertThrowsError(try LoginPolicy(source:source),login)
        }
    }
    func testCookieScope() throws {
        let values=try [cookie("ok"),cookie("parent",domain:".example.test"),cookie("other",domain:"other.test"),cookie("insecure",secure:false)]
        XCTAssertEqual(try policy().validatedCookies(values).map(\.name),["ok"])
        XCTAssertThrowsError(try policy().validatedCookies(Array(repeating:try cookie("x"),count:129)))
    }
    func testRegistryIsolationAndPersistence() async throws {
        let vault=MemoryVault(),registry=LoginRegistry(vault:vault)
        let a=try policy(),b=try policy("b")
        try await registry.save([try cookie("persistent"),try cookie("session",persistent:false)],for:a,persist:true)
        let current=try await registry.cookies(for:a)
        let other=try await registry.cookies(for:b)
        XCTAssertEqual(Set(current.map(\.name)),Set(["persistent","session"]))
        XCTAssertTrue(other.isEmpty)
        let reopened=LoginRegistry(vault:vault)
        let saved=try await reopened.cookies(for:a)
        XCTAssertEqual(saved.map(\.name),["persistent"])
        try await registry.clear(a)
        let cleared=try await registry.cookies(for:a)
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertNil(try vault.load(sourceID:a.vaultID))
    }
    func testSessionOnlyClearsPersistentPreference() async throws {
        let vault=MemoryVault(),registry=LoginRegistry(vault:vault),p=try policy()
        try await registry.save([try cookie("old")],for:p,persist:true)
        try await registry.save([try cookie("new",persistent:false)],for:p,persist:false)
        XCTAssertNil(try vault.load(sourceID:p.vaultID))
        let active=try await registry.cookies(for:p)
        XCTAssertEqual(active.map(\.name),["new"])
    }
    func testBoundHTTPClientDeniesOtherOrigin() async throws {
        let registry=LoginRegistry(vault:MemoryVault()),p=try policy()
        let client=try await registry.client(for:p)
        do { _=try await client.perform(SourceRequest(url:URL(string:"https://other.test")!));XCTFail("expected denial") }
        catch NetworkError.invalidURL {}
    }
    func testAuthenticatedRequestWithoutSessionOrOtherOrigin()async throws{
        let registry=LoginRegistry(vault:MemoryVault()),p=try policy()
        do{_ = try await registry.performAuthenticated(SourceRequest(url:base.appendingPathComponent("book")),for:p);XCTFail("missing lease")}
        catch WebLoginError.denied{}
        let authorized=try registry.authorize(p)
        do{_ = try await registry.performAuthenticated(SourceRequest(url:base.appendingPathComponent("book")),for:authorized);XCTFail("empty cookie session must fail before request")}
        catch WebLoginError.notReady{}
        do{_ = try await registry.performAuthenticated(SourceRequest(url:URL(string:"https://other.test")!),for:p);XCTFail("origin must be rejected")}
        catch WebLoginError.denied{}
    }
    private func scriptFixture()throws->SourceDocument{
        let program="""
        function loginUi(state){return {rows:[{name:'User',key:'user'}, {name:'Password',key:'password',type:'password'}, {name:'Send',type:'button',action:'send',countdown:60}, {name:'Login',type:'button',action:'submit'}]}}
        function loginAction(action,state,form){
            if(action==='send') return {state:{step:1}};
            return form.user==='ok' ? {login:{user:form.user,password:form.password},close:true} : {error:{user:'bad'}};
        }
        """
        return try XCTUnwrap(SourceCodec.decode(JSONSerialization.data(withJSONObject:["bookSourceUrl":base.absoluteString,"bookSourceName":"fixture","loginUi":"{\"version\":2}","loginUrl":program])).first)
    }
    func testLegacyLoginTemporaryFormAndCookieConfirmation()async throws{
        let script="""
        function login(){
            if(result.user !== 'fixture' || source.getLoginInfoMap().user !== 'fixture')throw Error('form');
            if(JSON.parse(source.getLoginInfo()).user !== 'fixture')throw Error('json');
        }
        function check(){if(result.user !== 'fixture')throw Error('form')}
        """
        let source=try XCTUnwrap(SourceCodec.decode(JSONSerialization.data(withJSONObject:[
            "bookSourceUrl":base.absoluteString,
            "loginUrl":script,
            "loginUi":"[{\"name\":\"user\",\"type\":\"text\"},{\"name\":\"Check\",\"type\":\"button\",\"action\":\"check()\"}]"
        ])).first)
        XCTAssertTrue(LoginFormContract.supportsScriptLogin(source))
        let policy=try LoginPolicy.session(for:source)
        let registry=LoginRegistry(vault:MemoryVault())
        let client=SourceHTTPClient(cookiesEnabled:true,loginOrigin:policy.origin)
        try await client.replaceLoginCookies([try cookie("fixture")])
        let session=try ScriptLoginSession(source:source,fixtureClient:client)
        let rows=try await session.start()
        XCTAssertEqual(rows.count,3)
        let checked=try await session.perform(action:"check()",form:["user":"fixture"])
        XCTAssertFalse(checked.pendingCookies)
        let submit=try XCTUnwrap(rows.last?.action)
        let result=try await session.perform(action:submit,form:["user":"fixture"])
        XCTAssertTrue(result.pendingCookies)
        let before=try await registry.cookies(for:policy)
        XCTAssertTrue(before.isEmpty)
        try await session.commit(to:registry,persist:false)
        let after=try await registry.cookies(for:policy)
        XCTAssertEqual(after.map(\.name),["fixture"])
    }
    func testScriptLoginPolicyAndEmptyCookieCannotCommit()async throws{
        let source=try scriptFixture()
        XCTAssertThrowsError(try LoginPolicy(source:source))
        let policy=try LoginPolicy.session(for:source)
        XCTAssertEqual(policy.origin,HTTPSOrigin(base))
        let session=try ScriptLoginSession(source:source,fixtureClient:SourceHTTPClient(cookiesEnabled:true,loginOrigin:policy.origin)),registry=LoginRegistry(vault:MemoryVault())
        let rows=try await session.start()
        XCTAssertEqual(rows.count,4)
        do{_ = try await session.perform(action:"unlisted",form:[:]);XCTFail("unlisted action")}catch{}
        do{_ = try await session.perform(action:"submit",form:["unexpected":"x"]);XCTFail("unexpected field")}catch{}
        let sent=try await session.perform(action:"send",form:[:])
        XCTAssertNotNil(sent.cooldowns["send"])
        do{_ = try await session.perform(action:"send",form:[:]);XCTFail("cooldown")}catch{}
        let result=try await session.perform(action:"submit",form:["user":"ok","password":"fixture"])
        XCTAssertTrue(result.loginRequested)
        XCTAssertFalse(result.pendingCookies)
        do{try await session.commit(to:registry,persist:false);XCTFail("empty cookie session")}catch{}
    }
    func testScriptLoginNetworkRequiresPOSTGrant()async throws{
        let program="""
        function loginUi(state){return {rows:[{name:state.accepted?'accepted':'ready',type:'label'},{name:'Submit',type:'button',action:'submit'}]}}
        function loginAction(action,state,form){const reply=java.post('/session','{}',{'Content-Type':'application/json'});return {state:JSON.parse(reply.body())}}
        """
        let source=try XCTUnwrap(SourceCodec.decode(JSONSerialization.data(withJSONObject:["bookSourceUrl":base.absoluteString,"loginUi":"{\"version\":2}","loginUrl":program])).first)
        let policy=try LoginPolicy.session(for:source)
        let client=SourceHTTPClient(cookiesEnabled:true,protocolClasses:[ScriptLoginHTTPFixture.self],loginOrigin:policy.origin)
        let session=try ScriptLoginSession(source:source,fixtureClient:client)
        _=try await session.start()
        do{_ = try await session.perform(action:"submit",form:[:]);XCTFail("POST requires permission")}catch{}
        let result=try await session.perform(action:"submit",form:[:],allowPOST:true)
        XCTAssertEqual(result.rows.first?.name,"accepted")
        XCTAssertFalse(result.pendingCookies)
    }
    func testScriptLoginRequiresConfirmationBeforeReplacingRegistry()async throws{
        let source=try scriptFixture(),policy=try LoginPolicy.session(for:source)
        let registry=LoginRegistry(vault:MemoryVault())
        try await registry.save([try cookie("old")],for:policy,persist:false)
        // Isolated host-side fixture: tests commit boundary, not HTTP cookie capture.
        let client=SourceHTTPClient(cookiesEnabled:true,loginOrigin:policy.origin)
        try await client.replaceLoginCookies([try cookie("new")])
        let session=try ScriptLoginSession(source:source,fixtureClient:client)
        _=try await session.start()
        let result=try await session.perform(action:"submit",form:["user":"ok","password":"fixture"])
        XCTAssertTrue(result.pendingCookies)
        let before=try await registry.cookies(for:policy)
        XCTAssertEqual(before.map(\.name),["old"])
        try await session.commit(to:registry,persist:false)
        let after=try await registry.cookies(for:policy)
        XCTAssertEqual(after.map(\.name),["new"])
    }
    func testImportedRatePolicy() throws {
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://books.example.test","loginUrl":"/login","concurrentRate":"1/1500"}"#.utf8))[0]
        let value=try LoginPolicy(source:source)
        XCTAssertEqual(value.rate?.count,1)
        XCTAssertEqual(value.rate?.milliseconds,1500)
        XCTAssertEqual(try policy().rate?.count,2)
    }
    @MainActor func testContentRuleCompilation() async throws {
        let p=try policy(),identifier="reader-test-"+UUID().uuidString
        let json=try p.contentRules()
        let list:WKContentRuleList=try await withCheckedThrowingContinuation { c in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier:identifier,encodedContentRuleList:json) { rule,error in
                if let rule { c.resume(returning:rule) }
                else { c.resume(throwing:error ?? WebLoginError.ruleCompilation) }
            }
        }
        XCTAssertEqual(list.identifier,identifier)
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier:identifier) { _ in }
    }
}
