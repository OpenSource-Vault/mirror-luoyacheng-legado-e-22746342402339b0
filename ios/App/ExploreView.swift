import SwiftUI
import SourceCore
import NetworkCore
import StorageCore
import BookSearchCore
import WebLoginCore

@MainActor struct ExploreView:View {
    @Binding var records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    let loginRegistry:LoginRegistry
    @Environment(\.readerChrome) private var chrome
    @State private var editing:SourceDocument?
    @State private var searching:SourceDocument?
    @State private var loggingIn:SourceDocument?
    @State private var deleting:SourceDocument?
    @State private var error:String?
    private var eligible:[SourceDocument]{SourceQuery(kind:.book,enabled:.enabled,sort:.priority).apply(to:records).filter{$0.discoveryEnabled && !($0.fields["exploreUrl"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}}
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
    @State private var groupPopup=false
    private var discoveryGroups:[String]{SourceQuery.groups(in:eligible,kind:.book)}
    private var shown:[SourceDocument]{eligible.filter{source in
        (group.map{source.groups.contains($0)} ?? true) && (keyword.isEmpty || (keyword.hasPrefix("group:") ? source.groups.contains(String(keyword.dropFirst(6))):source.name.localizedCaseInsensitiveContains(keyword)))
    }}
    var body:some View{
        ScrollView{
            LazyVStack(spacing:12){
                if shown.isEmpty{Text("当前没有发现源！").foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.top,100)}
                ForEach(shown){source in
                    Button{
                        work?.cancel();dynamic=[];message=""
                        selectedID=selectedID==source.id ? "":source.id
                    }label:{
                        HStack{
                            Text(source.name).font(.system(size:16*chrome.fontScale)).foregroundStyle(.primary).lineLimit(2)
                            Spacer()
                            if selectedID==source.id,work != nil{ProgressView()}
                            Image(systemName:selectedID==source.id ? "chevron.down":"chevron.right").font(.system(size:14)).foregroundStyle(.secondary)
                        }.padding(.horizontal,10).frame(minHeight:34).background(Color.primary.opacity(0.065),in:RoundedRectangle(cornerRadius:6))
                    }.buttonStyle(.plain).contextMenu{
                        Button("编辑"){editing=source}
                        Button("置顶"){change{try await repository.moveSources(ids:[source.id],toTop:true)}}
                        if (try? LoginPolicy(source:source)) != nil{Button("登录"){loggingIn=source}}
                        Button("搜索"){searching=source}
                        Button("刷新"){work?.cancel();selectedID=source.id;dynamic=[];message="";if ExploreCategory.usesScript(source){confirm=true}}
                        Button("删除",role:.destructive){deleting=source}
                    }
                    if selectedID==source.id{
                        if ExploreCategory.usesScript(source),categories.isEmpty{
                            Button(work != nil ? "取消":"加载分类"){if let work{work.cancel()}else{confirm=true}}.padding(8)
                        }
                        if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary).padding(8)}
                        OriginalExploreFlow(spacing:6){
                            ForEach(categories){item in
                                NavigationLink{
                                    CategoryBooksView(source:source,category:item,transport:transport,repository:repository,allowScript:ExploreCategory.usesScript(source))
                                        .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
                                }label:{
                                    Text(item.title).font(.system(size:14)).foregroundStyle(.primary)
                                        .padding(.horizontal,12).padding(.vertical,7)
                                        .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:3))
                                }.buttonStyle(.plain)
                            }
                        }.padding(10)
                    }
                }
            }.padding(.horizontal,16).padding(.vertical,12)
        }.background{ReaderPageBackground()}.navigationTitle("发现").navigationBarTitleDisplayMode(.inline)
        .overlay{
            if groupPopup{
                ReaderOriginalPopup(count:discoveryGroups.count+1,close:{groupPopup=false}){
                    Button{group=nil;keyword="";groupPopup=false}label:{ReaderPopupRow(title:"全部")}.buttonStyle(.plain)
                    ForEach(discoveryGroups,id:\.self){name in
                        Button{group=name;keyword="";groupPopup=false}label:{ReaderPopupRow(title:name)}.buttonStyle(.plain)
                    }
                }
            }
        }
        .toolbar{
            ToolbarItem(placement:.principal){ReaderHeaderSearch(placeholder:"筛选发现源",text:$keyword)}
            ToolbarItem(placement:.topBarTrailing){
                Button{groupPopup.toggle()}label:{ReaderHeaderIcon(name:"rectangle.3.group")}.tint(chrome.headerInk).accessibilityLabel("发现源分组")
            }
        }
        .sheet(item:$editing){source in SourceFieldEditor(kind:.book,original:source,repository:repository){records=$0}}
        .sheet(item:$searching){source in NavigationStack{BookSearchView(records:[source],repository:repository,transport:transport,initialSourceID:source.id)}}
        .sheet(item:$loggingIn){source in if let policy=try? LoginPolicy(source:source){NavigationStack{WebLoginView(policy:policy,registry:loginRegistry)}}}
        .confirmationDialog("删除发现源？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){Button("删除",role:.destructive){if let source=deleting{change{try await repository.delete(ids:[source.id])};deleting=nil}}}message:{Text("同时删除对应书源："+(deleting?.name ?? ""))}
        .alert("发现",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        .onChange(of:records){_,_ in work?.cancel();dynamic=[];selectedID="";if let group,!discoveryGroups.contains(group){self.group=nil}}
        .confirmationDialog("运行此书源的分类脚本？",isPresented:$confirm,titleVisibility:.visible){
            Button("允许离线计算"){prepare()}
            Button("允许同源匿名网络并计算"){prepare(network:true)}
        }
        .onDisappear{work?.cancel()}
    }
    private func change(_ action:@escaping @MainActor ()async throws->[SourceDocument]){Task{@MainActor in do{records=try await action()}catch{self.error=error.localizedDescription}}}
    private func prepare(network:Bool=false){
        guard let source=selected,let url=URL(string:source.url),let origin=HTTPSOrigin(url),work==nil else{return}
        dynamic=[];message="计算中"
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowScriptNetwork:network)
                let values=try await ExploreCategory.prepare(source,permission:SearchPermission(sourceID:source.id,origin:origin,allowScriptNetwork:network,authorization:lease),allowScript:true,transport:network ? transport:nil)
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
    @State private var advancedExpanded=false
    @StateObject private var covers=ReaderResultCoverCache()
    @State private var coverConfirm=false
    @State private var loadedPage:Int?
    @State private var initialPrompt=false
    var body:some View {
        List{
            if settingsExpanded{requestSection}
            resultSection
            if work != nil{HStack{ProgressView();Button("取消"){work?.cancel()}}}
            else if loadedPage != nil,!hits.isEmpty{Button("加载更多"){page=min(100,(loadedPage ?? 1)+1);confirm=true}.disabled((loadedPage ?? 0)>=100)}
            if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
        }.listStyle(.plain).scrollContentBackground(.hidden).background{ReaderPageBackground()}
        .toolbar{ToolbarItem(placement:.topBarTrailing){Menu{
            Button("刷新"){page=1;confirm=true}.disabled(work != nil)
            Button(grid ? "列表":"宫格"){grid.toggle()}
            Button("访问设置"){settingsExpanded.toggle()}
        }label:{ReaderHeaderIcon(name:"ellipsis")}}}
        .onAppear{if !initialPrompt{initialPrompt=true;confirm=true}}
        .confirmationDialog("访问此可信书源分类？",isPresented:$confirm,titleVisibility:.visible){Button(MainSourceEngine.isMain(source) ? "允许 JS 并加载":"加载"){load()}}
        .confirmationDialog("加载发现结果封面？",isPresented:$coverConfirm,titleVisibility:.visible){
            Button("加载（最多 24 张）"){covers.load(hits,sources:[source],repository:repository,transport:transport)}
        }message:{Text("仅匿名访问当前书源的同源 HTTPS 图片，不使用登录 Cookie、脚本或跨域地址。")}
        .onChange(of:source){_,_ in work?.cancel();hits=[];loadedPage=nil;covers.reset();message="书源已更新，请重新加载"}
        .onDisappear{work?.cancel();covers.cancel()}
    }
    private var resultSection:some View{
            Section{
                HStack{
                    Text(loadedPage.map{"第 \($0) 页 · \(hits.count) 本"} ?? "尚未加载").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button{grid.toggle()}label:{Image(systemName:grid ? "list.bullet":"square.grid.2x2")}
                        .buttonStyle(.plain).accessibilityLabel(grid ? "切换列表":"切换网格")
                }
                if !hits.isEmpty{
                    HStack{
                        Button("加载封面"){coverConfirm=true}.disabled(!covers.canLoad(hits,sources:[source]) || work != nil)
                        Spacer()
                        if covers.busy{Button("取消"){covers.cancel()}}
                        else if !covers.status.isEmpty{Text(covers.status).font(.caption).foregroundStyle(.secondary)}
                    }.buttonStyle(.borderless)
                }
                if hits.isEmpty{
                    Text(loadedPage==nil ? "确认加载后显示书籍":"该页暂无书籍").foregroundStyle(.secondary)
                }else if grid{
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:130),spacing:12)],alignment:.leading,spacing:12){
                        ForEach(hits){hit in
                            NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository)}label:{
                                DiscoveryBookTile(hit:hit,grid:true,image:covers.image(for:hit,source:source))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical,4)
                }else{
                    ForEach(hits){hit in
                        NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository)}label:{
                            DiscoveryBookTile(hit:hit,grid:false,image:covers.image(for:hit,source:source))
                        }
                    }
                }
            }footer:{Text("默认使用本地封面；确认后可分批加载同源图片。")}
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
            DisclosureGroup("访问授权与高级设置",isExpanded:$advancedExpanded){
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
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:post,allowScriptNetwork:network,allowLogin:login)
                let permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowLogin:login,allowScriptNetwork:network,scriptStorage:persistVariables ? repository.scriptStorage:nil,authorization:lease)
                let result:[SearchHit]
                if MainSourceEngine.isMain(source){
                    result=try await MainSourceEngine.search(source:source,keyword:"",page:current,permission:permission.grantingScript(true),category:category,transport:transport)
                }else{
                    let plan=try await SearchPlan.prepareDiscovery(source:source,category:category,page:current,permission:permission,allowScript:script,transport:transport)
                    result=try await plan.parseOnline(await transport.fetch(plan),transport:transport)
                }
                try Task.checkCancellation()
                if current==1 || loadedPage == nil || current != (loadedPage ?? 0)+1{covers.reset();hits=result}else{var ids=Set(hits.map(\.id));hits.append(contentsOf:result.filter{ids.insert($0.id).inserted})};loadedPage=current;message=result.isEmpty ? "该页暂无书籍":"加载完成"
            }catch is CancellationError{message="已取消"}catch{message="分类加载失败或规则暂不支持"}
        }
    }
}

private struct OriginalExploreFlow:Layout{
    var spacing:CGFloat=6
    private func positions(_ proposal:ProposedViewSize,_ subviews:Subviews)->(CGSize,[CGPoint]){
        let width=proposal.width ?? 320
        var x:CGFloat=0,y:CGFloat=0,row:CGFloat=0,maxWidth:CGFloat=0
        var points:[CGPoint]=[]
        for item in subviews{
            let size=item.sizeThatFits(ProposedViewSize(width:width,height:nil))
            if x>0 && x+size.width>width{x=0;y+=row+spacing;row=0}
            points.append(CGPoint(x:x,y:y));maxWidth=max(maxWidth,x+size.width);row=max(row,size.height);x+=size.width+spacing
        }
        return (CGSize(width:proposal.width ?? maxWidth,height:y+row),points)
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) -> CGSize{positions(proposal,subviews).0}
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()){
        let (_,points)=positions(ProposedViewSize(width:bounds.width,height:nil),subviews)
        for (index,item) in subviews.enumerated(){item.place(at:CGPoint(x:bounds.minX+points[index].x,y:bounds.minY+points[index].y),anchor:.topLeading,proposal:ProposedViewSize(width:bounds.width,height:nil))}
    }
}
