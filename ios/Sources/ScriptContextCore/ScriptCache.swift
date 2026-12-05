// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import JavaScriptRuntime

public struct ScriptCacheEntry:Codable,Equatable,Sendable{
    public let value:String
    public let deadline:Int64?
}
/// Source-local cache, committed with the same CAS transaction as variables.
/// Missing/expired keys return null. No shared Android-wide cache or file API.
enum ScriptCache{
    static func apply(_ name:String,args:[JSONValue],to variables:inout ScriptVariables,now:Date)throws->JSONValue{
        let seconds=now.timeIntervalSince1970
        guard seconds.isFinite,seconds>=0,seconds<4_102_444_800,
              let key=args.first?.string,!key.isEmpty,key.utf8.count<=1024,!key.contains("\0") else{throw ScriptFailure.limit}
        let instant=Int64(seconds)
        var entries=(variables.cache ?? [:]).filter{$0.value.deadline.map{$0>instant} ?? true}
        let result:JSONValue
        switch name{
        case "cacheGet":
            guard args.count==1 else{throw ScriptFailure.invalidResult}
            result=entries[key].map{.string($0.value)} ?? .null
        case "cacheDelete":
            guard args.count==1 else{throw ScriptFailure.invalidResult}
            entries.removeValue(forKey:key);result = .null
        case "cachePut":
            guard args.count==3,let value=args[1].string,value.utf8.count<=64*1024,
                  let ttl=args[2].int,(0...2_592_000).contains(ttl) else{throw ScriptFailure.limit}
            entries[key]=ScriptCacheEntry(value:value,deadline:ttl==0 ? nil:instant+Int64(ttl))
            result = .null
        default:throw ScriptFailure.invalidResult
        }
        // Never evict unexpired records to silently bypass source-side controls.
        guard entries.count<=256 else{throw ScriptFailure.limit}
        variables.cache=entries.isEmpty ? nil:entries
        guard try JSONEncoder().encode(variables).count<=512*1024 else{throw ScriptFailure.limit}
        return result
    }
}
