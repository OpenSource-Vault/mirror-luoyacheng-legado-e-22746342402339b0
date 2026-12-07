import SwiftUI
import SourceCore
import NetworkCore
import BookSearchCore
import WebLoginCore
import ContentCore
import SigmaCore
import StorageCore

@MainActor struct SourceCheckView:View {
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    var initialSourceID:String?=nil
    @State private var initialized=false
    @State private var selected=Set<String>()
    @AppStorage(SourceCheckHistory.key) private var historyData=Data()
    @State private var completed=0
    @State private var reports:[String]=[]
    @State private var keyword=""
    @State private var includeDetail=true
    @State private var includeContent=false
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
                NavigationLink("选择可信书源（\(selected.count)/12）"){
                    List(sources){source in
                        Button{
                            if selected.contains(source.id){selected.remove(source.id)}
                            else if selected.count<12{selected.insert(source.id)}
                        }label:{
                            HStack{Text(source.name);Spacer();Image(systemName:selected.contains(source.id) ? "checkmark.circle.fill":"circle")}
                        }.disabled(!selected.contains(source.id) && selected.count>=12)
                    }.navigationTitle("选择书源").readerThemedNavigation()
                }
                TextField("输入测试书名",text:$keyword)
                Toggle("继续检测首条结果详情与目录",isOn:$includeDetail)
                Toggle("检测首个可读章节",isOn:$includeContent).disabled(!includeDetail)
                Toggle("允许 POST",isOn:$allowPOST)
                Toggle("允许 JS 搜索、详情和目录规则",isOn:$allowScript)
                Toggle("允许 JS 规则访问同源网络",isOn:$allowScriptNetwork).disabled(!allowScript)
                Toggle("使用此来源的登录会话",isOn:$allowLogin)
            }.disabled(work != nil)
            Section{
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                else{Button("开始检测"){confirm=true}.disabled(selected.isEmpty || keyword.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || keyword.utf8.count>512)}
                if !message.isEmpty{Text(message)}
                ForEach(Array(reports.enumerated()),id:\.offset){item in Text(item.element).font(.caption)}
                Text("按顺序检测最多 12 个明确选择的书源；JS 字段需要授权，不自动修改启用状态。空结果不证明失效。正文检测完整加载第一个未标记付费/卷名的章节及其分页，不写缓存，不验证自动登录。检测通过不等于与 Android 原版等效。").font(.caption)
            }
        }.navigationTitle("书源检测").readerThemedNavigation()
        .task{if !initialized{initialized=true;if let id=initialSourceID,sources.contains(where:{$0.id==id}){selected.insert(id)}}}
        .confirmationDialog("向所选可信网站逐一发送测试关键词？",isPresented:$confirm,titleVisibility:.visible){Button("检测"){run()}}
        .onDisappear{work?.cancel()}
    }
    private func run(){
        let chosen=sources.filter{selected.contains($0.id)}
        guard !chosen.isEmpty,chosen.count<=12 else{return}
        let key=keyword,detail=includeDetail,content=includeDetail && includeContent,script=allowScript,post=allowPOST,login=allowLogin,network=allowScript && allowScriptNetwork
        message="检测中";completed=0;reports=[]
        work=Task{@MainActor in
            defer{work=nil}
            for source in chosen{
                if Task.isCancelled{message="已取消，保留已完成结果";return}
                guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{
                    reports.append(source.name+"：不符合 HTTPS 要求");completed+=1;continue
                }
                do{
                    let authenticated=login && ((try? LoginPolicy.session(for:source)) != nil)
                    let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:post,allowScriptNetwork:network,allowLogin:authenticated)
                    let permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowLogin:authenticated,allowScriptNetwork:network,authorization:lease)
                    let client=transport
                    let probe:(@Sendable (BookDetail,SearchPermission)async throws->Bool?)?
                    if content{
                        probe={ detail,grant in
                            guard let chapter=detail.chapters.first(where:{$0.fields["isVip"] != .bool(true) && $0.fields["isPay"] != .bool(true) && $0.fields["isVolume"] != .bool(true)}) else{return nil}
                            let plan=try ChapterContentPlan(source:source,book:detail.book,chapter:chapter,permission:grant,knownChapters:detail.chapters)
                            let value=try await ChapterLoader(transport:client).load(plan,refresh:true)
                            return !value.text.isEmpty
                        }
                    }else{probe=nil}
                    let result=try await SourceChecker(transport:transport).check(source:source,keyword:key,permission:permission,includeDetail:detail,allowScript:script,probe:probe)
                    try Task.checkCancellation()
                    var history=SourceCheckHistory(data:historyData)
                    history.record(source,stage:result.stage,detail:detail)
                    historyData=history.encoded()
                    let label=history.result(source).map{SourceCheckHistory.label($0)} ?? result.stage.rawValue
                    reports.append(source.name+"："+label+" · 搜索 \(result.count) 本 / 目录 \(result.chapters) 章"+(result.failure.map{" · "+$0} ?? ""))
                }catch is CancellationError{message="已取消，保留已完成结果";return}
                catch{
                    if Task.isCancelled{message="已取消，保留已完成结果";return}
                    reports.append(source.name+"：检测未完成")
                }
                completed+=1;message="已检测 \(completed)/\(chosen.count)"
            }
            message="检测结束 · \(completed)/\(chosen.count)"
        }
    }
}
