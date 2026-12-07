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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    @State private var message=""
    @State private var categoryRequestID=UUID()
    private var selected:SourceDocument?{eligible.first{$0.id==selectedID}}
    private var categories:[ExploreCategory]{selected == nil ? []:dynamic}
    private var category:ExploreCategory?{categories.first{$0.id==categoryID} ?? categories.first}
    @State private var keyword=""
    @State private var groupPopup=false
    private var discoveryGroups:[String]{SourceQuery.groups(in:eligible,kind:.book)}
    private var shown:[SourceDocument]{eligible.filter{source in
        source.matchesHomeQuery(keyword)
    }}
    var body:some View{
        ScrollView{
            LazyVStack(spacing:12){
                if shown.isEmpty{Text("当前没有发现源！").foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.top,100)}
                ForEach(shown){source in
                    Button{
                        work?.cancel();dynamic=[];message=""
                        selectedID=selectedID==source.id ? "":source.id
                        if selectedID==source.id{prepare()}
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
                        Button("刷新"){work?.cancel();selectedID=source.id;dynamic=[];message="";prepare()}
                        if ExploreCategory.usesScript(source){Button("允许此分类脚本同源联网并重试"){selectedID=source.id;prepare(network:true)}}
                        Button("删除",role:.destructive){deleting=source}
                    }
                    if selectedID==source.id{
                        if categories.isEmpty{
                            if work != nil{HStack{ProgressView();Button("取消",role:.cancel){cancelCategories()}}.buttonStyle(.borderless).padding(8)}
                            else if !message.isEmpty{Button("重试"){prepare()}.padding(8)}
                        }
                        if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary).padding(8)}
                        OriginalExploreFlow(spacing:6){
                            ForEach(categories){item in
                                NavigationLink{
                                    CategoryBooksView(source:source,category:item,transport:transport,repository:repository,allowScript:ExploreCategory.usesScript(source))
                                        .navigationTitle(item.title).readerThemedNavigation()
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
        }.background{ReaderPageBackground()}.navigationTitle("发现").readerThemedNavigation()
        .overlay{
            if groupPopup{
                ReaderOriginalPopup(count:discoveryGroups.count+1,close:{groupPopup=false}){
                    Button{keyword="";groupPopup=false}label:{ReaderPopupRow(title:"全部",centered:true)}.buttonStyle(.plain)
                    ForEach(discoveryGroups,id:\.self){name in
                        Button{keyword="group:"+name;groupPopup=false}label:{ReaderPopupRow(title:name)}.buttonStyle(.plain)
                    }
                }
            }
        }
        .animation(reduceMotion ? nil:.easeInOut(duration:0.18),value:groupPopup)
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
        .onChange(of:records){_,_ in work?.cancel();dynamic=[];selectedID=""
            if keyword.hasPrefix("group:"),!discoveryGroups.contains(String(keyword.dropFirst(6))){keyword=""}
        }
        .onChange(of:keyword){_,_ in
            if !shown.contains(where:{$0.id==selectedID}){work?.cancel();dynamic=[];selectedID="";message=""}
        }
        .onDisappear{if work != nil{cancelCategories()};groupPopup=false}
    }
    private func change(_ action:@escaping @MainActor ()async throws->[SourceDocument]){Task{@MainActor in do{records=try await action()}catch{self.error=error.localizedDescription}}}
    private func cancelCategories(){
        categoryRequestID=UUID();work?.cancel();work=nil;message="分类加载已取消，可重试"
    }
    private func prepare(network:Bool=false){
        guard let source=selected else{return}
        work?.cancel()
        let requestID=UUID();categoryRequestID=requestID
        work=nil;dynamic=[];message=""
        guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{
            message="书源地址不是受支持的 HTTPS 地址，无法加载分类。";return
        }
        if !ExploreCategory.usesScript(source){
            do{
                dynamic=try ExploreCategory.categories(source)
                if dynamic.isEmpty{message="没有可用的分类：分类为空、格式不受支持或地址不在书源允许的域名内。"}
            }catch{message="分类规则解析失败："+error.localizedDescription}
            return
        }
        work=Task{@MainActor in
            defer{if categoryRequestID==requestID{work=nil}}
            do{
                guard try await repository.load().contains(source) else{throw SearchFailure.permission}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowScriptNetwork:network)
                let values=try await ExploreCategory.prepare(source,permission:SearchPermission(sourceID:source.id,origin:origin,allowScriptNetwork:network,authorization:lease),allowScript:true,transport:network ? transport:nil)
                try Task.checkCancellation()
                guard selected==source,categoryRequestID==requestID else{return}
                dynamic=values;message=values.isEmpty ? "脚本未返回可用分类，可能为空或返回了不支持的地址。":""
            }catch is CancellationError{}catch{if selected==source,categoryRequestID==requestID{message="分类加载失败："+error.localizedDescription+"。可重试或查看书源设置。"}}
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
    @State private var activePermission:SearchPermission?
    @State private var page=1
    @State private var work:Task<Void,Never>?
    @State private var allowPOST=false
    @State private var allowLogin=false
    @State private var allowScriptNetwork=false
    @State private var allowFieldScripts=true
    @State private var persistVariables=false
    @State private var message=""
    @State private var grid=false
    @State private var settingsExpanded=false
    @State private var advancedExpanded=false
    @StateObject private var covers=ReaderResultCoverCache()
    @State private var loadedPage:Int?
    @State private var reachedEnd=false
    @State private var pageFailed=false
    @State private var nextPageTask:Task<Void,Never>?
    @State private var initialPrompt=false
    @State private var pageActive=false
    var body:some View {
        List{
            if settingsExpanded{requestSection}
            resultSection
            if work != nil{HStack{ProgressView();Text("正在加载第 \(page) 页").font(.caption);Spacer();Button("取消",role:.cancel){cancelLoading()}}.buttonStyle(.borderless).padding(.vertical,8)}
            if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
            if pageFailed{Button("重试"){load()}.disabled(work != nil)}
            if loadedPage != nil,!hits.isEmpty,!reachedEnd,!pageFailed,work==nil{
                Color.clear.frame(height:1).id(loadedPage).onAppear{scheduleNextPage()}
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background{ReaderPageBackground()}
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){
                Button{grid.toggle()}label:{ReaderHeaderIcon(name:grid ? "list.bullet":"square.grid.2x2")}.accessibilityLabel(grid ? "切换列表":"切换网格")
            }
            ToolbarItem(placement:.topBarTrailing){Menu{
                Button("刷新"){page=1;reachedEnd=false;pageFailed=false;load()}.disabled(work != nil)
                Button("访问设置"){settingsExpanded.toggle()}
            }label:{ReaderHeaderIcon(name:"ellipsis")}}
        }
        .readerThemedNavigation()
        .onAppear{pageActive=true;if !initialPrompt{initialPrompt=true;load()}else{loadAvailableCovers()}}
        .onChange(of:covers.busy){_,busy in if !busy{loadAvailableCovers()}}
        .onChange(of:source){_,_ in nextPageTask?.cancel();work?.cancel();hits=[];loadedPage=nil;reachedEnd=true;pageFailed=true;covers.reset();message="书源已更新，请刷新"}
        .onDisappear{pageActive=false;nextPageTask?.cancel();work?.cancel();covers.cancel()}
    }
    private var resultSection:some View{
            Section{
                if hits.isEmpty{
                    Text(work != nil ? "正在加载…" : (pageFailed ? "尚未加载成功":"暂无书籍")).foregroundStyle(.secondary)
                }else if grid{
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:130),spacing:12)],alignment:.leading,spacing:12){
                        ForEach(hits){hit in
                            NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository,initialPermission:activePermission)}label:{
                                DiscoveryBookTile(hit:hit,grid:true,image:covers.image(for:hit,source:source))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical,4)
                }else{
                    ForEach(hits){hit in
                        NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository,initialPermission:activePermission)}label:{
                            DiscoveryBookTile(hit:hit,grid:false,image:covers.image(for:hit,source:source))
                        }
                    }
                }
            }
    }
    private var requestSection:some View{
        Section{
            Stepper("页码 \(page)",value:$page,in:1...100).disabled(work != nil)
            HStack{
                if work != nil{ProgressView();Button("取消",role:.cancel){cancelLoading()}}
                else{
                    Button(loadedPage==page ? "刷新本页":"加载该页",systemImage:"arrow.clockwise"){load()}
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
    private func scheduleNextPage(){
        guard pageActive,nextPageTask==nil,!reachedEnd,!pageFailed,let loadedPage,loadedPage<100 else{return}
        nextPageTask=Task{@MainActor in
            defer{nextPageTask=nil}
            do{try await Task.sleep(for:.milliseconds(200));try Task.checkCancellation()}catch{return}
            guard pageActive,work==nil,!pageFailed,!reachedEnd,self.loadedPage==loadedPage else{return}
            page=loadedPage+1;load(continuing:true)
        }
    }
    private func cancelLoading(){
        nextPageTask?.cancel();work?.cancel();covers.cancel();pageFailed=true;message="已取消，可手动重试"
    }
    private func loadAvailableCovers(){
        guard pageActive,!pageFailed,let activePermission else{return}
        covers.load(hits,sources:[source],repository:repository,transport:transport,permissions:[source.id:activePermission])
    }
    private func load(continuing:Bool=false){
        guard work==nil else{return}
        pageFailed=false
        let current=page,post=allowPOST,login=allowLogin,script=allowScript || allowFieldScripts || MainSourceEngine.isMain(source)
        let network=allowScriptNetwork && script
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard try await repository.load().contains(source),let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let permission:SearchPermission
                if continuing{
                    guard let existing=activePermission,existing.isReusable(for:source,issuer:transport.authorizationStore) else{throw SearchFailure.permission}
                    permission=existing
                }else{
                    let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:post,allowScriptNetwork:network,allowLogin:login,approvedImageCDN:origin)
                    permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:post,allowScript:script,allowLogin:login,allowScriptNetwork:network,scriptStorage:persistVariables ? repository.scriptStorage:nil,authorization:lease)
                    activePermission=permission
                }
                let result:[SearchHit]
                if MainSourceEngine.isMain(source){
                    result=try await MainSourceEngine.search(source:source,keyword:"",page:current,permission:permission.grantingScript(true),category:category,transport:transport)
                }else{
                    let plan=try await SearchPlan.prepareDiscovery(source:source,category:category,page:current,permission:permission,allowScript:script,transport:transport)
                    result=try await plan.parseOnline(await transport.fetch(plan),transport:transport)
                }
                try Task.checkCancellation()
                guard try await repository.load().contains(source),permission.isReusable(for:source,issuer:transport.authorizationStore) else{throw SearchFailure.permission}
                try Task.checkCancellation()
                let previous=hits.count
                if current==1 || loadedPage == nil || current != (loadedPage ?? 0)+1{covers.reset();hits=result;reachedEnd=result.isEmpty}
                else{var ids=Set(hits.map(\.id));hits.append(contentsOf:result.filter{ids.insert($0.id).inserted});reachedEnd=hits.count==previous}
                loadedPage=current;reachedEnd=reachedEnd || current>=100;message=hits.isEmpty ? "暂无书籍":""
                covers.load(hits,sources:[source],repository:repository,transport:transport,permissions:[source.id:permission])
            }catch is CancellationError{pageFailed=true;message="已取消，可手动重试"}catch{pageFailed=true;message="加载失败："+error.localizedDescription}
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
