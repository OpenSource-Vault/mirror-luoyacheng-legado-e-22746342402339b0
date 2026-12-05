import XCTest
import Foundation
import JavaScriptRuntime
import JavaScriptBridge
import JavaCompat
import SigmaCore

final class RuntimeHardeningTests: XCTestCase {
    func testCancellationAndRecovery() async throws {
        let runtime=ScriptRuntime()
        let pending=Task { try await runtime.evaluate("while(true){}",limits:ScriptLimits(milliseconds:3000)) }
        try await Task.sleep(nanoseconds:30_000_000)
        pending.cancel()
        do { _=try await pending.value; XCTFail("expected cancellation") }
        catch ScriptFailure.interrupted {}
        catch is CancellationError {}
        let result=try await runtime.evaluate("10")
        XCTAssertEqual(result,.integer(10))
    }
    func testCancellationDuringBootstrapAndUserCode()async throws{
        let runtime=ScriptRuntime()
        for delay in [UInt64(1_000_000),10_000_000,60_000_000]{
            let task=Task{try await runtime.evaluate("while(true){}",limits:ScriptLimits(milliseconds:3000),utilities:JavaUtilityBridge())}
            try await Task.sleep(nanoseconds:delay);task.cancel()
            do{_ = try await task.value;XCTFail("expected cancellation")}catch ScriptFailure.interrupted{}catch is CancellationError{}
            let recovered=try await runtime.evaluate("6*7")
            XCTAssertEqual(recovered,.integer(42))
        }
    }
    func testSharedScopeCancellationAndLibraryReset()async throws{
        let runtime=ScriptRuntime(sharedScope:true),library="let calls=0;function next(){return ++calls}"
        let first=try await runtime.evaluate("globalThis.memo=7;next()",library:library)
        XCTAssertEqual(first,.integer(1))
        let next=try await runtime.evaluate("[next(),memo,result]",bindings:["result":.string("new")],library:library)
        XCTAssertEqual(next,.array([.integer(2),.integer(7),.string("new")]))
        let pending=Task{try await runtime.evaluate("while(true){}",limits:ScriptLimits(milliseconds:3000),library:library)}
        try await Task.sleep(nanoseconds:30_000_000);pending.cancel()
        do{_ = try await pending.value;XCTFail("expected cancellation")}catch ScriptFailure.interrupted{}catch is CancellationError{}
        let after=try await runtime.evaluate("[next(),typeof memo,typeof result]",library:library)
        XCTAssertEqual(after,.array([.integer(1),.string("undefined"),.string("undefined")]))
        let isolated=try await ScriptRuntime(sharedScope:true).evaluate("typeof memo")
        XCTAssertEqual(isolated,.string("undefined"))
        let changed=try await runtime.evaluate("typeof next",library:"let changed=1")
        XCTAssertEqual(changed,.string("undefined"))
    }
    func testSharedScopeRepeatedExecutorHops()async throws{
        let runtime=ScriptRuntime(sharedScope:true)
        let library="let counter=0;function step(){return ++counter}"
        for i in 1...80{
            let value=try await Task.detached{
                try await runtime.evaluate("step()",library:library)
            }.value
            XCTAssertEqual(value,.integer(Int64(i)))
            await Task.yield()
        }
    }
    func testMemoryLimitAndRecovery() async throws {
        let runtime=ScriptRuntime()
        do {
            _=try await runtime.evaluate("new ArrayBuffer(64*1024*1024); 1",limits:ScriptLimits(milliseconds:1000,memoryBytes:4*1024*1024))
            XCTFail("expected memory limit")
        } catch let error as ScriptFailure {
            switch error { case .exception, .interrupted: break; default:XCTFail("unexpected \(error)") }
        }
        let result=try await runtime.evaluate("6")
        XCTAssertEqual(result,.integer(6))
    }
    func testLocalTimeAndUUID() async throws {
        XCTAssertEqual(try JavaUtilities.formatLocalTime(0,zone:TimeZone(secondsFromGMT:0)!),"1970/01/01 00:00")
        let result=try await ScriptRuntime().evaluate("[java.randomUUID(),java.randomUUID()]",utilities:JavaUtilityBridge())
        guard case .array(let values)=result,values.count==2,let a=values[0].string,let b=values[1].string else { return XCTFail("invalid UUID results") }
        XCTAssertNotNil(UUID(uuidString:a))
        XCTAssertNotNil(UUID(uuidString:b))
        XCTAssertNotEqual(a,b)
        XCTAssertEqual(a,a.lowercased())
    }
    func testResultLimit() async throws {
        do { _=try await ScriptRuntime().evaluate("'x'.repeat(600000)"); XCTFail("expected output limit") }
        catch ScriptFailure.invalidResult {}
    }
}
