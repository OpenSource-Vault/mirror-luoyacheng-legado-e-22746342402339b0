import SwiftUI
import SourceCore
import NetworkCore
import StorageCore
import BookSearchCore
import WebLoginCore

@MainActor struct ExploreView:View {
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    private var eligible:[SourceDocument]{records.filter{$0.kind == .book && $0.enabled && $0.discoveryEnabled && !($0.fields["exploreUrl"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}}
    @State private var selectedID=""
    @State private var dynamic:[ExploreCategory]=[]
    @State private var work:Task<Void,Never>?
    @State private var confirm=false
    @State private var message=""
    private var selected:SourceDocument?{eligible.first{$0.id==selectedID}}
    var body:some View{
        List{
            Section{
                Picker("发现书源",selection:$selectedID){
                    Text("请选择").tag("")
                    ForEach(eligible){Text($0.name).tag($0.id)}
                }.disabled(work != nil)
                if let source=selected,ExploreCategory.usesScript(source){
                    if work != nil{Button("取消计算",role:.cancel){work?.cancel()}}
                    else{Button("计算动态分类"){confirm=true}}
                    Text("仅在明确确认后离线运行分类脚本，不能访问网络、文件或登录凭证。").font(.caption)
                }
                if !message.isEmpty{Text(message).font(.caption)}
            }
            if eligible.isEmpty{Section{ContentUnavailableView("暂无发现书源",systemImage:"safari",description:Text("请在我的 → 书源管理中导入并启用支持发现的书源。"))}}
            if let source=selected{
                let categories=ExploreCategory.usesScript(source) ? dynamic : ((try? ExploreCategory.categories(source)) ?? [])
                Section(source.name){
                    if categories.isEmpty{Text("暂无可用分类").foregroundStyle(.secondary)}
                    ForEach(categories){category in
                        NavigationLink(category.title){CategoryBooksView(source:source,category:category,transport:transport,repository:repository,allowScript:ExploreCategory.usesScript(source))}
                    }
                }
            }
        }.navigationTitle("发现")
            .toolbar{
                ToolbarItem(placement:.primaryAction){NavigationLink{BookSearchView(records:records,repository:repository,transport:transport)}label:{Label("搜索书籍",systemImage:"magnifyingglass")}}
            }
            .onAppear{if selectedID.isEmpty{selectedID=eligible.first?.id ?? ""}}
            .onChange(of:selectedID){_,_ in dynamic=[];message=""}
            .onChange(of:records){_,_ in work?.cancel();dynamic=[];if selected==nil{selectedID=eligible.first?.id ?? ""}}
            .confirmationDialog("运行此书源的分类脚本？",isPresented:$confirm,titleVisibility:.visible){Button("允许离线计算"){prepare()}}
            .onDisappear{work?.cancel()}
    }
    private func prepare(){
        guard let source=selected,let url=URL(string:source.url),let origin=HTTPSOrigin(url),work==nil else{return}
        dynamic=[];message="计算中"
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let values=try await ExploreCategory.prepare(source,permission:SearchPermission(sourceID:source.id,origin:origin),allowScript:true)
                try Task.checkCancellation()
                guard selected==source else{return}
                dynamic=values;message="\(values.count) 个分类"
            }catch is CancellationError{message="已取消"}catch{message="动态分类规则未通过兼容检查"}
        }
    }
}
@MainActor private struct CategoryBooksView:View{
    let source:SourceDocument
    let category:ExploreCategory
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    var allowScript=false
    @State private var hits:[SearchHit]=[]
    @State private var page=1
    @State private var work:Task<Void,Never>?
    @State private var confirm=false
    @State private var allowPOST=false
    @State private var allowLogin=false
    @State private var allowScriptNetwork=false
    @State private var allowFieldScripts=false
    @State private var persistVariables=false
    @State private var message=""
    var body:some View {
        List{
            Section{
                Toggle("允许 POST 请求",isOn:$allowPOST).disabled(work != nil)
                Toggle("允许执行 JS 字段",isOn:$allowFieldScripts).disabled(work != nil)
                Toggle("允许 JS 规则访问同源网络",isOn:$allowScriptNetwork).disabled(work != nil || !(allowScript || allowFieldScripts || MainSourceEngine.isMain(source)))
                Text("脚本网络默认关闭，不使用登录 Cookie。").font(.caption)
                Toggle("保存书源脚本变量",isOn:$persistVariables).disabled(work != nil)
                if (try? LoginPolicy.session(for:source)) != nil{Toggle("使用此来源的登录会话",isOn:$allowLogin).disabled(work != nil)}
                Stepper("页码 \(page)",value:$page,in:1...100).disabled(work != nil)
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                else{Button("加载该页"){confirm=true}}
                Text(message).font(.caption)
            }
            ForEach(hits){hit in
                NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository)}label:{
                    VStack(alignment:.leading,spacing:5){Text(hit.name).font(.headline);Text(hit.author+" · "+hit.sourceName).font(.caption).foregroundStyle(.secondary);if !hit.intro.isEmpty{Text(hit.intro).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)}}
                }
            }
        }.navigationTitle(category.title)
        .confirmationDialog("访问此可信书源分类？",isPresented:$confirm,titleVisibility:.visible){Button(MainSourceEngine.isMain(source) ? "允许 JS 并加载":"加载"){load()}}
        .onDisappear{work?.cancel()}
    }
    private func load(){
        let current=page,post=allowPOST,login=allowLogin,script=allowScript || allowFieldScripts || MainSourceEngine.isMain(source)
        let network=allowScriptNetwork && script
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowLogin:login,allowScriptNetwork:network,scriptStorage:persistVariables ? repository.scriptStorage:nil)
                if MainSourceEngine.isMain(source){
                    hits=try await MainSourceEngine.search(source:source,keyword:"",page:current,permission:permission.grantingScript(true),category:category,transport:transport)
                }else{
                    let plan=try await SearchPlan.prepareDiscovery(source:source,category:category,page:current,permission:permission,allowScript:script,transport:transport)
                    hits=try await plan.parseOnline(await transport.fetch(plan),transport:transport)
                }
                message="第 \(current) 页 · \(hits.count) 条结果"
            }catch is CancellationError{message="已取消"}catch{message="分类加载失败或规则暂不支持"}
        }
    }
}
