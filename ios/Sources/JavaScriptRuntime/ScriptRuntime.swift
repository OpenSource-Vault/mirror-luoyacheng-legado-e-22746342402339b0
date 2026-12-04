// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import QuickJS
import SigmaCore

public enum ScriptFailure: Error, Equatable, LocalizedError {
    case limit, interrupted, unavailable, invalidResult, exception(String)
    public var errorDescription:String? {
        switch self {
        case .limit:return "脚本或数据超过限制"
        case .interrupted:return "脚本执行已中断"
        case .unavailable:return "脚本运行时初始化失败"
        case .invalidResult:return "脚本返回值不是受支持的 JSON 值"
        case .exception(let message):return message
        }
    }
}
public struct ScriptLimits: Sendable {
    public let milliseconds:Int
    public let memoryBytes:Int
    public init(milliseconds:Int=1000,memoryBytes:Int=16*1024*1024) {
        self.milliseconds=min(3000,max(50,milliseconds))
        self.memoryBytes=min(32*1024*1024,max(4*1024*1024,memoryBytes))
    }
}
public protocol ScriptUtilityProvider: Sendable {
    /// JSON envelope string, with no platform handles or credentials.
    func invoke(_ request:String) -> String
}
private final class ExecutionBudget: @unchecked Sendable {
    private let lock=NSLock()
    private let deadline:UInt64
    private var stopped=false
    init(milliseconds:Int) { deadline=DispatchTime.now().uptimeNanoseconds+UInt64(milliseconds)*1_000_000 }
    func cancel() { lock.lock(); stopped=true; lock.unlock() }
    func expired() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped || DispatchTime.now().uptimeNanoseconds >= deadline
    }
}

/// Single active evaluation per instance; fresh runtime/context every call.
/// No std/os, native class reflection, timers, module file loader, or automatic Promise draining.
public actor ScriptRuntime {
    private var running=false
    public init() {}
    public func evaluate(_ source:String, limits:ScriptLimits=ScriptLimits(), utilities:(any ScriptUtilityProvider)?=nil) async throws -> JSONValue {
        guard !running, source.utf8.count <= 64*1024, !source.contains("\0") else { throw ScriptFailure.limit }
        try Task.checkCancellation()
        running=true
        defer { running=false }
        let budget=ExecutionBudget(milliseconds:limits.milliseconds)
        let task=Task.detached(priority:.userInitiated) {
            try Self.execute(source,limits:limits,budget:budget,utilities:utilities)
        }
        return try await withTaskCancellationHandler(operation:{
            let value = try await task.value
            try Task.checkCancellation()
            return value
        },onCancel:{budget.cancel();task.cancel()})
    }
    private static func execute(_ source:String,limits:ScriptLimits,budget:ExecutionBudget,utilities:(any ScriptUtilityProvider)?) throws -> JSONValue {
        guard !budget.expired() else { throw ScriptFailure.interrupted }
        guard let runtime=JSRuntime(options:JSRuntimeOptions(memoryLimit:limits.memoryBytes,enableStdModules:false,enableHelpers:false,interruptHandler:{budget.expired()},flushJobsAfterEval:false)),
              let context=runtime.createContext() else { throw ScriptFailure.unavailable }
        do {
            if let utilities {
                let module:JSModule?=context.module("reader-pure-utils") {
                    JSModuleFunction("invoke",argc:1) { ctx,_,argc,argv in
                        guard !budget.expired(),argc==1,let argv,
                              let value=JSValue(ctx,value:argv[0]),value.isString,
                              let request=value.string,request.utf8.count <= 512*1024 else { return JSError.exception("Utility argument limit") }
                        let answer=utilities.invoke(request)
                        guard !budget.expired(),answer.utf8.count <= 512*1024 else { return JSError.interrupted }
                        return answer
                    }
                }
                guard module != nil else { throw ScriptFailure.unavailable }
                // Native module setup executes only bundled code.
                try context.evaluate(Self.bridge,options:EvalOptions(type:.module,filename:"reader-bridge.js"))
            }
            context.setGlobalProperty(name:"__reader_source",value:source)
            let result=try context.evaluate(Self.wrapper,options:EvalOptions(filename:"reader-evaluate.js"))
            guard !budget.expired() else { throw ScriptFailure.interrupted }
            guard result.isString,let output=result.string,output.utf8.count <= 512*1024 else { throw ScriptFailure.invalidResult }
            return try JSONDecoder().decode(JSONValue.self,from:Data(output.utf8))
        } catch let error as ScriptFailure { throw error }
        catch let error as JSError {
            if budget.expired() || error == .interrupted { throw ScriptFailure.interrupted }
            throw ScriptFailure.exception(String(error.message.prefix(1024)))
        } catch { throw ScriptFailure.invalidResult }
    }
    private static let wrapper = """
    (() => {
      const code = globalThis.__reader_source;
      delete globalThis.__reader_source;
      const serialize = JSON.stringify;
      const result = (0, eval)(code);
      if (result === undefined) return "null";
      if (typeof result === "function" || typeof result === "symbol" ||
          typeof result === "bigint" || (result !== null && typeof result === "object" && typeof result.then === "function"))
        throw new TypeError("Unsupported script result");
      const output = serialize(result);
      if (typeof output !== "string") throw new TypeError("Invalid result");
      return output;
    })()
    """
    private static let bridge = """
    import { invoke } from 'reader-pure-utils';
    const stringify = JSON.stringify, parse = JSON.parse;
    const call = (name, args) => {
      const response = parse(invoke(stringify([name, args])));
      if (!response.ok) throw new Error(response.error);
      return response.value;
    };
    const names = ['strToBytes','bytesToStr','base64Encode','base64Decode','base64DecodeToByteArray','hexEncodeToString','hexDecodeToString','hexDecodeToByteArray','encodeURI','t2s','s2t','timeFormat','timeFormatUTC','randomUUID','md5Encode','sha256'];
    const tools = Object.create(null);
    for (const name of names) Object.defineProperty(tools, name, {value:(...args)=>call(name,args),enumerable:true});
    Object.defineProperty(globalThis,'java',{value:Object.freeze(tools),writable:false,configurable:false});
    """
}
