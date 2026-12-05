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
        self.milliseconds=min(15000,max(50,milliseconds))
        self.memoryBytes=min(32*1024*1024,max(4*1024*1024,memoryBytes))
    }
}
public protocol ScriptUtilityProvider: Sendable {
    /// JSON envelope string, with no platform handles or credentials.
    func invoke(_ request:String) -> String
    var additionalMethods:[String] { get }
    func invoke(_ request:String, control:ScriptCallControl) -> String
}
public extension ScriptUtilityProvider {
    var additionalMethods:[String] { [] }
    func invoke(_ request:String, control:ScriptCallControl) -> String { invoke(request) }
}
public struct ScriptCallControl: Sendable {
    private let check:@Sendable () -> Bool
    public init(isCancelled:@escaping @Sendable () -> Bool) { self.check=isCancelled }
    public var isCancelled:Bool { check() }
}
private final class ExecutionBudget: @unchecked Sendable {
    private let lock=NSLock()
    private let deadline:UInt64
    private var stopped=false
    private var armed=false
    // Only user-supplied code is interruptible. Interrupting a native module
    // during registration can leave a partially initialized C module.
    func arm(){lock.lock();armed=true;lock.unlock()}
    func disarm(){lock.lock();armed=false;lock.unlock()}
    func shouldInterrupt()->Bool{
        lock.lock();defer{lock.unlock()}
        return armed && (stopped || DispatchTime.now().uptimeNanoseconds>=deadline)
    }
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
    private static let cryptoProgram:String?={
        guard let url=Bundle.module.url(forResource:"cryptojs.min",withExtension:"js"),let data=try? Data(contentsOf:url),data.count<=128*1024 else{return nil}
        return String(data:data,encoding:.utf8)
    }()
    public init() {}
    public func evaluate(_ source:String, limits:ScriptLimits=ScriptLimits(), utilities:(any ScriptUtilityProvider)?=nil, bindings:[String:JSONValue]=[:], library:String="") async throws -> JSONValue {
        guard !running, source.utf8.count <= 64*1024, library.utf8.count <= 256*1024, !source.contains("\0"), !library.contains("\0") else { throw ScriptFailure.limit }
        try Task.checkCancellation()
        running=true
        defer { running=false }
        let bindingData=try JSONEncoder().encode(bindings)
        let permitted:Set<String>=["result","key","page","book","chapter","source","baseUrl","title","src","nextChapterUrl","rssArticle","fromBookInfo","url"]
        guard Set(bindings.keys).isSubset(of:permitted),bindingData.count<=512*1024 else { throw ScriptFailure.limit }
        let budget=ExecutionBudget(milliseconds:limits.milliseconds)
        let task=Task.detached(priority:.userInitiated) {
            try Self.execute(source,limits:limits,budget:budget,utilities:utilities,bindingData:bindingData,library:library)
        }
        return try await withTaskCancellationHandler(operation:{
            let value = try await task.value
            try Task.checkCancellation()
            return value
        },onCancel:{budget.cancel();task.cancel()})
    }
    private static func execute(_ source:String,limits:ScriptLimits,budget:ExecutionBudget,utilities:(any ScriptUtilityProvider)?,bindingData:Data,library:String) throws -> JSONValue {
        guard !budget.expired() else { throw ScriptFailure.interrupted }
        guard let runtime=JSRuntime(options:JSRuntimeOptions(memoryLimit:limits.memoryBytes,enableStdModules:false,enableHelpers:false,interruptHandler:{budget.shouldInterrupt()},flushJobsAfterEval:false)),
              let context=runtime.createContext() else { throw ScriptFailure.unavailable }
        do {
            // Install the pinned upstream CryptoJS into each isolated context.
            // Expose only a bounded random-word generator, not a system API.
            guard let crypto=Self.cryptoProgram else{throw ScriptFailure.unavailable}
            let randomModule:JSModule?=context.module("reader-crypto-random"){
                JSModuleFunction("nextWord",argc:0){ _,_,argc,_ in
                    guard argc==0,!budget.expired() else{return JSError.interrupted}
                    return String(Int32.random(in:Int32.min...Int32.max))
                }
            }
            guard randomModule != nil else{throw ScriptFailure.unavailable}
            try context.evaluate(crypto,options:EvalOptions(filename:"cryptojs.min.js"))
            try context.evaluate(Self.cryptoBootstrap,options:EvalOptions(type:.module,filename:"reader-crypto.js"))
            if let utilities {
                let module:JSModule?=context.module("reader-pure-utils") {
                    JSModuleFunction("invoke",argc:1) { ctx,_,argc,argv in
                        guard !budget.expired(),argc==1,let argv,
                              let value=JSValue(ctx,value:argv[0]),value.isString,
                              let request=value.string,request.utf8.count <= 512*1024 else { return JSError.exception("Utility argument limit") }
                        let answer=utilities.invoke(request,control:ScriptCallControl(isCancelled:{budget.expired()}))
                        guard !budget.expired(),answer.utf8.count <= 512*1024 else { return JSError.interrupted }
                        return answer
                    }
                }
                guard module != nil else { throw ScriptFailure.unavailable }
                let methodData=try JSONEncoder().encode(utilities.additionalMethods)
                guard methodData.count<=4096 else { throw ScriptFailure.limit }
                context.setGlobalProperty(name:"__reader_methods",value:String(decoding:methodData,as:UTF8.self))
                // Native module setup executes only bundled code.
                try context.evaluate(Self.bridge,options:EvalOptions(type:.module,filename:"reader-bridge.js"))
            }
            context.setGlobalProperty(name:"__reader_bindings",value:String(decoding:bindingData,as:UTF8.self))
            try context.evaluate(Self.bindingsBootstrap)
            guard !budget.expired() else{throw ScriptFailure.interrupted}
            context.setGlobalProperty(name:"__reader_source",value:library.isEmpty ? source : library + "\n;\n" + source)
            budget.arm()
            defer{budget.disarm()}
            let result=try context.evaluate(Self.wrapper,options:EvalOptions(filename:"reader-evaluate.js"))
            budget.disarm()
            guard !budget.expired() else { throw ScriptFailure.interrupted }
            guard result.isString,let output=result.string,output.utf8.count <= 512*1024 else { throw ScriptFailure.invalidResult }
            return try JSONDecoder().decode(JSONValue.self,from:Data(output.utf8))
        } catch let error as ScriptFailure { throw error }
        catch let error as JSError {
            if budget.expired() || error == .interrupted { throw ScriptFailure.interrupted }
            throw ScriptFailure.exception(String(error.message.prefix(1024)))
        } catch { throw ScriptFailure.invalidResult }
    }
    private static let cryptoBootstrap = """
    import { nextWord } from 'reader-crypto-random';
    const wordArray=globalThis.CryptoJS.lib.WordArray;
    const create=wordArray.create.bind(wordArray);
    let remaining=256*1024;
    Object.defineProperty(wordArray,'random',{value:n=>{
        if (!Number.isSafeInteger(n) || n<0 || n>remaining) throw new RangeError('Random byte limit');
        remaining-=n;
        const words=[];
        for(let i=0;i<n;i+=4) words.push(Number(nextWord()));
        return create(words,n);
    },writable:false,configurable:false});
    """
    private static let bindingsBootstrap = """
    (() => {
      const bindings=JSON.parse(globalThis.__reader_bindings);
      delete globalThis.__reader_bindings;
      const names=['result','key','page','book','chapter','source','baseUrl','title','src','nextChapterUrl','rssArticle','fromBookInfo','url'];
      for (const name of names) {
        if (Object.prototype.hasOwnProperty.call(bindings,name))
          Object.defineProperty(globalThis,name,{value:bindings[name],writable:true,configurable:true});
        else if (Object.prototype.hasOwnProperty.call(globalThis,name))
          delete globalThis[name];
      }
      if (typeof java !== 'undefined' && typeof java.cacheGet === 'function') {
        Object.defineProperty(globalThis,'cache',{value:Object.freeze({
          get:(key)=>java.cacheGet(String(key)),
          put:(key,value,ttl=0)=>java.cachePut(String(key),String(value),ttl),
          delete:key=>java.cacheDelete(String(key))
        }),writable:false,configurable:false});
      }
      if (typeof java !== 'undefined' && typeof java.get === 'function' && typeof source !== 'undefined' && source && typeof source === 'object') {
        Object.defineProperties(source,{
          get:{value:k=>java.getSourceVariable(k)},
          put:{value:(k,v)=>java.putSourceVariable(k,v)},
          getVariable:{value:()=>java.getVariable()},
          putVariable:{value:v=>java.putVariable(v===undefined?null:v)},
          setVariable:{value:v=>java.putVariable(v===undefined?null:v)},
          getKey:{value:()=>source.bookSourceUrl ?? source.sourceUrl ?? ''}
        });
      }
    })()
    """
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
    const names = ['strToBytes','bytesToStr','base64Encode','base64Decode','base64DecodeToByteArray','hexEncodeToString','hexDecodeToString','hexDecodeToByteArray','encodeURI','t2s','s2t','timeFormat','timeFormatUTC','randomUUID','md5Encode','sha256','toURL','md5Encode16','digestHex','digestBase64Str','HMacHex','HMacBase64'];
    const extra = parse(globalThis.__reader_methods); delete globalThis.__reader_methods;
    const tools = Object.create(null);
    const wrap = r => Object.freeze({body:()=>r.body,code:()=>r.code,statusCode:()=>r.code,url:()=>r.url,
        message:()=>r.message,headers:()=>r.headers,header:k=>r.headers[String(k).toLowerCase()] ?? null,
        isSuccessful:()=>r.code>=200&&r.code<300});
    for (const name of [...new Set([...names,...extra])]) Object.defineProperty(tools, name, {value:(...args)=>{
        const value=call(name,args);
        if (name==='ajaxAll') return value.map(wrap);
        if (['connect','head','post'].includes(name) || (name==='get' && args.length>=2)) return wrap(value);
        return value;
    },enumerable:true});
    Object.defineProperty(globalThis,'java',{value:Object.freeze(tools),writable:false,configurable:false});
    """
}
