// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SigmaCore
import SourceCore
import NetworkCore
import ScriptContextCore
import ScriptNetworkCore
import JavaScriptRuntime

public struct ScriptLoginResult:Sendable{
    public let rows:[LoginFormRow]
    public let errors:[String:String]
    public let pendingCookies:Bool
    public let loginRequested:Bool
    public let closeRequested:Bool
    public let cooldowns:[String:Date]
}

/// A temporary cookie jar for one explicitly approved login flow. Existing
/// sessions are not read or replaced until the user confirms a new session.
/// No passwords, login command payload, or script variables are persisted.
public actor ScriptLoginSession{
    public let policy:LoginPolicy
    private let source:SourceDocument
    private let program:String
    private let v2:Bool
    private let client:SourceHTTPClient
    private let transportLease:SourceAuthorizationLease
    private var state:[String:JSONValue]=[:]
    private var rows:[LoginFormRow]=[]
    private var cooldowns:[String:Date]=[:]
    private var pending=false
    private var active=false
    private var closed=false
    private var remainingActions=20
    private var invalidationTask:Task<Void,Never>?
    public init(source:SourceDocument,authorization:SourceAuthorizationLease)throws{
        guard source.enabled,LoginFormContract.supportsScriptLogin(source) else{throw LoginFormError.unsupported}
        self.v2=LoginFormContract.isV2(source)
        let policy=try LoginPolicy.session(for:source).withAuthorization(authorization)
        self.transportLease=authorization
        self.policy=policy;self.source=source;self.program=try LoginFormContract.library(source)
        self.client=SourceHTTPClient(rate:policy.rate,cookiesEnabled:true,maxConcurrent:1,maxBytes:256*1024,loginOrigin:policy.origin)
    }
    // Internal fixture initializer. Production callers always create a new jar.
    init(source:SourceDocument,fixtureClient:SourceHTTPClient)throws{
        guard source.enabled,LoginFormContract.supportsScriptLogin(source) else{throw LoginFormError.unsupported}
        self.v2=LoginFormContract.isV2(source)
        let policy=try LoginPolicy.session(for:source)
        self.policy=policy;self.source=source
        // Explicit fixture-only grant; no unleased HTTP transport exists.
        self.transportLease=try SourceAuthorizationStore().grant(sourceKey:source.id,origin:policy.origin,expiresAt:Date().addingTimeInterval(60),allowPOST:true,allowLogin:true,purpose:.login)
        self.program=try LoginFormContract.library(source);self.client=fixtureClient
    }
    // Pure rendering: no host network calls and no previous login credentials.
    public func start()async throws->[LoginFormRow]{
        guard policy.isAuthorized else{throw WebLoginError.denied}
        guard !active,!closed,rows.isEmpty,!pending else{throw WebLoginError.notReady}
        if let lease=policy.authorization{
            let events=lease.generationInvalidations()
            invalidationTask=Task{[weak self] in
                for await _ in events{
                    guard !Task.isCancelled else{return}
                    await self?.invalidate();return
                }
            }
        }
        active=true;defer{active=false}
        let result=try await render(state)
        try Task.checkCancellation()
        guard !closed,policy.isAuthorized else{throw WebLoginError.denied}
        rows=result
        return result
    }
    private func render(_ state:[String:JSONValue])async throws->[LoginFormRow]{
        if !v2{return try await LoginFormContract.legacyRows(source,program:program)}
        let context=SourceScriptContext(result:.object(state),source:source.fields,baseURL:policy.loginURL)
        let value=try await SourceScriptSession(sourceID:source.id).evaluate("loginUi(result)",context:context,library:program)
        return try LoginFormContract.rows(value,v2:true)
    }
    public func perform(action:String,form:[String:String],allowPOST:Bool=false)async throws->ScriptLoginResult{
        guard policy.isAuthorized else{throw WebLoginError.denied}
        guard !active,!closed,!pending,remainingActions>0,
              let row=rows.first(where:{$0.action==action && ($0.kind=="button" || $0.kind=="toggle")}),
              (cooldowns[action] ?? .distantPast)<=Date() else{throw WebLoginError.notReady}
        let fields=rows.filter{["text","password","select","toggle"].contains($0.kind)}
        let allowed=Set(fields.compactMap{$0.key})
        guard Set(form.keys).isSubset(of:allowed),form.values.allSatisfy({$0.utf8.count<=4096 && !$0.contains("\0")}) else{throw LoginFormError.invalid}
        for field in fields{
            guard let key=field.key,let value=form[key] else{continue}
            if field.kind=="select",!(field.options ?? []).contains(value){throw LoginFormError.invalid}
            if field.kind=="toggle",value != "true",value != "false"{throw LoginFormError.invalid}
        }
        active=true;defer{active=false};remainingActions-=1
        let transport=SourceHTTPTransport(client:client,authorization:transportLease)
        let network=SourceScriptNetwork(policy:ScriptNetworkPolicy(approvedOrigins:[policy.loginURL],allowPOST:allowPOST,maxRequests:6,authorization:transportLease,capability:.login),transport:transport,baseURL:policy.loginURL)
        let input:JSONValue = .object(["action":.string(action),"state":.object(state),"form":.object(form.mapValues{.string($0)})])
        do{
            let command:LoginFormCommand
            if v2{
                let context=SourceScriptContext(result:input,source:source.fields,baseURL:policy.loginURL)
                let value=try await SourceScriptSession(sourceID:source.id).evaluate("loginAction(result.action,result.state,result.form)",context:context,library:program,limits:ScriptLimits(milliseconds:15000),additional:network)
                command=try LoginFormContract.command(value)
            }else{
                // Only the explicitly selected row's action can execute. The
                // transient form is never saved or exposed outside this action.
                let context=SourceScriptContext(result:.object(form.mapValues{.string($0)}),source:source.fields,baseURL:policy.loginURL)
                let bridge=LegacyLoginBridge(form:form,network:network)
                let code=action==LoginFormContract.legacySubmit ? "if(typeof login !== 'function') throw Error('Missing login'); login();":action
                _=try await SourceScriptSession(sourceID:source.id).evaluate(code+"\n;null",context:context,library:program,limits:ScriptLimits(milliseconds:15000),additional:bridge)
                command=LoginFormCommand(state:nil,errors:[:],close:false,requestsLogin:action==LoginFormContract.legacySubmit)
            }
            try Task.checkCancellation()
            // Only accept cookies that actually came through the temporary HTTPS client.
            // The upstream login object is not a proof of server authentication.
            let current=try await client.loginCookies()
            let cookies=try policy.validatedCookies(current)
            let candidate=command.requestsLogin && command.errors.isEmpty && !cookies.isEmpty
            var next=rows
            if !candidate,!command.close,let newState=command.state{
                next=try await render(newState)
            }
            try Task.checkCancellation()
            guard policy.isAuthorized else{throw WebLoginError.denied}
            if let newState=command.state{state=newState}
            if command.errors.isEmpty,let seconds=row.countdown,seconds>0{cooldowns[action]=Date().addingTimeInterval(Double(seconds))}
            pending=candidate
            if command.close && !candidate{closed=true;state=[:];rows=[];try await client.clearCookies()}
            else{rows=next}
            // Do not surface arbitrary error strings from a credential-bearing script.
            let safeErrors=command.errors.mapValues{_ in "书源拒绝此字段，请检查后重试"}
            return ScriptLoginResult(rows:rows,errors:safeErrors,pendingCookies:pending,loginRequested:command.requestsLogin,closeRequested:command.close,cooldowns:cooldowns)
        }catch{
            // After a failed/cancelled action, discard any partial login cookies.
            pending=false;try? await client.clearCookies()
            throw error
        }
    }
    public func commit(to registry:LoginRegistry,persist:Bool)async throws{
        guard policy.isAuthorized else{throw WebLoginError.denied}
        guard pending,!active,!closed else{throw WebLoginError.notReady}
        active=true;defer{active=false}
        let current=try await client.loginCookies()
        let cookies=try policy.validatedCookies(current)
        guard !cookies.isEmpty else{throw WebLoginError.notReady}
        try Task.checkCancellation()
        try await registry.save(cookies,for:policy,persist:persist)
        invalidationTask?.cancel();invalidationTask=nil
        pending=false;closed=true;rows=[];state=[:]
        try? await client.clearCookies()
    }
    private func invalidate()async{
        pending=false;closed=true;rows=[];state=[:];cooldowns=[:]
        try? await client.invalidateAndClearCookies()
    }
    public func discard()async{
        // In-flight UI work must be cancelled by the caller before discard.
        guard !active else{return}
        invalidationTask?.cancel();invalidationTask=nil
        pending=false;closed=true;rows=[];state=[:];try? await client.clearCookies()
    }
}


/// Ephemeral legacy form read API; only installed during approved login actions.
private struct LegacyLoginBridge:ScriptUtilityProvider{
    let form:[String:String]
    let network:SourceScriptNetwork
    var additionalMethods:[String]{["getLoginInfo","getLoginInfoMap"]+network.additionalMethods}
    func invoke(_ request:String)->String{ScriptEnvelope.fail("Controlled login invocation required")}
    func invoke(_ request:String,control:ScriptCallControl)->String{
        guard !control.isCancelled,let (name,args)=try? ScriptEnvelope.decode(request) else{return ScriptEnvelope.fail("Invalid login call")}
        if name=="getLoginInfoMap" || name=="getLoginInfo"{
            guard args.isEmpty else{return ScriptEnvelope.fail("Invalid login call")}
            if name=="getLoginInfoMap"{return ScriptEnvelope.ok(.object(form.mapValues{.string($0)}))}
            guard let data=try? JSONEncoder().encode(form) else{return ScriptEnvelope.fail("Invalid login form")}
            return ScriptEnvelope.ok(.string(String(decoding:data,as:UTF8.self)))
        }
        return network.invoke(request,control:control)
    }
}
