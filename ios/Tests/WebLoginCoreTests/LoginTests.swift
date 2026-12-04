import XCTest
import Foundation
import WebKit
import NetworkCore
import SourceCore
import WebLoginCore

private final class MemoryVault:CookieVault,@unchecked Sendable {
    private let lock=NSLock()
    private var values:[String:Data]=[:]
    func load(sourceID:String)throws->Data? { lock.lock();defer{lock.unlock()};return values[sourceID] }
    func save(_ data:Data,sourceID:String)throws { lock.lock();defer{lock.unlock()};values[sourceID]=data }
    func remove(sourceID:String)throws { lock.lock();defer{lock.unlock()};values.removeValue(forKey:sourceID) }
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
        do{_ = try await registry.performAuthenticated(SourceRequest(url:base.appendingPathComponent("book")),for:p);XCTFail("empty cookie session must fail before request")}
        catch WebLoginError.notReady{}
        do{_ = try await registry.performAuthenticated(SourceRequest(url:URL(string:"https://other.test")!),for:p);XCTFail("origin must be rejected")}
        catch WebLoginError.denied{}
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
