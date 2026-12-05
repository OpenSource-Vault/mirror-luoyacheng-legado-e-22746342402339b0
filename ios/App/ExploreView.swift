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
    @State private var keyword=""
    @State private var group:String?=nil
    private var shown:[SourceDocument]{eligible.filter{source in
        (group.map{source.groups.contains($0)} ?? true) && (keyword.isEmpty || source.name.localizedCaseInsensitiveContains(keyword))
    }}
    var body:some View{
        ScrollView{
            LazyVStack(spacing:0){
                if shown.isEmpty{Text("当前没有发现源！").foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.top,100)}
                ForEach(shown){source in
                    Button{
                        work?.cancel();dynamic=[];message=""
                        selectedID=selectedID==source.id ? "":source.id
                    }label:{
                        HStack{
                            Text(source.name).font(.system(size:16)).foregroundStyle(.primary)
                            Spacer()
                            if selectedID==source.id,work != nil{ProgressView()}
                            Image(systemName:selectedID==source.id ? "chevron.down":"chevron.right").font(.system(size:14)).foregroundStyle(.secondary)
                        }.padding(.horizontal,10).padding(.vertical,12).background(Color(uiColor:.secondarySystemBackground))
                    }.buttonStyle(.plain)
                    if selectedID==source.id{
                        if ExploreCategory.usesScript(source),categories.isEmpty{
                            Button(work != nil ? "取消":"加载分类"){if let work{work.cancel()}else{confirm=true}}.padding(8)
                        }
                        if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary).padding(8)}
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:90),spacing:6)],alignment:.leading,spacing:6){
                            ForEach(categories){item in
                                NavigationLink{
                                    CategoryBooksView(source:source,category:item,transport:transport,repository:repository,allowScript:ExploreCategory.usesScript(source))
                                        .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
                                }label:{
                                    Text(item.title).font(.system(size:14)).foregroundStyle(.primary)
                                        .padding(.horizontal,8).padding(.vertical,7).frame(maxWidth:.infinity)
                                        .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:3))
                                }.buttonStyle(.plain)
                            }
                        }.padding(10)
                    }
                    Divider()
                }
            }
        }.navigationTitle("发现").navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.principal){TextField("搜索",text:$keyword).textFieldStyle(.plain).font(.subheadline)}
            ToolbarItem(placement:.topBarTrailing){Menu{
                Button("全部"){group=nil}
                ForEach(SourceQuery.groups(in:records,kind:.book),id:\.self){name in Button(name){group=name}}
            }label:{Image(systemName:"square.stack")}}
        }
        .onChange(of:records){_,_ in work?.cancel();dynamic=[];selectedID=""}
        .confirmationDialog("运行此书源的分类脚本？",isPresented:$confirm,titleVisibility:.visible){
            Button("允许离线计算"){prepare()}
            Button("允许同源匿名网络并计算"){prepare(network:true)}
        }
        .onDisappear{work?.cancel()}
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
