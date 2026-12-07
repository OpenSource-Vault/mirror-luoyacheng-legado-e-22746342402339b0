// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SourceCore
import WebLoginCore

@MainActor struct ScriptLoginView:View{
    let source:SourceDocument
    let policy:LoginPolicy
    let registry:LoginRegistry
    @State private var session:ScriptLoginSession?
    @State private var rows:[LoginFormRow]=[]
    @State private var values:[String:String]=[:]
    @State private var errors:[String:String]=[:]
    @State private var cooldowns:[String:Date]=[:]
    @State private var work:Task<Void,Never>?
    @State private var allowPOST=false
    @State private var persist=false
    @State private var pending=false
    @State private var approved=false
    @State private var confirmStart=false
    @State private var confirmSave=false
    @State private var confirmClear=false
    @State private var message=""
    var body:some View{
        Form{
            controls
            if approved,!pending{fields}
            if pending{confirmationSection}
            if !message.isEmpty{Section{Text(message).font(.caption)}}
        }.navigationTitle("脚本登录").readerThemedNavigation()
            .confirmationDialog("信任此书源并允许同源登录请求？",isPresented:$confirmStart,titleVisibility:.visible){
                Button("允许访问 "+policy.origin.display){start()}
            }
            .confirmationDialog("将新 Cookie 会话用于此书源？",isPresented:$confirmSave,titleVisibility:.visible){
                Button("保存会话"){save()}
            }message:{Text("脚本返回登录指令且取得 Cookie；这不证明网站已验证登录。只有确认后才替换原会话。")}
            .confirmationDialog("清除现有登录会话？",isPresented:$confirmClear,titleVisibility:.visible){
                Button("清除",role:.destructive){clear()}
            }
            .onDisappear{work?.cancel();values=[:];rows=[];errors=[:];session=nil;approved=false;pending=false}
    }
    private var controls:some View{
        Section("授权与会话"){
            Text(policy.origin.display).font(.caption).textSelection(.enabled)
            Text("仅向此 HTTPS 来源发送请求，使用临时 Cookie。请确认书源可信；脚本可读取你填写的表单。密码不会由本功能存入本地数据库。").font(.caption)
            if !LoginFormContract.isV2(source){Text("旧版表单：手动执行按钮或登录函数；不自动执行输入变化脚本，不保存密码。").font(.caption)}
            if !(source.fields["mainJs"]?.string ?? "").isEmpty{Text("独立 JS 源可测试登录动作，但其后续认证网络仍未接入。").font(.caption)}
            Toggle("允许 POST 登录请求",isOn:$allowPOST).disabled(work != nil || pending || approved)
            if work != nil{ProgressView();Button("取消",role:.cancel){work?.cancel()}}
            else if !approved{Button("授权并加载表单"){confirmStart=true}}
            else if !pending{Button("重新开始"){reset()}}
            Button("清除已保存会话",role:.destructive){confirmClear=true}.disabled(work != nil || pending)
        }
    }
    private var fields:some View{
        Section("登录表单"){
            ForEach(Array(rows.enumerated()),id:\.offset){item in
                field(item.element)
            }
        }.disabled(work != nil)
    }
    @ViewBuilder private func field(_ row:LoginFormRow)->some View{
        let key=row.key ?? row.name
        VStack(alignment:.leading){
            switch row.kind{
            case "text":TextField(row.name,text:binding(key),prompt:Text(row.hint ?? "")).autocorrectionDisabled().textInputAutocapitalization(.never)
            case "password":SecureField(row.name,text:binding(key))
            case "select":Picker(row.name,selection:binding(key)){ForEach(row.options ?? [],id:\.self){Text($0).tag($0)}}
            case "toggle":Toggle(row.name,isOn:Binding(get:{values[key]=="true"},set:{value in values[key]=value ? "true":"false";if let action=row.action{perform(action)}}))
            case "button":
                if let action=row.action{
                    TimelineView(.periodic(from:.now,by:1)){context in
                        let seconds=max(0,Int(ceil((cooldowns[action] ?? .distantPast).timeIntervalSince(context.date))))
                        Button(seconds>0 ? row.name+" (\(seconds)s)":row.name){perform(action)}.disabled(seconds>0)
                    }
                }
            case "label":Text(row.name)
            default:EmptyView()
            }
            if let error=errors[key]{Text(error).font(.caption).foregroundStyle(.red)}
        }
    }
    private var confirmationSection:some View{
        Section("确认新会话"){
            Text("脚本已返回登录指令并取得同源 Cookie。请确认是否保存；未验证服务器登录状态。").font(.caption)
            Toggle("在 Keychain 中保留持久 Cookie",isOn:$persist)
            Button("使用新登录会话"){confirmSave=true}.disabled(work != nil)
            Button("放弃新会话",role:.cancel){reset()}.disabled(work != nil)
        }
    }
    private func binding(_ key:String)->Binding<String>{Binding(get:{values[key] ?? ""},set:{values[key]=$0})}
    private func apply(_ next:[LoginFormRow]){
        var result:[String:String]=[:]
        for row in next where ["text","password","select","toggle"].contains(row.kind){
            let key=row.key ?? row.name
            let value=row.kind=="password" ? "" : (row.value ?? values[key] ?? row.options?.first ?? (row.kind=="toggle" ? "false":""))
            result[key]=row.kind=="select" && !(row.options ?? []).contains(value) ? (row.options?.first ?? ""):value
        }
        values=result;rows=next
    }
    private func start(){
        guard work==nil else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let approvedPolicy=try registry.authorize(policy,allowPOST:allowPOST)
                guard let lease=approvedPolicy.authorization else{throw WebLoginError.denied}
                let new=try ScriptLoginSession(source:source,authorization:lease)
                let next=try await new.start()
                try Task.checkCancellation()
                session=new;approved=true;apply(next);message="已加载，输入后点击书源提供的登录按钮"
            }catch{message="登录脚本或表单格式暂不兼容"}
        }
    }
    private func perform(_ action:String){
        guard work==nil,approved,!pending,let session else{return}
        let input=values,post=allowPOST
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let result=try await session.perform(action:action,form:input,allowPOST:post)
                try Task.checkCancellation()
                errors=result.errors;cooldowns=result.cooldowns
                apply(result.rows);pending=result.pendingCookies
                if pending{values=[:];message="等待确认新会话"}
                else if result.closeRequested{reset();message="表单已关闭，未保存登录会话"}
                else if result.loginRequested{message="返回了登录指令，但没有可保存的同源 Cookie；令牌或自定义登录头暂不支持"}
                else{message=result.errors.isEmpty ? "动作已完成，未确认登录":"书源返回字段错误"}
            }catch{values=[:];message="动作失败或取消，临时 Cookie 已尝试清除；可重新开始"}
        }
    }
    private func save(){
        guard work==nil,let session,pending else{return}
        let keep=persist
        work=Task{@MainActor in
            defer{work=nil}
            do{
                try await session.commit(to:registry,persist:keep)
                try Task.checkCancellation()
                self.session=nil;pending=false;approved=false;rows=[];values=[:];message="会话已保存；普通规则书源可在搜索、详情或正文页面显式启用，独立 mainJs 的认证网络仍待适配"
            }catch{message="会话未确认保存成功"}
        }
    }
    private func reset(){
        let previous=session
        session=nil;pending=false;approved=false;rows=[];values=[:];errors=[:];cooldowns=[:]
        Task{await previous?.discard()}
    }
    private func clear(){
        guard work==nil else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{try await registry.clear(policy);message="已清除本地会话，不代表服务器退出登录"}
            catch{message="清除失败"}
        }
    }
}
