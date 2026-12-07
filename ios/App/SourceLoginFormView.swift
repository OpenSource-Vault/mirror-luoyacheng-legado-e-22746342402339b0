// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore
import SourceCore
import WebLoginCore

@MainActor struct SourceLoginFormView:View{
    let source:SourceDocument
    @State private var rows:[LoginFormRow]=[]
    @State private var form:[String:String]=[:]
    @State private var state:[String:JSONValue]=[:]
    @State private var errors:[String:String]=[:]
    @State private var busy=false
    @State private var work:Task<Void,Never>?
    @State private var confirm=false
    @State private var message=""
    var body:some View{
        Form{
            Section("登录表单兼容预览"){
                Text("支持静态、旧版动态及 V2 表单的离线预览。不发送网络请求、不保存登录信息；旧版任意动作不执行。请勿输入真实密码。实际登录使用独立入口。").font(.caption)
                Button("解析表单"){confirm=true}.disabled(busy)
                if busy{ProgressView();Button("取消运行",role:.cancel){work?.cancel()}}
                if !message.isEmpty{Text(message).font(.caption)}
            }
            ForEach(Array(rows.enumerated()),id:\.offset){item in
                let row=item.element,key=row.key ?? row.name
                VStack(alignment:.leading){
                    switch row.kind{
                    case "text":TextField(row.name,text:binding(key),prompt:Text(row.hint ?? "")).textInputAutocapitalization(.never).autocorrectionDisabled()
                    case "password":SecureField(row.name,text:binding(key))
                    case "label":Text(row.name)
                    case "select":
                        Picker(row.name,selection:binding(key)){ForEach(row.options ?? [],id:\.self){Text($0).tag($0)}}
                    case "toggle":
                        Toggle(row.name,isOn:Binding(get:{form[key]=="true"},set:{value in
                            form[key]=value ? "true":"false"
                            if let action=row.action,(row.countdown ?? 0)==0{dispatch(action)}
                        }))
                    case "button":Button(row.name){if let action=row.action{dispatch(action)}}.disabled(!LoginFormContract.isV2(source) || (row.countdown ?? 0)>0)
                    default:EmptyView()
                    }
                    if (row.countdown ?? 0)>0{Text("此动作要求倒计时，预览暂不执行").font(.caption)}
                    if let error=errors[key]{Text(error).font(.caption).foregroundStyle(.red)}
                }.disabled(busy)
            }
        }.navigationTitle("登录表单预览").readerThemedNavigation()
            .confirmationDialog("允许离线运行书源登录表单脚本？",isPresented:$confirm,titleVisibility:.visible){Button("允许预览"){render()}}
            .onDisappear{work?.cancel();form=[:];state=[:];errors=[:];rows=[]}
    }
    private func binding(_ key:String)->Binding<String>{Binding(get:{form[key] ?? ""},set:{form[key]=$0})}
    private func apply(_ next:[LoginFormRow]){
        var values:[String:String]=[:]
        for row in next where ["text","password","select","toggle"].contains(row.kind){
            let key=row.key ?? row.name
            let value=row.kind=="password" ? (form[key] ?? "") : (row.value ?? form[key] ?? row.options?.first ?? (row.kind=="toggle" ? "false":""))
            values[key]=row.kind=="select" && !(row.options ?? []).contains(value) ? (row.options?.first ?? ""):value
        }
        rows=next;form=values
    }
    private func render(){
        busy=true
        work=Task{@MainActor in
            defer{busy=false;work=nil}
            do{let rendered=try await LoginFormContract.render(source,state:state);try Task.checkCancellation();apply(rendered);message="离线解析成功"}
            catch{message="登录表单格式或脚本暂不兼容"}
        }
    }
    private func dispatch(_ action:String){
        guard !busy,LoginFormContract.isV2(source) else{return}
        busy=true;let input=form
        work=Task{@MainActor in
            defer{busy=false;work=nil}
            do{
                let command=try await LoginFormContract.previewAction(source,action:action,state:state,form:input)
                try Task.checkCancellation()
                errors=command.errors
                if command.requestsLogin{message="脚本返回登录信息；预览模式不保存或验证登录";return}
                if command.close{rows=[];form=[:];state=[:];message="脚本要求关闭表单";return}
                if let next=command.state{let rendered=try await LoginFormContract.render(source,state:next);try Task.checkCancellation();state=next;apply(rendered)}
                message="离线动作已执行（未登录）"
            }catch{message="动作执行失败或需要尚未开放的宿主接口"}
        }
    }
}
