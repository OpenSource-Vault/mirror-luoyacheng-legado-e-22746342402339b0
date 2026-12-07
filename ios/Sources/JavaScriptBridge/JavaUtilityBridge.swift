// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import JavaCompat
import JavaScriptRuntime
import SigmaCore

public struct JavaUtilityBridge: ScriptUtilityProvider {
    public init() {}
    public func invoke(_ request:String) -> String {
        let response:[String:JSONValue]
        do {
            guard request.utf8.count <= 512*1024,
                  case .array(let call)=try JSONDecoder().decode(JSONValue.self,from:Data(request.utf8)),
                  call.count==2,let name=call[0].string,case .array(let args)=call[1],args.count<=3 else { throw JavaUtilityError.invalidInput }
            response=["ok":.bool(true),"value":try dispatch(name,args)]
        } catch {
            let code:String
            switch error{
            case JavaUtilityError.invalidInput:code="UTILITY_INVALID"
            case JavaUtilityError.unsupportedEncoding:code="UTILITY_CHARSET_UNSUPPORTED"
            case JavaUtilityError.unsupportedFlags:code="UTILITY_FLAGS_UNSUPPORTED"
            case JavaUtilityError.limitExceeded:code="UTILITY_LIMIT"
            case JavaUtilityError.unknownMethod:code="UTILITY_UNSUPPORTED"
            default:code="UTILITY_INVALID"
            }
            response=["ok":.bool(false),"error":.string(code)]
        }
        guard let data=try? JSONEncoder().encode(response),data.count <= 512*1024 else { return #"{"ok":false,"error":"Utility output limit"}"# }
        return String(decoding:data,as:UTF8.self)
    }
    private func dispatch(_ name:String,_ args:[JSONValue]) throws -> JSONValue {
        func str(_ i:Int,_ fallback:String?=nil) throws -> String {
            if i>=args.count,let fallback { return fallback }
            guard i<args.count,let v=args[i].string else { throw JavaUtilityError.invalidInput };return v
        }
        func int(_ i:Int,_ fallback:Int?=nil) throws -> Int {
            if i>=args.count,let fallback { return fallback }
            guard i<args.count,let v=args[i].int else { throw JavaUtilityError.invalidInput };return v
        }
        func data(_ i:Int) throws -> Data {
            guard i<args.count,case .array(let values)=args[i],values.count<=JavaUtilities.maxInput else { throw JavaUtilityError.invalidInput }
            return Data(try values.map { item in
                guard let byte=item.int,(-128...255).contains(byte) else { throw JavaUtilityError.invalidInput }
                return UInt8(truncatingIfNeeded:byte)
            })
        }
        func signed(_ data:Data) -> JSONValue { .array(data.map{.integer(Int64(Int8(bitPattern:$0)))}) }
        func arity(_ range:ClosedRange<Int>)throws{
            guard range.contains(args.count) else{throw JavaUtilityError.invalidInput}
        }
        switch name {
        case "strToBytes":
            try arity(1...2)
            return signed(try JavaUtilities.javaBytes(str(0),charset:str(1,"UTF-8")))
        case "bytesToStr":
            try arity(1...2)
            return .string(try JavaUtilities.javaText(data(0),charset:str(1,"UTF-8")))
        case "base64EncodeBytes":
            try arity(1...2);return .string(try JavaUtilities.base64EncodeBytes(data(0),flags:int(1,2)))
        case "base64DecodeBytes":
            try arity(1...2);return signed(try JavaUtilities.base64Bytes(str(0),flags:int(1,0)))
        case "digestBytes":
            try arity(2...2);return signed(try JavaUtilities.digestBytes(data(0),algorithm:str(1)))
        case "base64Encode":
            try arity(1...2)
            return .string(try JavaUtilities.base64Encode(str(0),flags:int(1,2)))
        case "base64Decode":
            try arity(1...2)
            if args.count>1,let charset=args[1].string { return .string(try JavaUtilities.javaText(JavaUtilities.base64Bytes(str(0)),charset:charset)) }
            return .string(try JavaUtilities.javaText(JavaUtilities.base64Bytes(str(0),flags:int(1,0))))
        case "base64DecodeToByteArray":
            guard (1...2).contains(args.count) else{throw JavaUtilityError.invalidInput}
            let flags=try int(1,0)
            guard (0...15).contains(flags) else{throw JavaUtilityError.unsupportedFlags}
            if args[0] == .null{return .null}
            let text=try str(0)
            guard text.utf8.count<=JavaUtilities.maxInput else{throw JavaUtilityError.limitExceeded}
            if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return .null}
            return signed(try JavaUtilities.base64Bytes(text,flags:flags))
        case "hexEncodeToString":
            try arity(1...1)
            return .string(JavaUtilities.hex(try JavaUtilities.bytes(str(0))))
        case "hexDecodeToString":
            try arity(1...1)
            return .string(try JavaUtilities.javaText(JavaUtilities.unhex(str(0))))
        case "hexDecodeToByteArray":
            try arity(1...1)
            return signed(try JavaUtilities.unhex(str(0)))
        case "getZipByteArrayContent":return signed(try JavaUtilities.zipContent(str(0),path:str(1)))
        case "getZipStringContent":
            guard (2...3).contains(args.count) else{throw JavaUtilityError.invalidInput}
            return .string(try JavaUtilities.zipText(JavaUtilities.zipContent(str(0),path:str(1)),charset:args.count==3 ? try str(2):nil))
        case "log":guard args.count==1 else{throw JavaUtilityError.invalidInput};return args[0]
        case "encodeURI":
            guard (1...2).contains(args.count) else{throw JavaUtilityError.invalidInput}
            let text=try str(0),charset=try str(1,"UTF-8")
            do{return .string(try JavaUtilities.formEncode(text,charset:charset))}
            catch JavaUtilityError.unsupportedEncoding{return .string("")}
        case "t2s":return .string(try JavaUtilities.convertChinese(str(0),simplified:true))
        case "s2t":return .string(try JavaUtilities.convertChinese(str(0),simplified:false))
        case "timeFormatUTC":return .string(try JavaUtilities.formatTime(Int64(int(0)),pattern:str(1),offsetMilliseconds:int(2)))
        case "timeFormat":return .string(try JavaUtilities.formatLocalTime(Int64(int(0))))
        case "toURL":
            let base=args.count>1 && args[1] != .null ? try str(1):nil
            let fields=try JavaUtilities.urlFields(str(0),base:base)
            return .object(["host":.string(fields.host),"origin":.string(fields.origin),"pathname":.string(fields.pathname),"searchParams":fields.searchParams.map{.object($0.mapValues{.string($0)})} ?? .null])
        case "toNumChapter":
            guard args.count==1 else{throw JavaUtilityError.invalidInput}
            if args[0] == .null{return .null}
            return .string(try JavaUtilities.toNumChapter(str(0)))
        case "randomUUID":return .string(JavaUtilities.randomUUID())
        case "md5Encode":return .string(try JavaUtilities.md5(str(0)))
        case "sha256":return .string(try JavaUtilities.sha256(str(0)))
        case "md5Encode16":return .string(String(try JavaUtilities.md5(str(0)).dropFirst(8).prefix(16)))
        case "digestHex":return .string(JavaUtilities.hex(try JavaUtilities.digest(str(0),algorithm:str(1))))
        case "digestBase64Str":return .string(try JavaUtilities.digest(str(0),algorithm:str(1)).base64EncodedString())
        case "HMacHex":return .string(JavaUtilities.hex(try JavaUtilities.hmac(str(0),algorithm:str(1),key:str(2))))
        case "HMacBase64":return .string(try JavaUtilities.hmac(str(0),algorithm:str(1),key:str(2)).base64EncodedString())
        default:throw JavaUtilityError.unknownMethod
        }
    }
}
