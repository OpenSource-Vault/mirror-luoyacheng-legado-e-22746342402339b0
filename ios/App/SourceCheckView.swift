import SwiftUI
import SourceCore
import NetworkCore
import BookSearchCore

@MainActor struct SourceCheckView:View {
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    @State private var id=""
    @State private var keyword=""
    @State private var includeDetail=true
    @State private var allowPOST=false
    @State private var allowScript=false
    @State private var allowLogin=false
    @State private var allowScriptNetwork=false
    @State private var confirm=false
    @State private var work:Task<Void,Never>?
    @State private var message=""
    private var sources:[SourceDocument]{records.filter{$0.kind == .book && $0.enabled && $0.bookType == .text}}
    var body:some View {
        Form{
            Section("检测设置"){
                Picker("书源",selection:$id){Text("请选择").tag("");ForEach(sources){Text($0.name).tag($0.id)}}
                TextField("输入测试书名",text:$keyword)
                Toggle("继续检测首条结果详情与目录",isOn:$includeDetail)
                Toggle("允许 POST",isOn:$allowPOST)
                Toggle("允许 JS 搜索、详情和目录规则",isOn:$allowScript)
                Toggle("允许独立 JS 源访问同源网络",isOn:$allowScriptNetwork).disabled(!allowScript)
                Toggle("使用此来源的手动登录会话",isOn:$allowLogin)
            }.disabled(work != nil)
            Section{
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                else{Button("开始检测"){confirm=true}.disabled(id.isEmpty || keyword.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || keyword.utf8.count>512)}
                Text(message)
                Text("仅检测指定书源；JS 字段需要授权，不自动修改启用状态。空结果不证明失效；不验证正文和登录。").font(.caption)
            }
        }.navigationTitle("书源检测")
        .confirmationDialog("向所选可信网站发送测试关键词？",isPresented:$confirm,titleVisibility:.visible){Button("检测"){run()}}
        .onDisappear{work?.cancel()}
    }
    private func run(){
        guard let source=sources.first(where:{$0.id==id}),let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{message="来源不符合 HTTPS 要求";return}
        let key=keyword,detail=includeDetail,script=allowScript,permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:allowPOST,allowLogin:allowLogin,allowScriptNetwork:allowScript && allowScriptNetwork)
        message="检测中"
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let result=try await SourceChecker(transport:transport).check(source:source,keyword:key,permission:permission,includeDetail:detail,allowScript:script)
                switch result.stage{
                case .searchFailed:message="搜索请求或解析失败"
                case .empty:message="搜索返回空列表，不能据此判定失效"
                case .searchOnly:message="搜索通过：\(result.count) 条；详情/目录未通过或未检测"
                case .detailAndTOC:message="搜索与详情目录通过：\(result.count) 条结果，首条目录 \(result.chapters) 章"
                }
            }catch is CancellationError{message="已取消"}catch{message="来源或规则不符合当前兼容范围"}
        }
    }
}
