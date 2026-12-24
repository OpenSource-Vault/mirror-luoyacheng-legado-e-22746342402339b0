// SPDX-License-Identifier: GPL-3.0-only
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
    let showsNavigationTitle:Bool
    @StateObject private var browseState:ExploreBrowseState
    @Environment(\.readerChrome) private var chrome
    @State private var openedSource:SourceDocument?
    @State private var editing:SourceDocument?
    @State private var searching:SourceDocument?
    @State private var loggingIn:SourceDocument?
    @State private var deleting:SourceDocument?
    @State private var error:String?

    init(records:Binding<[SourceDocument]>,transport:AnonymousSearchTransport,repository:SourceRepository,
         loginRegistry:LoginRegistry,browseState:ExploreBrowseState?=nil,showsNavigationTitle:Bool=true){
        _records=records;self.transport=transport;self.repository=repository;self.loginRegistry=loginRegistry
        self.showsNavigationTitle=showsNavigationTitle
        _browseState=StateObject(wrappedValue:browseState ?? ExploreBrowseState())
    }
    private var eligible:[SourceDocument]{
        SourceQuery(kind:.book,enabled:.enabled,sort:.priority).apply(to:records).filter{
            $0.discoveryEnabled && !($0.fields["exploreUrl"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
    }
    private var discoveryGroups:[String]{SourceQuery.groups(in:eligible,kind:.book)}
    private var shown:[SourceDocument]{eligible.filter{source in
        (browseState.sourceGroup == nil || source.groups.contains(browseState.sourceGroup ?? "")) && source.matchesHomeQuery(browseState.keyword)
    }}
    var body:some View{
        if showsNavigationTitle{
            sourceList.searchable(text:$browseState.keyword,placement:.navigationBarDrawer(displayMode:.always),prompt:"筛选发现源")
        }else{
            sourceList.safeAreaInset(edge:.top,spacing:0){
                SourceFilterField(text:$browseState.keyword,prompt:"筛选发现源")
                    .frame(height:52).padding(.horizontal,8).background{ReaderPageBackground()}
            }.scrollDismissesKeyboard(.interactively)
        }
    }
    private var sourceList:some View{
        List{
            if shown.isEmpty{
                ContentUnavailableView(eligible.isEmpty ? "暂无发现源":"没有匹配的发现源",systemImage:"safari",
                    description:Text(eligible.isEmpty ? "在书源管理中添加或启用带分类的书源。":"试试其他关键词或分组。"))
            }
            Section{
                ForEach(shown){source in
                    Button{openedSource=source}label:{
                        HStack(spacing:14){
                            Image(systemName:"books.vertical").font(.title3).foregroundStyle(chrome.accent).frame(width:30)
                            VStack(alignment:.leading,spacing:4){
                                Text(source.name).font(.system(size:16*chrome.fontScale)).foregroundStyle(.primary).lineLimit(2)
                                if !source.groups.isEmpty{Text(source.groups.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                            }
                            Spacer(minLength:0)
                        }.frame(maxWidth:.infinity,minHeight:50,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("discover.source."+source.id)
                    .contextMenu{
                        Button("编辑",systemImage:"pencil"){editing=source}
                        Button("置顶",systemImage:"pin"){change{try await repository.moveSources(ids:[source.id],toTop:true)}}
                        if (try? LoginPolicy(source:source)) != nil{Button("登录",systemImage:"person.crop.circle"){loggingIn=source}}
                        Button("搜索",systemImage:"magnifyingglass"){searching=source}
                        Button("刷新分类",systemImage:"arrow.clockwise"){browseState.invalidate(source.id);openedSource=source}
                        Button("删除",systemImage:"trash",role:.destructive){deleting=source}
                    }
                }
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden).background{ReaderPageBackground()}
        .navigationTitle(showsNavigationTitle ? "发现":"").readerThemedNavigation(root:true)

        .toolbar{
            ToolbarItem(placement:.topBarTrailing){
                ReaderAnchoredMenu(title:"发现源分组",symbol:"rectangle.3.group",width:260){
                    ReaderMenuButton(title:"全部",symbol:"square.grid.2x2",selected:browseState.sourceGroup==nil){browseState.sourceGroup=nil}
                    ForEach(discoveryGroups,id:\.self){name in
                        ReaderMenuButton(title:name,symbol:"folder",selected:browseState.sourceGroup==name){browseState.sourceGroup=name}
                    }
                }
            }
            ToolbarItem(placement:.topBarTrailing){
                NavigationLink{SourceManagerView(kind:.book,records:$records,repository:repository,loginRegistry:loginRegistry,transport:transport)}label:{ReaderHeaderIcon(name:"slider.horizontal.3")}
                    .accessibilityLabel("发现源管理")
            }
        }
        .navigationDestination(isPresented:Binding(get:{openedSource != nil},set:{if !$0{openedSource=nil}})){
            if let source=openedSource{
                SourceDiscoveryView(initialSource:source,records:$records,transport:transport,repository:repository,
                                    loginRegistry:loginRegistry,browseState:browseState)
            }
        }
        .sheet(item:$editing){source in SourceFieldEditor(kind:.book,original:source,repository:repository){records=$0}}
        .sheet(item:$searching){source in NavigationStack{BookSearchView(records:[source],repository:repository,transport:transport,initialSourceID:source.id)}}
        .sheet(item:$loggingIn){source in if let policy=try? LoginPolicy(source:source){NavigationStack{WebLoginView(policy:policy,registry:loginRegistry)}}}
        .confirmationDialog("删除发现源？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){
            Button("删除",role:.destructive){if let source=deleting{change{try await repository.delete(ids:[source.id])};deleting=nil}}
        }message:{Text("同时删除对应书源："+(deleting?.name ?? ""))}
        .alert("发现",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        .onChange(of:records){_,_ in
            browseState.reconcile(records)
            if let group=browseState.sourceGroup,!discoveryGroups.contains(group){browseState.sourceGroup=nil}
        }
    }
    private func change(_ action:@escaping @MainActor ()async throws->[SourceDocument]){
        Task{@MainActor in do{records=try await action()}catch{self.error=error.localizedDescription}}
    }
}

/// A source opens its own category page. Pushing a category never toggles the
/// source row or rebuilds the root navigation history.
@MainActor private struct SourceDiscoveryView:View{
    let initialSource:SourceDocument
    @Binding var records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    let loginRegistry:LoginRegistry
    @ObservedObject var browseState:ExploreBrowseState
    @State private var categories:[ExploreCategory]=[]
    @State private var work:Task<Void,Never>?
    @State private var requestID=UUID()
    @State private var message=""
    @State private var attempted=false
    @State private var resumeLoading=false
    @State private var visible=false
    @State private var editing:SourceDocument?
    @State private var loggingIn:SourceDocument?
    private var source:SourceDocument?{records.first{$0.id==initialSource.id && $0.enabled && $0.discoveryEnabled}}
    var body:some View{
        List{
            if source==nil{
                ContentUnavailableView("发现源不可用",systemImage:"books.vertical",description:Text("这个书源已被停用或移除，请返回选择其他来源。"))
            }else{
                if work != nil{
                    HStack(spacing:12){ProgressView();Text("正在加载分类");Spacer();Button("取消",role:.cancel){cancelLoading(userInitiated:true)}}
                        .buttonStyle(.borderless).accessibilityIdentifier("discover.categories.loading")
                }
                if !message.isEmpty{
                    Section{
                        Text(message).font(.subheadline).foregroundStyle(.secondary)
                        if work==nil{Button("重新加载",systemImage:"arrow.clockwise"){prepare()}.accessibilityIdentifier("discover.categories.retry")}
                    }
                }
                if let source,!categories.isEmpty{
                    Section("分类"){
                        ForEach(categories){category in
                            NavigationLink{
                                CategoryBooksView(source:source,category:category,transport:transport,repository:repository,
                                                  allowScript:ExploreCategory.usesScript(source))
                                    .navigationTitle(category.title).readerThemedNavigation()
                            }label:{Label(category.title,systemImage:"text.book.closed").foregroundStyle(.primary).frame(minHeight:44)}
                        }
                    }
                }else if work==nil,message.isEmpty,source != nil{
                    ContentUnavailableView("暂无分类",systemImage:"square.grid.2x2",description:Text("该书源没有返回可用的分类。"))
                    Button("重新加载",systemImage:"arrow.clockwise"){prepare()}
                }
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden).background{ReaderPageBackground()}
        .navigationTitle(source?.name ?? initialSource.name).readerThemedNavigation()
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){
                Menu{
                    Button("刷新分类",systemImage:"arrow.clockwise"){prepare()}.disabled(source==nil || work != nil)
                    if let source{
                        Button("编辑书源",systemImage:"pencil"){editing=source}
                        if (try? LoginPolicy(source:source)) != nil{Button("登录",systemImage:"person.crop.circle"){loggingIn=source}}
                    }
                }label:{ReaderHeaderIcon(name:"ellipsis")}.accessibilityLabel("分类操作")
            }
        }
        .sheet(item:$editing){source in SourceFieldEditor(kind:.book,original:source,repository:repository){records=$0}}
        .sheet(item:$loggingIn){source in if let policy=try? LoginPolicy(source:source){NavigationStack{WebLoginView(policy:policy,registry:loginRegistry)}}}
        .onAppear{
            visible=true
            if let source,let saved=browseState.categories(for:source),!resumeLoading{categories=saved;attempted=true}
            if !attempted || resumeLoading{resumeLoading=false;prepare()}
        }
        .onChange(of:source){_,_ in
            cancelLoading(userInitiated:false);categories=[];attempted=false;browseState.invalidate(initialSource.id)
            if visible{prepare()}
        }
        .onDisappear{
            visible=false;resumeLoading=work != nil;cancelLoading(userInitiated:false)
        }
    }
    private func cancelLoading(userInitiated:Bool){
        requestID=UUID();work?.cancel();work=nil
        if userInitiated{resumeLoading=false;message="分类加载已取消，可重新加载。"}
    }
    private func prepare(){
        guard let source else{return}
        cancelLoading(userInitiated:false);attempted=true;message=""
        guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{
            message="书源地址不可用，请在书源设置中检查地址。";return
        }
        let token=UUID();requestID=token
        work=Task{@MainActor in
            defer{if requestID==token{work=nil}}
            do{
                guard try await repository.load().contains(source) else{throw SearchFailure.permission}
                try Task.checkCancellation()
                guard visible,requestID==token,self.source==source else{return}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowScriptNetwork:true)
                let permission=SearchPermission(sourceID:source.id,origin:origin,allowScriptNetwork:true,authorization:lease)
                let values=try await ExploreCategory.prepare(source,permission:permission,allowScript:true,transport:transport)
                try Task.checkCancellation()
                guard try await repository.load().contains(source),lease.isActive(capability:.page) else{throw SearchFailure.permission}
                guard visible,requestID==token,self.source==source else{return}
                categories=values;browseState.save(values,for:source)
                message=values.isEmpty ? "书源没有返回可用分类，请检查规则后重试。":""
            }catch is CancellationError{}catch{
                if visible,requestID==token,self.source==source{message="分类加载失败："+error.localizedDescription}
            }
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
    @State private var allowPOST=true
    @State private var allowLogin=false
    @State private var allowScriptNetwork=true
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
    @State private var requestID=UUID()
    @State private var nextPageRequestID=UUID()
    @State private var initialPrompt=false
    @State private var pageActive=false
    @State private var resumeLoading=false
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
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background{ReaderPageBackground()}
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){
                Button{grid.toggle()}label:{ReaderHeaderIcon(name:grid ? "list.bullet":"square.grid.2x2")}.accessibilityLabel(grid ? "切换列表":"切换网格")
            }
            ToolbarItem(placement:.topBarTrailing){Menu{
                Button("刷新"){page=1;reachedEnd=false;pageFailed=false;load()}.disabled(work != nil)
            }label:{ReaderHeaderIcon(name:"ellipsis")}}
        }
        .readerThemedNavigation()
        .onAppear{
            pageActive=true
            if !initialPrompt{initialPrompt=true;load()}
            else if resumeLoading{resumeLoading=false;load(continuing:loadedPage != nil && page == (loadedPage ?? 0)+1)}
            else{loadAvailableCovers()}
        }
        .onChange(of:covers.busy){_,busy in if !busy{loadAvailableCovers()}}
        .onChange(of:source){_,_ in resumeLoading=false;stopLoading();hits=[];loadedPage=nil;reachedEnd=true;pageFailed=true;covers.reset();message="书源已更新，请刷新"}
        .onDisappear{pageActive=false;resumeLoading=work != nil;stopLoading();covers.cancel()}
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
        }
    }
    private func scheduleNextPage(){
        guard pageActive,nextPageTask==nil,!reachedEnd,!pageFailed,let loadedPage,loadedPage<100 else{return}
        let token=UUID();nextPageRequestID=token
        nextPageTask=Task{@MainActor in
            defer{if nextPageRequestID==token{nextPageTask=nil}}
            do{try await Task.sleep(for:.milliseconds(200));try Task.checkCancellation()}catch{return}
            guard pageActive,nextPageRequestID==token,work==nil,!pageFailed,!reachedEnd,self.loadedPage==loadedPage else{return}
            page=loadedPage+1;load(continuing:true)
        }
    }
    private func stopLoading(){
        requestID=UUID();nextPageRequestID=UUID()
        nextPageTask?.cancel();nextPageTask=nil;work?.cancel();work=nil
    }
    private func cancelLoading(){
        resumeLoading=false;stopLoading();covers.cancel();pageFailed=true;message="已取消，可手动重试"
    }
    private func loadAvailableCovers(){
        guard pageActive,!pageFailed,let activePermission else{return}
        covers.load(hits,sources:[source],repository:repository,transport:transport,permissions:[source.id:activePermission])
    }
    private func load(continuing:Bool=false){
        guard work==nil else{return}
        pageFailed=false
        let current=page,post=allowPOST,login=allowLogin,script=allowScript || allowFieldScripts || MainSourceEngine.isMain(source)
        let network=allowScriptNetwork && script && MainSourceEngine.needsNetwork(source)
        let token=UUID();requestID=token;message=""
        work=Task{@MainActor in
            defer{if requestID==token{work=nil}}
            do{
                guard try await repository.load().contains(source),let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                try Task.checkCancellation()
                guard pageActive,requestID==token else{return}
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
                guard pageActive,requestID==token else{return}
                let previous=hits.count
                if current==1 || loadedPage == nil || current != (loadedPage ?? 0)+1{covers.reset();hits=result;reachedEnd=result.isEmpty}
                else{var ids=Set(hits.map(\.id));hits.append(contentsOf:result.filter{ids.insert($0.id).inserted});reachedEnd=hits.count==previous}
                loadedPage=current;reachedEnd=reachedEnd || current>=100;message=hits.isEmpty ? "暂无书籍":""
                covers.load(hits,sources:[source],repository:repository,transport:transport,permissions:[source.id:permission])
            }catch is CancellationError{
                if pageActive,requestID==token{pageFailed=true;message="已取消，可手动重试"}
            }catch{if pageActive,requestID==token{pageFailed=true;message="加载失败："+error.localizedDescription}}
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
