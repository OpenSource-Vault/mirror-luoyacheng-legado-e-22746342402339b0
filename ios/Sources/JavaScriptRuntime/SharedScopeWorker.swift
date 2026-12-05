// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import QuickJS
import SigmaCore

/// QuickJS records its stack top at runtime creation. A serial dispatch queue
/// alone can migrate between OS threads. Keep shared contexts and all their
/// synchronous host calls and destruction on the same private worker thread.
final class SharedScopeWorker:@unchecked Sendable{
    private final class State:@unchecked Sendable{
        typealias Job=(inout SharedVM?)->Void
        let condition=NSCondition()
        let marker="reader.js."+UUID().uuidString
        var pending:[Job]=[]
        var stopping=false
        private var vm:SharedVM?
        func enqueue(_ work:@escaping Job){
            condition.lock();pending.append(work);condition.signal();condition.unlock()
        }
        func stop(){
            condition.lock();stopping=true;condition.signal();condition.unlock()
        }
        func run(){
            Thread.current.threadDictionary[marker]=true
            defer{vm=nil;Thread.current.threadDictionary.removeObject(forKey:marker)}
            while true{
                condition.lock()
                while pending.isEmpty && !stopping{condition.wait()}
                if pending.isEmpty && stopping{condition.unlock();return}
                let job=pending.removeFirst()
                condition.unlock()
                autoreleasepool{job(&vm)}
            }
        }
    }
    private final class Loop:JSEventLoop,@unchecked Sendable{
        private weak var state:State?
        private let marker:String
        private let timers=DispatchEventLoop(label:"reader.js.disabled-timers")
        init(_ state:State){self.state=state;marker=state.marker}
        func sync<T>(_ work:()throws->T)rethrows->T{
            // The context and every JSValue remain on the worker. No runtime
            // object is exposed outside SharedScopeWorker.
            precondition(Thread.current.threadDictionary[marker] as? Bool == true,"JS context escaped owner thread")
            return try work()
        }
        func async(_ work:@escaping ()->Void){state?.enqueue{_ in work()}}
        func schedule(after delay:TimeInterval,repeating:Bool,_ work:@escaping ()->Void)->JSTimerID{
            // Helpers and std modules are disabled; retain protocol semantics
            // without ever running JS directly on the timer queue.
            timers.schedule(after:delay,repeating:repeating){[weak self] in self?.async(work)}
        }
        func cancel(_ id:JSTimerID){timers.cancel(id)}
    }
    private let state:State
    private let thread:Thread
    private let loop:Loop
    init(){
        let state=State();self.state=state;loop=Loop(state)
        thread=Thread{state.run()}
        thread.name="reader.shared-js";thread.stackSize=2*1024*1024;thread.start()
    }
    deinit{state.stop()}
    func evaluate(_ body:@escaping @Sendable (SharedVM?,any JSEventLoop)throws->(JSONValue,SharedVM?))async throws->JSONValue{
        let loop=self.loop
        return try await withCheckedThrowingContinuation{continuation in
            state.enqueue{vm in
                do{
                    let (value,next)=try body(vm,loop)
                    vm=next
                    continuation.resume(returning:value)
                }catch{
                    vm=nil
                    continuation.resume(throwing:error)
                }
            }
        }
    }
    func reset()async{
        await withCheckedContinuation{(continuation:CheckedContinuation<Void,Never>) in
            state.enqueue{vm in vm=nil;continuation.resume()}
        }
    }
}
