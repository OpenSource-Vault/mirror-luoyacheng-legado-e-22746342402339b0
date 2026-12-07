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
final class ExecutionBudget: @unchecked Sendable {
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

/// Switches only at the boundary of serialized evaluations. The native
/// callback never holds the lock while invoking host code.
final class ScopeRelay:@unchecked Sendable{
    private let lock=NSLock()
    private var budget:ExecutionBudget?
    private var provider:(any ScriptUtilityProvider)?
    func set(_ budget:ExecutionBudget?,_ provider:(any ScriptUtilityProvider)?){
        lock.lock();self.budget=budget;self.provider=provider;lock.unlock()
    }
    func expired()->Bool{
        lock.lock();let current=budget;lock.unlock()
        return current?.expired() ?? true
    }
    func shouldInterrupt()->Bool{
        lock.lock();let current=budget;lock.unlock()
        return current?.shouldInterrupt() ?? false
    }
    func invoke(_ request:String)->String?{
        lock.lock();let current=budget,host=provider;lock.unlock()
        guard let current,let host,!current.expired() else{return nil}
        return host.invoke(request,control:ScriptCallControl(isCancelled:{current.expired()}))
    }
}
struct SharedVM:Sendable{
    let context:JSContext
    let relay:ScopeRelay
    let library:String
    let methods:[String]
    let memory:Int
    let hasUtilities:Bool
}
/// Single active evaluation per instance. Fresh runtime by default; optional
/// response-scoped persistent JS objects, functions and library state.
/// No std/os, native class reflection, timers, module file loader, or automatic Promise draining.
public actor ScriptRuntime {
    private var running=false
    private let sharedScope:Bool
    private var worker:SharedScopeWorker?
    private static let cryptoProgram:String?={
        guard let url=Bundle.module.url(forResource:"cryptojs.min",withExtension:"js"),let data=try? Data(contentsOf:url),data.count<=128*1024 else{return nil}
        return String(data:data,encoding:.utf8)
    }()
    public init(sharedScope:Bool=false){self.sharedScope=sharedScope}
    public func evaluate(_ source:String, limits:ScriptLimits=ScriptLimits(), utilities:(any ScriptUtilityProvider)?=nil, bindings:[String:JSONValue]=[:], library:String="") async throws -> JSONValue {
        guard !running, source.utf8.count <= 64*1024, library.utf8.count <= 256*1024, !source.contains("\0"), !library.contains("\0") else { throw ScriptFailure.limit }
        try Task.checkCancellation()
        running=true
        defer { running=false }
        let bindingData=try JSONEncoder().encode(bindings)
        let permitted:Set<String>=["result","key","page","book","chapter","source","baseUrl","title","src","nextChapterUrl","rssArticle","fromBookInfo","url","__reader_preserve_dom","index"]
        guard Set(bindings.keys).isSubset(of:permitted),bindingData.count<=512*1024 else { throw ScriptFailure.limit }
        let budget=ExecutionBudget(milliseconds:limits.milliseconds)
        if sharedScope{
            let worker:SharedScopeWorker
            if let current=self.worker{worker=current}
            else{worker=SharedScopeWorker();self.worker=worker}
            do{
                let value=try await withTaskCancellationHandler(operation:{
                    try await worker.evaluate{existing,loop in
                        try Self.execute(source,limits:limits,budget:budget,utilities:utilities,bindingData:bindingData,library:library,persistent:true,existing:existing,eventLoop:loop)
                    }
                },onCancel:{budget.cancel()})
                try Task.checkCancellation()
                return value
            }catch{
                await worker.reset()
                throw error
            }
        }
        let task=Task.detached(priority:.userInitiated){
            try Self.execute(source,limits:limits,budget:budget,utilities:utilities,bindingData:bindingData,library:library,persistent:false,existing:nil).0
        }
        return try await withTaskCancellationHandler(operation:{
            let value=try await task.value
            try Task.checkCancellation()
            return value
        },onCancel:{budget.cancel();task.cancel()})
    }
    private static func execute(_ source:String,limits:ScriptLimits,budget:ExecutionBudget,utilities:(any ScriptUtilityProvider)?,bindingData:Data,library:String,persistent:Bool,existing:SharedVM?,eventLoop:(any JSEventLoop)?=nil) throws -> (JSONValue,SharedVM?) {
        guard !budget.expired() else { throw ScriptFailure.interrupted }
        let methods=utilities?.additionalMethods ?? []
        let reusable=existing.flatMap{vm in
            vm.library==library && vm.methods==methods && vm.memory==limits.memoryBytes && vm.hasUtilities==(utilities != nil) ? vm:nil
        }
        let relay=reusable?.relay ?? ScopeRelay()
        relay.set(budget,utilities);defer{budget.disarm();relay.set(nil,nil)}
        let context:JSContext
        if let reusable{context=reusable.context}
        else{
            guard let runtime=JSRuntime(options:JSRuntimeOptions(memoryLimit:limits.memoryBytes,enableStdModules:false,enableHelpers:false,interruptHandler:{relay.shouldInterrupt()},flushJobsAfterEval:false),eventLoop:eventLoop),
                  let created=runtime.createContext() else{throw ScriptFailure.unavailable}
            context=created
        }
        do{
            if reusable==nil{
            // Install the pinned upstream CryptoJS into each isolated context.
            // Expose only a bounded random-word generator, not a system API.
            guard let crypto=Self.cryptoProgram else{throw ScriptFailure.unavailable}
            let randomModule:JSModule?=context.module("reader-crypto-random"){
                JSModuleFunction("nextWord",argc:0){ _,_,argc,_ in
                    guard argc==0,!relay.expired() else{return JSError.interrupted}
                    return String(Int32.random(in:Int32.min...Int32.max))
                }
            }
            guard randomModule != nil else{throw ScriptFailure.unavailable}
            try context.evaluate(crypto,options:EvalOptions(filename:"cryptojs.min.js"))
            try context.evaluate(Self.cryptoBootstrap,options:EvalOptions(type:.module,filename:"reader-crypto.js"))
            if utilities != nil {
                let module:JSModule?=context.module("reader-pure-utils") {
                    JSModuleFunction("invoke",argc:1) { ctx,_,argc,argv in
                        guard !relay.expired(),argc==1,let argv,
                              let value=JSValue(ctx,value:argv[0]),value.isString,
                              let request=value.string,request.utf8.count <= 512*1024 else { return JSError.exception("Utility argument limit") }
                        guard let answer=relay.invoke(request),!relay.expired(),answer.utf8.count <= 512*1024 else { return JSError.interrupted }
                        return answer
                    }
                }
                guard module != nil else { throw ScriptFailure.unavailable }
                let methodData=try JSONEncoder().encode(methods)
                guard methodData.count<=4096 else { throw ScriptFailure.limit }
                context.setGlobalProperty(name:"__reader_methods",value:String(decoding:methodData,as:UTF8.self))
                // Native module setup executes only bundled code.
                try context.evaluate(Self.bridge,options:EvalOptions(type:.module,filename:"reader-bridge.js"))
            }
            }
            // Trusted module registration is not interruptible. On a reused
            // context even a global setter may execute user code, so arm before
            // touching any bindings or re-entering JS.
            guard !budget.expired() else{throw ScriptFailure.interrupted}
            budget.arm()
            context.setGlobalProperty(name:"__reader_bindings",value:String(decoding:bindingData,as:UTF8.self))
            try context.evaluate(Self.bindingsBootstrap)
            if persistent,reusable==nil,!library.isEmpty{
                try context.evaluate(library,options:EvalOptions(filename:"reader-library.js"))
            }
            context.setGlobalProperty(name:"__reader_source",value:persistent || library.isEmpty ? source : library + "\n;\n" + source)
            let result=try context.evaluate(Self.wrapper,options:EvalOptions(filename:"reader-evaluate.js"))
            budget.disarm()
            guard !budget.expired() else { throw ScriptFailure.interrupted }
            guard result.isString,let output=result.string,output.utf8.count <= 512*1024 else { throw ScriptFailure.invalidResult }
            let value=try JSONDecoder().decode(JSONValue.self,from:Data(output.utf8))
            let vm=persistent ? SharedVM(context:context,relay:relay,library:library,methods:methods,memory:limits.memoryBytes,hasUtilities:utilities != nil):nil
            return (value,vm)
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
      const names=['result','key','page','book','chapter','source','baseUrl','title','src','nextChapterUrl','rssArticle','fromBookInfo','url','__reader_preserve_dom','index'];
      for (const name of names) {
        if (Object.prototype.hasOwnProperty.call(bindings,name))
          Object.defineProperty(globalThis,name,{value:(name==='result'||name==='src') && bindings.__reader_preserve_dom===true && typeof globalThis.__reader_dom_hydrate==='function' ? globalThis.__reader_dom_hydrate(bindings[name]):bindings[name],writable:true,configurable:true});
        else if (Object.prototype.hasOwnProperty.call(globalThis,name))
          delete globalThis[name];
      }
      if (typeof java !== 'undefined' && typeof java.cacheGet === 'function' && typeof cache === 'undefined') {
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
        if (typeof java.getLoginInfoMap === 'function' && typeof java.getLoginInfo === 'function') {
          Object.defineProperties(source,{
            getLoginInfoMap:{value:()=>java.getLoginInfoMap()},
            getLoginInfo:{value:()=>java.getLoginInfo()}
          });
        }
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
      const exported=globalThis.__reader_preserve_dom===true && typeof globalThis.__reader_dom_export==='function' ? globalThis.__reader_dom_export(result):result;
      const output = serialize(exported);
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
    const names = ['strToBytes','bytesToStr','base64Encode','base64Decode','base64DecodeToByteArray','hexEncodeToString','hexDecodeToString','hexDecodeToByteArray','getZipByteArrayContent','getZipStringContent','log','encodeURI','t2s','s2t','timeFormat','timeFormatUTC','toNumChapter','randomUUID','md5Encode','sha256','toURL','md5Encode16','digestHex','digestBase64Str','HMacHex','HMacBase64','base64EncodeBytes','base64DecodeBytes','digestBytes'];
    const extra = parse(globalThis.__reader_methods); delete globalThis.__reader_methods;
    const tools = Object.create(null);
    const hasDOM = extra.includes('__domParse');
    const handles = new WeakMap();
    const mapView = raw => {
        const value=Object.assign(Object.create(null),raw);
        const keys=Object.keys(value);
        // Preserve ordinary property/JSON access. Java read-only methods are
        // non-enumerable, and cannot override a response header of that name.
        const methods={get:k=>Object.prototype.hasOwnProperty.call(raw,String(k))?raw[String(k)]:null,
            size:()=>keys.length,isEmpty:()=>keys.length===0,containsKey:k=>Object.prototype.hasOwnProperty.call(raw,String(k)),
            containsValue:v=>keys.some(k=>raw[k]===v),
            values:()=>listView(keys.map(k=>raw[k])),
            keySet:()=>listView(keys.slice())};
        for(const k of Object.keys(methods)) if(!Object.prototype.hasOwnProperty.call(value,k))
            Object.defineProperty(value,k,{value:methods[k]});
        return Object.freeze(value);
    };
    const listView = a => {
        Object.defineProperties(a,{
            get:{value:i=>{if(!Number.isSafeInteger(i)||i<0||i>=a.length)throw new RangeError('LIST_INDEX');return a[i];}},
            size:{value:()=>a.length},
            isEmpty:{value:()=>a.length===0},
            contains:{value:v=>a.includes(v)},
            indexOf:{value:v=>Array.prototype.indexOf.call(a,v)},
            lastIndexOf:{value:v=>Array.prototype.lastIndexOf.call(a,v)},
            subList:{value:(from,to)=>{if(!Number.isSafeInteger(from)||!Number.isSafeInteger(to)||from<0||to<from||to>a.length)throw new RangeError('LIST_INDEX');return listView(a.slice(from,to));}},
            toArray:{value:()=>a.slice()},
            first:{value:()=>a[0]??null},
            last:{value:()=>a[a.length-1]??null},
            eachText:{value:()=>listView(a.map(x=>typeof x?.text==='function'?x.text():String(x)))},
            text:{value:()=>a.map(x=>typeof x?.text==='function'?x.text():String(x)).filter(Boolean).join(' ')},
            attr:{value:k=>{for(const x of a){if(typeof x?.hasAttr==='function'&&x.hasAttr(k))return x.attr(k);}return '';}}
        });
        return a;
    };
    const wrapDOM = value => {
        if(Array.isArray(value))return listView(value.map(wrapDOM));
        if(value===null||typeof value!=='object'||typeof value.__readerDOM!=='string')return value;
        const token=value.__readerDOM;
        const target=Object.create(null);
        const methods=['select','selectFirst','text','ownText','html','outerHtml','attr','absUrl','hasAttr','children','parent','nextElementSibling','previousElementSibling','tagName','id','className','body','head','title','toString'];
        for(const name of methods)Object.defineProperty(target,name,{value:(...args)=>wrapDOM(call('__domInvoke',[token,name,...args]))});
        Object.defineProperty(target,'toJSON',{value:()=>target.outerHtml()});
        Object.defineProperty(target,Symbol.toPrimitive,{value:()=>target.outerHtml()});
        const proxy=new Proxy(Object.freeze(target),{get:(obj,name)=>{
            if(name==='then'||typeof name==='symbol'||Object.prototype.hasOwnProperty.call(obj,name))return obj[name];
            throw new Error('DOM_UNSUPPORTED:'+String(name));
        }});
        handles.set(proxy,token);
        return proxy;
    };
    if(hasDOM){
        Object.defineProperty(globalThis,'__reader_dom_hydrate',{value:wrapDOM,writable:false,configurable:false});
        const exportDOM=(value,depth=0)=>{
            if(depth>32)throw new RangeError('DOM_RESULT_DEPTH');
            if(value && typeof value==='object' && handles.has(value))return {__readerDOM:handles.get(value)};
            if(Array.isArray(value))return value.map(x=>exportDOM(x,depth+1));
            return value;
        };
        Object.defineProperty(globalThis,'__reader_dom_export',{value:exportDOM,writable:false,configurable:false});
        const Jsoup=Object.freeze({parse:(...args)=>wrapDOM(call('__domParse',args))});
        Object.defineProperty(globalThis,'org',{value:Object.freeze({jsoup:Object.freeze({Jsoup})}),writable:false,configurable:false});
        Object.defineProperty(globalThis,'Jsoup',{value:Jsoup,writable:false,configurable:false});
    }
    const wrap = r => Object.freeze({body:()=>r.body,code:()=>r.code,statusCode:()=>r.code,url:()=>r.url,
        message:()=>r.message,headers:()=>mapView(r.headers),header:k=>r.headers[String(k).toLowerCase()] ?? null,
        isSuccessful:()=>r.code>=200&&r.code<300});
    for (const name of [...new Set([...names,...extra])].filter(x=>!x.startsWith('__dom'))) Object.defineProperty(tools, name, {value:(...args)=>{
        if(hasDOM && (name==='getString'||name==='getStringList')){
            const node=args[1] && handles.has(args[1]) ? args[1]:((args.length===1||args[1]===null||typeof args[1]==='boolean') && typeof src!=='undefined' && src && handles.has(src) ? src:null);
            if(node){
                const single=name==='getString';
                if(args[0]===null||args[0]==='')return single?'':null;
                const method=single&&args.length===2&&args[1]===false?'__domReadRuleRaw':'__domReadRule';
                return wrapDOM(call(method,[handles.get(node),args[0],single,args[2]===true]));
            }
        }
        // Existing JSON and legacy selector results keep their original shape.
        // Simple explicit CSS node selection may return live DOM handles.
        if(hasDOM && (name==='getElement'||name==='getElements') && args.length===1 &&
            typeof args[0]==='string' && /^@css:/i.test(args[0]) &&
            !args[0].slice(5).includes('@') && !args[0].includes('&&') && !args[0].includes('||') && !args[0].includes('%%')){
            return wrapDOM(call('__domSelectRule',[args[0].slice(5),name==='getElement']));
        }
        const value=call(name,args);
        if (name==='ajaxAll' || name==='ajaxTestAll') return listView(value.map(wrap));
        if (['connect','head','post'].includes(name) || (name==='get' && args.length>=2)) return wrap(value);
        if(Array.isArray(value))return listView(value);
        return value;
    },enumerable:true});
    // Allowlisted Java-shaped value objects. No reflection, class loading, IO,
    // network methods, native object handles or access to the host Java VM.
    const maxItems=8192, maxBytes=65536;
    const boundedBytes=v=>{
        if(!Array.isArray(v)||v.length>maxBytes||v.some(x=>!Number.isInteger(x)||x< -128||x>255))throw new RangeError('JAVA_BYTES');
        return v.map(x=>(x<<24)>>24);
    };
    const index=(i,n,end=false)=>{
        if(!Number.isSafeInteger(i)||i<0||i>n||(!end&&i===n))throw new RangeError('JAVA_INDEX');
        return i;
    };
    class JavaString {
        constructor(value='',charset='UTF-8'){this.value=Array.isArray(value)?call('bytesToStr',[boundedBytes(value),String(charset)]):String(value);}
        toString(){return this.value;}
        valueOf(){return this.value;}
        toJSON(){return this.value;}
        getBytes(charset='UTF-8'){return listView(call('strToBytes',[this.value,String(charset)]));}
        length(){return this.value.length;}
        isEmpty(){return !this.value.length;}
        equals(v){return this.value===String(v);}
        equalsIgnoreCase(v){return this.value.toLowerCase()===String(v).toLowerCase();}
        contains(v){return this.value.includes(String(v));}
        startsWith(v){return this.value.startsWith(String(v));}
        endsWith(v){return this.value.endsWith(String(v));}
        trim(){return new JavaString(this.value.trim());}
        toLowerCase(){return new JavaString(this.value.toLowerCase());}
        toUpperCase(){return new JavaString(this.value.toUpperCase());}
        substring(a,b=this.value.length){index(a,this.value.length,true);index(b,this.value.length,true);if(a>b)throw new RangeError('JAVA_INDEX');return new JavaString(this.value.slice(a,b));}
        charAt(i){return this.value[index(i,this.value.length)];}
        static valueOf(v){return new JavaString(v);}
    }
    class JavaList extends Array {
        static get [Symbol.species](){return Array;}
        constructor(values){
            super();
            if(values!==undefined && typeof values!=='number'){
                if(!Array.isArray(values)||values.length>maxItems)throw new RangeError('JAVA_LIST');
                for(const v of values)this.push(v);
            }else if(values!==undefined&&(!Number.isInteger(values)||values<0||values>maxItems))throw new RangeError('JAVA_LIST');
        }
        add(a,b){if(this.length>=maxItems)throw new RangeError('JAVA_LIST');if(arguments.length===1){this.push(a);return true;}this.splice(index(a,this.length,true),0,b);}
        addAll(a){if(!Array.isArray(a)||this.length+a.length>maxItems)throw new RangeError('JAVA_LIST');const items=Array.from(a);for(const v of items)this.push(v);return items.length>0;}
        get(i){return this[index(i,this.length)];}
        set(i,v){i=index(i,this.length);const old=this[i];this[i]=v;return old;}
        size(){return this.length;}
        isEmpty(){return !this.length;}
        contains(v){return this.includes(v);}
        remove(v){if(Number.isInteger(v))return this.splice(index(v,this.length),1)[0];const i=this.indexOf(v);if(i<0)return false;this.splice(i,1);return true;}
        clear(){this.length=0;}
        toArray(){return Array.from(this);}
        subList(a,b){index(a,this.length,true);index(b,this.length,true);if(a>b)throw new RangeError('JAVA_INDEX');return new JavaList(this.slice(a,b));}
    }
    const mapStorage=new WeakMap();
    class JavaMap {
        constructor(){mapStorage.set(this,new Map());}
        put(k,v){const m=mapStorage.get(this);if(!m.has(k)&&m.size>=maxItems)throw new RangeError('JAVA_MAP');const old=m.has(k)?m.get(k):null;m.set(k,v);return old;}
        get(k){const m=mapStorage.get(this);return m.has(k)?m.get(k):null;}
        containsKey(k){return mapStorage.get(this).has(k);}
        containsValue(v){return Array.from(mapStorage.get(this).values()).includes(v);}
        remove(k){const v=this.get(k);mapStorage.get(this).delete(k);return v;}
        size(){return mapStorage.get(this).size;}
        isEmpty(){return !this.size();}
        clear(){mapStorage.get(this).clear();}
        keySet(){return new JavaList(Array.from(mapStorage.get(this).keys()));}
        values(){return new JavaList(Array.from(mapStorage.get(this).values()));}
        toJSON(){const out=Object.create(null);for(const [k,v] of mapStorage.get(this))out[String(k)]=v;return out;}
    }
    const base64Mode=(flags)=>Object.freeze({
        encodeToString:bytes=>call('base64EncodeBytes',[boundedBytes(bytes),flags]),
        encode:bytes=>listView(call('strToBytes',[call('base64EncodeBytes',[boundedBytes(bytes),flags])])),
        decode:value=>listView(call('base64DecodeBytes',[Array.isArray(value)?call('bytesToStr',[boundedBytes(value)]):String(value),flags]))
    });
    const Base64=Object.freeze({getEncoder:()=>base64Mode(2),getUrlEncoder:()=>base64Mode(10),
        getDecoder:()=>base64Mode(2),getUrlDecoder:()=>base64Mode(10)});
    class MessageDigest {
        constructor(algorithm){this.algorithm=String(algorithm);this.reset();}
        static getInstance(algorithm){return new MessageDigest(algorithm);}
        update(bytes,offset=0,length=undefined){
            const input=typeof bytes==='number'?boundedBytes([bytes]):boundedBytes(bytes);
            const count=length===undefined?input.length-offset:length;
            if(!Number.isInteger(count)||count<0||!Number.isInteger(offset)||offset<0||offset+count>input.length||this.buffer.length+count>maxBytes)throw new RangeError('JAVA_DIGEST');
            for(let i=offset;i<offset+count;i++)this.buffer.push(input[i]);
        }
        digest(bytes){if(bytes!==undefined)this.update(bytes);const result=call('digestBytes',[boundedBytes(this.buffer),this.algorithm]);this.reset();return listView(result);}
        reset(){this.buffer=[];}
    }
    // Pure arithmetic compatibility, bounded to 4096 bits per public value.
    const bigStorage=new WeakMap(), maxBits=4096;
    const checkBig=v=>{if(typeof v!=='bigint'||v.toString(2).replace('-','').length>maxBits)throw new RangeError('JAVA_BIGINT_LIMIT');return v;};
    const getBig=v=>{if(!bigStorage.has(v))throw new TypeError('JAVA_BIGINT');return bigStorage.get(v);};
    const parseBig=(value,radix)=>{
        if(!Number.isInteger(radix)||radix<2||radix>36)throw new RangeError('JAVA_RADIX');
        let t=String(value).toLowerCase(),negative=t.startsWith('-');
        if(negative||t.startsWith('+'))t=t.slice(1);
        if(!t.length||t.length>maxBits)throw new RangeError('JAVA_BIGINT_INPUT');
        let v=0n;
        for(const c of t){const d='0123456789abcdefghijklmnopqrstuvwxyz'.indexOf(c);if(d<0||d>=radix)throw new RangeError('JAVA_BIGINT_DIGIT');v=checkBig(v*BigInt(radix)+BigInt(d));}
        return negative?-v:v;
    };
    const fromBytes=(bytes,signed)=>{
        const input=boundedBytes(bytes);
        if(!input.length||input.length>513)throw new RangeError('JAVA_BIGINT_BYTES');
        let v=0n;for(const b of input)v=(v<<8n)|BigInt(b&255);
        if(signed&&(input[0]&128))v-=1n<<BigInt(input.length*8);
        return checkBig(v);
    };
    const randomBytes=n=>{
        if(!Number.isSafeInteger(n)||n<0||n>maxBytes)throw new RangeError('JAVA_RANDOM');
        const words=CryptoJS.lib.WordArray.random(n).words;
        const out=[];for(let i=0;i<n;i++)out.push((words[i>>>2]<<(8*(i%4)))>>24);
        return out;
    };
    class SecureRandom{
        generateSeed(n){return listView(randomBytes(n));}
        nextBytes(bytes){const input=boundedBytes(bytes),output=randomBytes(input.length);for(let i=0;i<output.length;i++)bytes[i]=output[i];}
    }
    class BigInteger{
        constructor(a,b=undefined){
            let v;
            if(bigStorage.has(a))v=getBig(a);
            else if(typeof a==='bigint'&&b===undefined)v=a;
            else if(Array.isArray(a)&&b===undefined)v=fromBytes(a,true);
            else if(Array.isArray(b)&&[-1,0,1].includes(a)){
                v=b.length?fromBytes(b,false):0n;
                if(a===0&&v!==0n)throw new RangeError('JAVA_SIGN');
                if(a<0)v=-v;
            }else if(b instanceof SecureRandom){
                if(!Number.isSafeInteger(a)||a<0||a>maxBits)throw new RangeError('JAVA_RANDOM_BITS');
                if(a===0)v=0n;
                else{const data=randomBytes(Math.ceil(a/8));data[0]&=255>>((8-a%8)%8);v=fromBytes(data,false);}
            }else if(typeof a==='number'&&b===undefined){
                if(!Number.isSafeInteger(a))throw new RangeError('JAVA_BIGINT_NUMBER');v=BigInt(a);
            }else v=parseBig(a,b===undefined?10:b);
            bigStorage.set(this,checkBig(v));
        }
        toString(radix=10){if(!Number.isInteger(radix)||radix<2||radix>36)throw new RangeError('JAVA_RADIX');return getBig(this).toString(radix);}
        toJSON(){return this.toString();}
        static valueOf(v){return new BigInteger(v);}
        signum(){const a=getBig(this);return a<0n?-1:a>0n?1:0;}
        bitLength(){const a=getBig(this),v=a<0n?~a:a;return v===0n?0:v.toString(2).length;}
        intValue(){return Number(BigInt.asIntN(32,getBig(this)));}
        add(v){return new BigInteger(getBig(this)+getBig(v));}
        subtract(v){return new BigInteger(getBig(this)-getBig(v));}
        multiply(v){return new BigInteger(getBig(this)*getBig(v));}
        divide(v){return new BigInteger(getBig(this)/getBig(v));}
        remainder(v){return new BigInteger(getBig(this)%getBig(v));}
        negate(){return new BigInteger(-getBig(this));}
        abs(){return this.signum()<0?this.negate():this;}
        compareTo(v){const a=getBig(this),b=getBig(v);return a<b?-1:a>b?1:0;}
        equals(v){return bigStorage.has(v)&&getBig(this)===getBig(v);}
        min(v){return this.compareTo(v)<=0?this:v;}
        max(v){return this.compareTo(v)>=0?this:v;}
        mod(v){const m=getBig(v);if(m<=0n)throw new RangeError('JAVA_MODULUS');const r=getBig(this)%m;return new BigInteger(r<0n?r+m:r);}
        modPow(exponent,modulus){
            let e=getBig(exponent),m=getBig(modulus);
            if(e<0n||m<=0n)throw new RangeError('JAVA_MODPOW');
            let a=getBig(this)%m;if(a<0n)a+=m;let result=1n%m;
            while(e>0n){if(e&1n)result=(result*a)%m;e>>=1n;if(e>0n)a=(a*a)%m;}
            return new BigInteger(result);
        }
        and(v){return new BigInteger(getBig(this)&getBig(v));}
        or(v){return new BigInteger(getBig(this)|getBig(v));}
        xor(v){return new BigInteger(getBig(this)^getBig(v));}
        not(){return new BigInteger(~getBig(this));}
        shiftLeft(n){if(!Number.isSafeInteger(n)||Math.abs(n)>maxBits)throw new RangeError('JAVA_SHIFT');return new BigInteger(getBig(this)<<BigInt(n));}
        shiftRight(n){if(!Number.isSafeInteger(n)||Math.abs(n)>maxBits)throw new RangeError('JAVA_SHIFT');return new BigInteger(getBig(this)>>BigInt(n));}
        testBit(n){if(!Number.isSafeInteger(n)||n<0||n>maxBits)throw new RangeError('JAVA_BIT');return ((getBig(this)>>BigInt(n))&1n)===1n;}
        toByteArray(){
            let a=getBig(this);const out=[];
            do{const byte=Number(a&255n);out.push(byte>=128?byte-256:byte);a>>=8n;}
            while(!((a===0n&&out[out.length-1]>=0)||(a===-1n&&out[out.length-1]<0)));
            return listView(out.reverse());
        }
    }
    Object.defineProperties(BigInteger,{ZERO:{value:new BigInteger(0n)},ONE:{value:new BigInteger(1n)},TEN:{value:new BigInteger(10n)}});
    // AES uses the existing bundled CryptoJS, not a new native crypto bridge.
    // Explicit transformation/key/IV only; no RSA, providers, file or network I/O.
    const keyStorage=new WeakMap(),ivStorage=new WeakMap(),cipherStorage=new WeakMap();
    class SecretKeySpec{
        constructor(bytes,algorithm){if(String(algorithm).toUpperCase()!=='AES')throw new RangeError('JAVA_KEY_ALGORITHM');const key=boundedBytes(bytes);if(![16,24,32].includes(key.length))throw new RangeError('JAVA_KEY_SIZE');keyStorage.set(this,key);}
        getEncoded(){return listView(keyStorage.get(this).slice());}
        getAlgorithm(){return 'AES';}
    }
    class IvParameterSpec{
        constructor(bytes){const iv=boundedBytes(bytes);if(iv.length!==16)throw new RangeError('JAVA_IV_SIZE');ivStorage.set(this,iv);}
        getIV(){return listView(ivStorage.get(this).slice());}
    }
    const toWordArray=bytes=>{
        const words=[];for(let i=0;i<bytes.length;i++)words[i>>>2]=(words[i>>>2]||0)|((bytes[i]&255)<<(24-8*(i%4)));
        return CryptoJS.lib.WordArray.create(words,bytes.length);
    };
    const fromWordArray=value=>{
        if(!Number.isInteger(value.sigBytes)||value.sigBytes<0||value.sigBytes>maxBytes+16)throw new RangeError('JAVA_AES_RESULT');
        const bytes=[];for(let i=0;i<value.sigBytes;i++)bytes.push((value.words[i>>>2]<<(8*(i%4)))>>24);
        return bytes;
    };
    class Cipher{
        constructor(transform){
            const t=String(transform).toUpperCase()==='AES'?'AES/ECB/PKCS5PADDING':String(transform).toUpperCase();
            const p=t.split('/');
            if(p.length!==3||p[0]!=='AES'||!['CBC','ECB'].includes(p[1])||!['PKCS5PADDING','PKCS7PADDING','NOPADDING'].includes(p[2]))throw new RangeError('JAVA_CIPHER_TRANSFORM');
            cipherStorage.set(this,{mode:p[1],padding:p[2]!=='NOPADDING',key:null,iv:null,encrypt:null});
        }
        static getInstance(transform){return new Cipher(transform);}
        init(mode,key,iv=undefined){
            const state=cipherStorage.get(this);
            if(![1,2].includes(mode)||!keyStorage.has(key)||(state.mode==='CBC'?!ivStorage.has(iv):iv!==undefined&&iv!==null))throw new RangeError('JAVA_CIPHER_INIT');
            state.key=keyStorage.get(key).slice();state.iv=state.mode==='CBC'?ivStorage.get(iv).slice():null;state.encrypt=mode===1;
        }
        doFinal(input){
            const state=cipherStorage.get(this);
            if(state.key===null||state.encrypt===null)throw new RangeError('JAVA_CIPHER_INIT');
            let bytes=boundedBytes(input);
            if(state.encrypt&&state.padding){const count=16-bytes.length%16;for(let i=0;i<count;i++)bytes.push(count);}
            if(bytes.length%16||(!state.encrypt&&state.padding&&!bytes.length))throw new RangeError('JAVA_CIPHER_BLOCK');
            const options={mode:state.mode==='CBC'?CryptoJS.mode.CBC:CryptoJS.mode.ECB,padding:CryptoJS.pad.NoPadding};
            if(state.iv)options.iv=toWordArray(state.iv);
            const key=toWordArray(state.key);
            if(state.encrypt)return listView(fromWordArray(CryptoJS.AES.encrypt(toWordArray(bytes),key,options).ciphertext));
            const params=CryptoJS.lib.CipherParams.create({ciphertext:toWordArray(bytes)});
            const result=fromWordArray(CryptoJS.AES.decrypt(params,key,options));
            if(state.padding){
                const count=result[result.length-1]&255;
                if(count<1||count>16||count>result.length||result.slice(-count).some(x=>(x&255)!==count))throw new RangeError('JAVA_CIPHER_PADDING');
                result.length-=count;
            }
            return listView(result);
        }
    }
    Object.defineProperties(Cipher,{ENCRYPT_MODE:{value:1},DECRYPT_MODE:{value:2}});
    const crypto=Object.freeze({Cipher,spec:Object.freeze({SecretKeySpec,IvParameterSpec})});
    const javax=Object.freeze({crypto});
    const lang=Object.freeze({String:JavaString,System:Object.freeze({currentTimeMillis:()=>Date.now()})});
    const util=Object.freeze({ArrayList:JavaList,HashMap:JavaMap,LinkedHashMap:JavaMap,Arrays:Object.freeze({asList:(...v)=>new JavaList(v.length===1&&Array.isArray(v[0])?v[0]:v)}),Base64});
    const security=Object.freeze({MessageDigest,SecureRandom});
    const javaClasses=Object.freeze({lang,util,security,math:Object.freeze({BigInteger})});
    for(const [name,value] of Object.entries(javaClasses))Object.defineProperty(tools,name,{value});
    const packages=Object.freeze({java:javaClasses,javax,...(hasDOM?{org:globalThis.org}:{})});
    Object.defineProperty(globalThis,'javax',{value:javax,writable:false,configurable:false});
    Object.defineProperty(globalThis,'Packages',{value:packages,writable:false,configurable:false});
    Object.defineProperty(globalThis,'java',{value:Object.freeze(tools),writable:false,configurable:false});
    """
}
