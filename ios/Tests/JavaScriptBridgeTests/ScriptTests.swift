import XCTest
import Foundation
import JavaScriptRuntime
import JavaScriptBridge
import JavaCompat
import SigmaCore

final class ScriptTests:XCTestCase {
    func testEvaluation() async throws {
        let runtime=ScriptRuntime()
        let value=try await runtime.evaluate("({name:'阅读', count: 1+2, list:[true,null]})")
        XCTAssertEqual(value,.object(["name":.string("阅读"),"count":.integer(3),"list":.array([.bool(true),.null])]))
    }
    func testFreshScope() async throws {
        let runtime=ScriptRuntime()
        _=try await runtime.evaluate("globalThis.secret=42")
        let value=try await runtime.evaluate("typeof secret")
        XCTAssertEqual(value,.string("undefined"))
    }
    func testInterruptAndRecovery() async throws {
        let runtime=ScriptRuntime()
        do {
            _=try await runtime.evaluate("while(true){}",limits:ScriptLimits(milliseconds:100))
            XCTFail("expected interrupt")
        } catch ScriptFailure.interrupted {}
        let result=try await runtime.evaluate("2+2")
        XCTAssertEqual(result,.integer(4))
    }
    func testNoPrivilegedGlobals() async throws {
        let value=try await ScriptRuntime().evaluate("[typeof std,typeof os,typeof fetch,typeof require,typeof setTimeout,typeof Worker]",utilities:JavaUtilityBridge())
        XCTAssertEqual(value,.array(Array(repeating:.string("undefined"),count:6)))
    }
    func testJavaBridge() async throws {
        let runtime=ScriptRuntime()
        let value=try await runtime.evaluate(#"[java.base64Decode(java.base64Encode("中文")),java.hexEncodeToString("abc"),java.encodeURI("a &中"),java.bytesToStr(java.strToBytes("阅读"))]"#,utilities:JavaUtilityBridge())
        XCTAssertEqual(value,.array([.string("中文"),.string("616263"),.string("a+%26%E4%B8%AD"),.string("阅读")]))
    }
    func testJavaURLContract()async throws{
        let value=try await ScriptRuntime().evaluate(#"java.toURL('../book?q=a+b&q=%E4%B8%AD&flag&x=1%2F2','https://example.test:443/a/page')"#,utilities:JavaUtilityBridge())
        XCTAssertEqual(value,.object(["host":.string("example.test"),"origin":.string("https://example.test:443"),"pathname":.string("/book"),"searchParams":.object(["q":.string("中"),"x":.string("1/2")])]))
        XCTAssertThrowsError(try JavaUtilities.urlFields("file:///tmp/x"))
        XCTAssertThrowsError(try JavaUtilities.urlFields("https://user:pass@example.test"))
        XCTAssertNil(try JavaUtilities.urlFields("https://example.test").searchParams)
    }
    func testErrorsAndPromise() async throws {
        let runtime=ScriptRuntime()
        for script in ["throw new Error('test')","Promise.resolve(1)","java.ajax('https://example.test')","java.hexDecodeToString('zzz')"] {
            do { _=try await runtime.evaluate(script,utilities:JavaUtilityBridge()); XCTFail("expected failure: \(script)") }
            catch {}
        }
    }
    func testUtilityVectors() throws {
        XCTAssertEqual(try JavaUtilities.base64Encode("a"),"YQ==")
        XCTAssertEqual(try JavaUtilities.base64Encode("a",flags:3),"YQ")
        XCTAssertEqual(try JavaUtilities.text(JavaUtilities.base64Bytes("YQ")),"a")
        XCTAssertEqual(try JavaUtilities.formEncode("a b+*~"),"a+b%2B*%7E")
        XCTAssertEqual(try JavaUtilities.convertChinese("閱讀",simplified:true),"阅读")
        XCTAssertEqual(try JavaUtilities.formatTime(0,pattern:"yyyy-MM-dd HH:mm",offsetMilliseconds:28_800_000),"1970-01-01 08:00")
        XCTAssertEqual(try JavaUtilities.md5("abc"),"900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(try JavaUtilities.sha256("abc"),"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertThrowsError(try JavaUtilities.unhex("abc"))
        XCTAssertThrowsError(try JavaUtilities.base64Bytes("!"))
    }
    func testSourceLimit() async throws {
        do { _=try await ScriptRuntime().evaluate(String(repeating:"x",count:65537)); XCTFail("expected limit") }
        catch ScriptFailure.limit {}
    }
}
