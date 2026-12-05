// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore
import SourceCore
import JavaScriptRuntime
import ScriptContextCore

public enum LoginFormError:Error {case invalid,unsupported,limit}
public struct LoginFormRow:Decodable,Equatable,Sendable{
    public let name:String
    public let type:String?
    public let key:String?
    public let action:String?
    public let hint:String?
    public let value:String?
    public let options:[String]?
    public let countdown:Int?
    public var kind:String{type ?? "text"}
}
public struct LoginFormCommand:Sendable{
    public let state:[String:JSONValue]?
    public let errors:[String:String]
    public let close:Bool
    public let requestsLogin:Bool
}
public enum LoginFormContract{
    private struct Render:Decodable{let rows:[LoginFormRow]}
    static let legacySubmit="__reader_legacy_submit"
    /// Legacy script login is only selected for an explicit script/form, not
    /// an invalid static login URL or a source lacking login configuration.
    public static func supportsScriptLogin(_ source:SourceDocument)->Bool{
        if isV2(source){return true}
        guard let form=source.fields["loginUi"]?.string,!form.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let program=source.fields["loginUrl"]?.string else{return false}
        let lower=program.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("@js:") || lower.hasPrefix("<js>") || lower.contains("function login(") || lower.contains("function login (")
    }
    static func legacyRows(_ source:SourceDocument,program:String)async throws->[LoginFormRow]{
        guard let raw=source.fields["loginUi"]?.string else{throw LoginFormError.invalid}
        let rule=raw.trimmingCharacters(in:.whitespacesAndNewlines),lower=rule.lowercased()
        let rows:[LoginFormRow]
        if lower.hasPrefix("@js:") || (lower.hasPrefix("<js>") && lower.hasSuffix("</js>")){
            let body=lower.hasPrefix("@js:") ? String(rule.dropFirst(4)):String(rule.dropFirst(4).dropLast(5))
            let context=SourceScriptContext(result:.object([:]),source:source.fields)
            let value=try await SourceScriptSession(sourceID:source.id).evaluate(body,context:context,library:program)
            rows=try Self.rows(value,v2:false)
        }else{rows=try Self.rows(.string(raw),v2:false)}
        guard rows.count<64,!rows.contains(where:{$0.action==legacySubmit}) else{throw LoginFormError.invalid}
        return rows+[LoginFormRow(name:"登录",type:"button",key:nil,action:legacySubmit,hint:nil,value:nil,options:nil,countdown:nil)]
    }
    public static func isV2(_ source:SourceDocument)->Bool{
        guard let raw=source.fields["loginUi"]?.string,raw.utf8.count<=64*1024,
              let value=try? JSONDecoder().decode(JSONValue.self,from:Data(raw.utf8)),case .object(let fields)=value else{return false}
        return fields["version"]?.int==2
    }
    private static func data(_ value:JSONValue)throws->Data{
        let data:Data
        if let text=value.string{data=Data(text.utf8)}else{data=try JSONEncoder().encode(value)}
        guard data.count<=128*1024 else{throw LoginFormError.limit}
        return data
    }
    public static func rows(_ value:JSONValue,v2:Bool)throws->[LoginFormRow]{
        let raw=try data(value),decoder=JSONDecoder()
        let rows:[LoginFormRow]
        if v2{rows=try decoder.decode(Render.self,from:raw).rows}
        else{
            // Legacy rows use chars/default and may use a distinct viewName.
            // Normalize the data only; never evaluate a viewName or action.
            let legacy=try decoder.decode([JSONValue].self,from:raw)
            guard legacy.count<=64 else{throw LoginFormError.limit}
            let normalized=try legacy.map{item -> JSONValue in
                guard case .object(var fields)=item,let name=fields["name"]?.string else{throw LoginFormError.invalid}
                let kind=fields["type"]?.string ?? "text"
                if ["text","password","select","toggle"].contains(kind),fields["key"]==nil{fields["key"] = .string(name)}
                if fields["options"]==nil,case .array=fields["chars"]{fields["options"]=fields["chars"]}
                if fields["value"]==nil,let value=fields["default"]?.string{fields["value"] = .string(value)}
                if kind=="toggle",case .array(let chars)=fields["options"],!chars.isEmpty{
                    // Legacy toggles with custom labels are previewed as choices.
                    // Never coerce arbitrary labels into true or false.
                    fields["type"] = .string("select")
                }else if kind=="toggle",case .bool(let flag)=fields["default"],fields["value"]==nil{fields["value"] = .string(flag ? "true":"false")}
                if kind=="button",fields["action"]==nil || fields["action"] == .string(""){fields["type"] = .string("label")}
                return .object(fields)
            }
            rows=try decoder.decode([LoginFormRow].self,from:JSONEncoder().encode(normalized))
        }
        guard !rows.isEmpty,rows.count<=64 else{throw LoginFormError.limit}
        var keys=Set<String>(),actions=Set<String>()
        for row in rows{
            func valid(_ value:String?)->Bool{
                guard let value else{return false}
                return !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && value.utf8.count<=256 && !value.contains("\0")
            }
            guard valid(row.name),row.countdown.map({(0...3600).contains($0)}) ?? true,
                  (row.hint?.utf8.count ?? 0)<=2048,(row.value?.utf8.count ?? 0)<=4096 else{throw LoginFormError.invalid}
            switch row.kind{
            case "text","password","select","toggle":
                let key=row.key ?? (v2 ? nil:row.name)
                guard valid(key),let key,keys.insert(key).inserted else{throw LoginFormError.invalid}
                if row.kind=="select"{
                    guard let options=row.options,!options.isEmpty,options.count<=64,options.allSatisfy({$0.utf8.count<=512}),Set(options).count==options.count else{throw LoginFormError.invalid}
                }
                if row.kind=="toggle"{
                    guard row.value==nil || row.value=="true" || row.value=="false" else{throw LoginFormError.invalid}
                    if let action=row.action{guard valid(action),actions.insert(action).inserted else{throw LoginFormError.invalid}}
                }
            case "button":
                guard let action=row.action,valid(action),actions.insert(action).inserted else{throw LoginFormError.invalid}
            case "label":break
            default:throw LoginFormError.unsupported
            }
        }
        return rows
    }
    public static func command(_ value:JSONValue)throws->LoginFormCommand{
        if value == .null || value == .string(""){return LoginFormCommand(state:nil,errors:[:],close:false,requestsLogin:false)}
        let decoded=try JSONDecoder().decode(JSONValue.self,from:data(value))
        guard case .object(let fields)=decoded else{throw LoginFormError.invalid}
        func object(_ key:String)throws->[String:JSONValue]?{
            guard let value=fields[key],value != .null else{return nil}
            guard case .object(let object)=value else{throw LoginFormError.invalid}
            return object
        }
        let state=try object("state"),login=try object("login"),rawErrors=try object("error") ?? [:]
        var errors:[String:String]=[:]
        for (key,value) in rawErrors{guard let text=value.string,text.utf8.count<=2048 else{throw LoginFormError.invalid};errors[key]=text}
        var close=false
        if let value=fields["close"],value != .null{guard case .bool(let flag)=value else{throw LoginFormError.invalid};close=flag}
        // Deliberately do not return the login object to the offline preview.
        return LoginFormCommand(state:state,errors:errors,close:close,requestsLogin:login != nil)
    }
    static func library(_ source:SourceDocument)throws->String{
        let main=(source.fields["mainJs"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let inline=(source.fields["jsLib"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        // Remote library resolution for credential-bearing scripts is not permitted.
        if !inline.isEmpty{
            if let url=URL(string:inline),url.scheme != nil,url.host != nil{throw LoginFormError.unsupported}
            if let decoded=try? JSONDecoder().decode(JSONValue.self,from:Data(inline.utf8)),case .object=decoded{throw LoginFormError.unsupported}
        }
        guard let raw=main.isEmpty ? source.fields["loginUrl"]?.string : main else{throw LoginFormError.unsupported}
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines),lower=text.lowercased()
        let script:String
        if lower.hasPrefix("@js:"){script=String(text.dropFirst(4))}
        else if lower.hasPrefix("<js>"),lower.hasSuffix("</js>"){script=String(text.dropFirst(4).dropLast(5))}
        else{script=text}
        guard !script.isEmpty,script.utf8.count<=128*1024,!script.contains("\0") else{throw LoginFormError.limit}
        let combined=inline.isEmpty ? script:inline+"\n;\n"+script
        guard combined.utf8.count<=128*1024,!combined.contains("\0") else{throw LoginFormError.limit}
        return combined
    }
    public static func render(_ source:SourceDocument,state:[String:JSONValue]=[:])async throws->[LoginFormRow]{
        guard let raw=source.fields["loginUi"]?.string else{throw LoginFormError.invalid}
        if !isV2(source){
            let rule=raw.trimmingCharacters(in:.whitespacesAndNewlines),lower=rule.lowercased()
            let body:String
            if lower.hasPrefix("@js:"){body=String(rule.dropFirst(4))}
            else if lower.hasPrefix("<js>"),lower.hasSuffix("</js>"){body=String(rule.dropFirst(4).dropLast(5))}
            else{return try rows(.string(raw),v2:false)}
            // Explicit offline preview; no network, credentials, or remote JS.
            let inline=(source.fields["jsLib"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            if !inline.isEmpty{
                if let url=URL(string:inline),url.scheme != nil,url.host != nil{throw LoginFormError.unsupported}
                if let parsed=try? JSONDecoder().decode(JSONValue.self,from:Data(inline.utf8)),case .object=parsed{throw LoginFormError.unsupported}
            }
            let context=SourceScriptContext(result:.object(state),source:source.fields)
            let value=try await SourceScriptSession(sourceID:source.id).evaluate(body,context:context,library:inline)
            return try rows(value,v2:false)
        }
        let script=try library(source)
        let result=try await ScriptRuntime().evaluate("loginUi(result)",bindings:["result":.object(state),"book":.null,"chapter":.null],library:script)
        return try rows(result,v2:true)
    }
    /// Offline contract preview only: no host utilities, cookies or networking.
    public static func previewAction(_ source:SourceDocument,action:String,state:[String:JSONValue],form:[String:String])async throws->LoginFormCommand{
        guard isV2(source),!action.isEmpty,action.utf8.count<=256,form.count<=64,form.values.allSatisfy({$0.utf8.count<=4096}) else{throw LoginFormError.invalid}
        let script=try library(source)
        let input:JSONValue = .object(["action":.string(action),"state":.object(state),"form":.object(form.mapValues{.string($0)})])
        let value=try await ScriptRuntime().evaluate("loginAction(result.action,result.state,result.form)",bindings:["result":input,"book":.null,"chapter":.null],library:script)
        return try command(value)
    }
}
