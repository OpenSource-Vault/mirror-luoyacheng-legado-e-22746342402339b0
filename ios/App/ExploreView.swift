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
    @State private var categoryID=""
    @State private var dynamic:[ExploreCategory]=[]
    @State private var work:Task<Void,Never>?
    @State private var confirm=false
    @State private var message=""
    private var selected:SourceDocument?{eligible.first{$0.id==selectedID}}
    private var categories:[ExploreCategory]{
        guard let source=selected else{return []}
        return ExploreCategory.usesScript(source) ? dynamic : ((try? ExploreCategory.categories(source)) ?? [])
    }
    private var category:ExploreCategory?{categories.first{$0.id==categoryID} ?? categories.first}
    var body:some View{
        VStack(spacing:0){
            sourceHeader
            if let source=selected,let category{
                categoryStrip
                CategoryBooksView(source:source,category:category,transport:transport,repository:repository,allowScript:ExploreCategory.usesScript(source))
                    .id("\(source.id.utf8.count):\(source.id)\(category.id)")
            }else{
                ContentUnavailableView(eligible.isEmpty ? "暂无发现书源":"暂无可用分类",systemImage:"safari",description:Text(eligible.isEmpty ? "请在我的 → 书源管理中导入并启用发现书源。":"选择其他书源，或授权计算动态分类。"))
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.background(Color(uiColor:.systemGroupedBackground))
            .navigationTitle("发现")
            .toolbar{
                ToolbarItem(placement:.primaryAction){NavigationLink{BookSearchView(records:records,repository:repository,transport:transport)}label:{Label("搜索书籍",systemImage:"magnifyingglass")}}
            }
            .onAppear{if selectedID.isEmpty{selectedID=eligible.first?.id ?? ""}}
            .onChange(of:selectedID){_,_ in work?.cancel();dynamic=[];categoryID="";message=""}
            .onChange(of:records){_,_ in work?.cancel();dynamic=[];categoryID="";if selected==nil{selectedID=eligible.first?.id ?? ""}}
            .confirmationDialog("运行此书源的分类脚本？",isPresented:$confirm,titleVisibility:.visible){
                Button("允许离线计算"){prepare()}
                Button("允许同源匿名网络并计算"){prepare(network:true)}
            }message:{Text("网络计算仅允许同源 GET、最多六次脚本请求，不使用登录凭证。")}
            .onDisappear{work?.cancel()}
    }
    private var sourceHeader:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                Picker("发现书源",selection:$selectedID){
                    Text("请选择").tag("")
                    ForEach(eligible){Text($0.name).tag($0.id)}
                }.pickerStyle(.menu).disabled(work != nil)
                Spacer()
                Text("\(eligible.count) 个书源 · \(categories.count) 类").font(.caption).foregroundStyle(.secondary)
            }
            if let source=selected,ExploreCategory.usesScript(source){
                if work != nil{Button("取消计算",role:.cancel){work?.cancel()}}
                else{Button("计算 / 刷新动态分类",systemImage:"arrow.clockwise"){confirm=true}}
                Text("分类脚本默认离线；可单独授权同源网络。若加载分类也需要网络，请在分类请求设置中授权。").font(.caption).foregroundStyle(.secondary)
            }
            if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
        }.padding(.horizontal,16).padding(.vertical,8)
    }
    private var categoryStrip:some View{
        ScrollView(.horizontal,showsIndicators:false){
            HStack(spacing:8){
                ForEach(categories){item in
                    Button{categoryID=item.id}label:{
                        ReaderPill(title:item.title,selected:item.id==category?.id)
                    }.buttonStyle(.plain)
                    .accessibilityAddTraits(item.id==category?.id ? .isSelected:[])
                }
            }.padding(.horizontal,16).padding(.vertical,4)
        }.accessibilityLabel("发现分类")
    }
    private func prepare(network:Bool=false){
        guard let source=selected,let url=URL(string:source.url),let origin=HTTPSOrigin(url),work==nil else{return}
        dynamic=[];message="计算中"
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let values=try await ExploreCategory.prepare(source,permission:SearchPermission(sourceID:source.id,origin:origin,allowScriptNetwork:network),allowScript:true,transport:network ? transport:nil)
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
    @State private var grid=false
    @State private var settingsExpanded=false
    @State private var loadedPage:Int?
    var body:some View {
        List{
            requestSection
            resultSection
        }.listStyle(.insetGrouped)
        .confirmationDialog("访问此可信书源分类？",isPresented:$confirm,titleVisibility:.visible){Button(MainSourceEngine.isMain(source) ? "允许 JS 并加载":"加载"){load()}}
        .onChange(of:source){_,_ in work?.cancel();hits=[];loadedPage=nil;message="书源已更新，请重新加载"}
        .onDisappear{work?.cancel()}
    }
    private var resultSection:some View{
            Section{
                HStack{
                    Text(loadedPage.map{"第 \($0) 页 · \(hits.count) 本"} ?? "尚未加载").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button{grid.toggle()}label:{Image(systemName:grid ? "list.bullet":"square.grid.2x2")}
                        .buttonStyle(.plain).accessibilityLabel(grid ? "切换列表":"切换网格")
                }
                if hits.isEmpty{
                    Text(loadedPage==nil ? "确认加载后显示书籍":"该页暂无书籍").foregroundStyle(.secondary)
                }else if grid{
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:130),spacing:12)],alignment:.leading,spacing:12){
                        ForEach(hits){hit in
                            NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository)}label:{
                                DiscoveryBookTile(hit:hit,grid:true)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical,4)
                }else{
                    ForEach(hits){hit in
                        NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository)}label:{
                            DiscoveryBookTile(hit:hit,grid:false)
                        }
                    }
                }
            }footer:{Text("卡片使用本地占位图，不自动请求第三方封面。")}
    }
    private var requestSection:some View{
        Section{
            Stepper("页码 \(page)",value:$page,in:1...100).disabled(work != nil)
            HStack{
                if work != nil{ProgressView();Button("取消",role:.cancel){work?.cancel()}}
                else{
                    Button(loadedPage==page ? "刷新本页":"加载该页",systemImage:"arrow.clockwise"){confirm=true}
                }
                Spacer()
                if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
            }.buttonStyle(.borderless)
            DisclosureGroup("访问授权与高级设置",isExpanded:$settingsExpanded){
                Toggle("允许 POST 请求",isOn:$allowPOST)
                Toggle("允许执行 JS 字段",isOn:$allowFieldScripts)
                Toggle("允许 JS 规则访问同源网络",isOn:$allowScriptNetwork).disabled(!(allowScript || allowFieldScripts || MainSourceEngine.isMain(source)))
                Toggle("保存书源脚本变量",isOn:$persistVariables)
                if (try? LoginPolicy.session(for:source)) != nil{Toggle("使用此来源的登录会话",isOn:$allowLogin)}
                Text("脚本网络默认关闭，不使用登录 Cookie。").font(.caption)
            }.disabled(work != nil)
        }
    }
    private func load(){
        guard work==nil else{return}
        let current=page,post=allowPOST,login=allowLogin,script=allowScript || allowFieldScripts || MainSourceEngine.isMain(source)
        let network=allowScriptNetwork && script
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowLogin:login,allowScriptNetwork:network,scriptStorage:persistVariables ? repository.scriptStorage:nil)
                let result:[SearchHit]
                if MainSourceEngine.isMain(source){
                    result=try await MainSourceEngine.search(source:source,keyword:"",page:current,permission:permission.grantingScript(true),category:category,transport:transport)
                }else{
                    let plan=try await SearchPlan.prepareDiscovery(source:source,category:category,page:current,permission:permission,allowScript:script,transport:transport)
                    result=try await plan.parseOnline(await transport.fetch(plan),transport:transport)
                }
                try Task.checkCancellation()
                hits=result;loadedPage=current;message="加载完成"
            }catch is CancellationError{message="已取消"}catch{message="分类加载失败或规则暂不支持"}
        }
    }
}
