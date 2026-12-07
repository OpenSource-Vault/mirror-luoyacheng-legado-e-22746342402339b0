import SwiftUI
import UIKit
import ImageIO
import SourceCore
import SigmaCore
import NetworkCore
import StorageCore
import BookSearchCore
import WebLoginCore
import ContentCore
import LocalBookCore
import UniformTypeIdentifiers

@MainActor struct BookDetailView:View {
    let hit:SearchHit
    let source:SourceDocument
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    var switchFrom:LibraryRecord?=nil
    var onSwitched:((LibraryRecord,[ChapterRecord],SourceDocument)->Void)?=nil
    var initialPermission:SearchPermission?=nil
    var onInitialFailure:(()->Void)?=nil
    @State private var detailMenu=false
    @State private var showDetailLog=false
    @State private var activePermission:SearchPermission?
    @State private var switchIndex:Int?=nil
    @State private var switchConfirm=false
    @State private var detail:BookDetail?
    @State private var work:Task<Void,Never>?
    @State private var cover:UIImage?
    @State private var status=""
    @State private var initialLoad=false
    @State private var allowPOST=false
    @State private var coverWork:Task<Void,Never>?
    @State private var approveCover=false
    private var rawCover:String?{detail?.book.fields["coverUrl"]?.string ?? hit.coverURL?.absoluteString}
    @State private var saved=false
    @State private var openReading=false
    @State private var showTOC=false
    @State private var tocQuery=""
    @State private var tocReverse=false
    @State private var detailOptions=false
    @State private var pendingAction=0
    @Environment(\.readerChrome) private var chrome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var detailCache=ChapterCache(folder:URL.cachesDirectory.appendingPathComponent("Reader/ChapterCache-v1"))
    @State private var allowLogin=false
    @State private var allowScriptNetwork=false
    @State private var persistVariables=false
    var body:some View {
        List {
            Section{
                VStack(spacing:8){
                    ZStack{
                        RoundedRectangle(cornerRadius:3).fill(Color.secondary.opacity(0.15))
                        if let cover{Image(uiImage:cover).resizable().scaledToFit()}
                        else{Text(detail?.book.title ?? hit.name).font(.subheadline).multilineTextAlignment(.center).padding(10)}
                    }.frame(width:110,height:160)
                    .onTapGesture{if cover==nil,rawCover != nil{approveCover=true}}
                    Text(detail?.book.title ?? hit.name).font(.title3).bold()
                    if !hit.kind.isEmpty{Text(hit.kind).font(.caption).foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity).padding(.vertical,12)
                Label(detail?.book.author ?? hit.author,systemImage:"person")
                Label(hit.sourceName,systemImage:"globe")
                Label(detail?.book.fields["latestChapterTitle"]?.string ?? hit.lastChapter,systemImage:"book.closed")
                if let detail{
                    Button{showTOC=true}label:{HStack{Label("目录（\(detail.chapters.count)）",systemImage:"folder");Spacer();Text("查看目录").foregroundStyle(Color.accentColor)}}
                }
                Text(detail?.book.fields["intro"]?.string ?? hit.intro).font(.subheadline)
            }
            Section {
                if detailOptions{
                    Toggle("允许 POST 请求",isOn:$allowPOST).disabled(work != nil)
                    Toggle("允许 JS 规则访问同源网络",isOn:$allowScriptNetwork).disabled(work != nil)
                    Toggle("保存书源脚本变量",isOn:$persistVariables).disabled(work != nil)
                    if (try? LoginPolicy.session(for:source)) != nil{Toggle("使用此来源的登录会话",isOn:$allowLogin).disabled(work != nil)}
                }
                if work != nil {HStack{ProgressView("正在加载…");Spacer();Button("取消",role:.cancel){pendingAction=0;work?.cancel()}}.buttonStyle(.borderless)}
                else if detail==nil{Button("重新加载"){load(allowScript:true,allowPOST:allowPOST)}}
                if let detail {
                    if switchFrom != nil {
                        Picker("换源后章节",selection:$switchIndex){Text("请选择章节").tag(Optional<Int>.none);ForEach(detail.chapters,id:\.url){Text($0.title).tag(Optional($0.index))}}
                        Button(saved ? "已换源":"确认换源"){switchConfirm=true}.disabled(saved || work != nil || switchIndex==nil)
                        Text("换源后从选定章节开头开始；旧章节位置会保留为记录，正文字符偏移不能直接对应。").font(.caption)
                    }
                }
                if !status.isEmpty {Text(status).font(.caption).foregroundStyle(.secondary)}
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationTitle("书籍详情").readerThemedNavigation()
        .readerThemedNavigation()
        .toolbar{ToolbarItem(placement:.topBarTrailing){
            Button{detailMenu.toggle()}label:{ReaderHeaderIcon(name:"ellipsis").rotationEffect(.degrees(90))}.accessibilityLabel("更多")
        }}
        .overlay{if detailMenu{detailMenuPanel}}.animation(reduceMotion ? nil:.easeInOut(duration:0.18),value:detailMenu)
        .navigationDestination(isPresented:$showDetailLog){DiagnosticsView().readerThemedNavigation()}
        .safeAreaInset(edge:.bottom){
            if switchFrom==nil{
                HStack(spacing:0){
                    Button(saved ? "已加入书架":"加入书架"){
                        if let detail{save(detail)}else{pendingAction=1;load(allowScript:true,allowPOST:allowPOST)}
                    }.frame(maxWidth:.infinity).disabled(saved || work != nil)
                    Divider().frame(height:30)
                    Button("阅读"){
                        if let detail{if saved{openReading=true}else{save(detail,read:true)}}else{pendingAction=2;load(allowScript:true,allowPOST:allowPOST)}
                    }.frame(maxWidth:.infinity).disabled(work != nil)
                }.frame(height:50).readerGlass(radius:26).padding(.horizontal,12).padding(.bottom,4)
            }
        }
        .sheet(isPresented:$showTOC){if let detail{NavigationStack{
            List{
                let filtered=detail.chapters.filter{tocQuery.isEmpty || $0.title.localizedCaseInsensitiveContains(tocQuery)}
                if filtered.isEmpty{ContentUnavailableView("没有匹配章节",systemImage:"magnifyingglass")}
                ForEach(tocReverse ? Array(filtered.reversed()):filtered,id:\.url){chapter in OriginalTOCLabel(chapter:chapter)}
            }.listStyle(.plain).searchable(text:$tocQuery,prompt:"搜索章节").navigationTitle("目录").readerThemedNavigation().toolbar{
                ToolbarItem(placement:.topBarTrailing){Button{tocReverse.toggle()}label:{Image(systemName:"arrow.up.arrow.down")}.accessibilityLabel("反转目录顺序")}
                ToolbarItem(placement:.confirmationAction){Button("关闭"){showTOC=false}}
            }
        }.onAppear{tocQuery=""}}}
        .navigationDestination(isPresented:$openReading){if let detail{OriginalShelfReader(book:detail.book,repository:repository,records:[source],transport:transport,cache:detailCache,initialPermission:activePermission)}}
        .task{
            guard !initialLoad else{return};initialLoad=true
            if let permission=initialPermission{
                guard permission.isReusable(for:source,issuer:transport.authorizationStore) else{
                    status="书源访问已失效，请返回搜索或重试。";onInitialFailure?();return
                }
                allowPOST=permission.allowPOST;allowLogin=permission.allowLogin
                allowScriptNetwork=permission.allowScriptNetwork;persistVariables=permission.scriptStorage != nil
                activePermission=permission
            }
            loadCover()
            load(allowScript:true,allowPOST:allowPOST,reuse:true)
        }
        .confirmationDialog("加载书籍封面？",isPresented:$approveCover,titleVisibility:.visible){
            Button("加载"){loadCover(explicit:true)}
        }message:{Text(coverConsent)}
        .confirmationDialog("替换原书源及目录？",isPresented:$switchConfirm,titleVisibility:.visible){Button("确认替换"){if let detail,let index=switchIndex{performSwitch(detail,index:index)}}}message:{Text("只有新书籍和目录保存成功后才会移除旧记录；旧字符位置保存在换源记录。")}
        .onDisappear{work?.cancel();coverWork?.cancel();detailMenu=false}
    }
    private var detailMenuPanel:some View{
        ReaderOriginalPopup(count:detail?.book.tocURL == nil ? 5:6,close:{detailMenu=false}){
            ShareLink(item:hit.bookURL){ReaderPopupRow(title:"分享书籍链接",icon:"square.and.arrow.up")}.buttonStyle(.plain)
            Button{detailMenu=false;pendingAction=0;load(allowScript:true,allowPOST:allowPOST)}label:{ReaderPopupRow(title:"刷新",icon:"arrow.clockwise")}.buttonStyle(.plain).disabled(work != nil)
            Button{detailMenu=false;detailOptions.toggle()}label:{ReaderPopupRow(title:"高级设置",icon:"gearshape")}.buttonStyle(.plain)
            Button{detailMenu=false;UIPasteboard.general.string=hit.bookURL.absoluteString}label:{ReaderPopupRow(title:"复制书籍链接")}.buttonStyle(.plain)
            if let url=detail?.book.tocURL{Button{detailMenu=false;UIPasteboard.general.string=url}label:{ReaderPopupRow(title:"复制目录链接")}.buttonStyle(.plain)}
            Button{detailMenu=false;showDetailLog=true}label:{ReaderPopupRow(title:"日志")}.buttonStyle(.plain)
        }
    }
    private func permission(allowScript:Bool=false,allowLogin:Bool=false,allowPOST:Bool=false)throws->SearchPermission {
        guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
        let network=allowScript && allowScriptNetwork
        let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:allowPOST,allowScriptNetwork:network,allowLogin:allowLogin,approvedImageCDN:origin)
        return SearchPermission(sourceID:source.id,origin:origin,allowPOST:allowPOST,allowScript:allowScript,allowLogin:allowLogin,allowScriptNetwork:network,scriptStorage:allowScript && persistVariables ? repository.scriptStorage:nil,authorization:lease)
    }
    private func load(allowScript:Bool=false,allowPOST:Bool=false,reuse:Bool=false){
        guard work==nil else{return}
        work=Task { @MainActor in
            var handedOff=false
            defer{if !handedOff{work=nil}}
            do {
                guard try await repository.load().contains(source) else{throw SearchFailure.permission}
                let granted:SearchPermission
                if reuse,let activePermission{
                    guard activePermission.isReusable(for:source,issuer:transport.authorizationStore) else{throw SearchFailure.permission}
                    granted=activePermission
                }else{granted=try permission(allowScript:allowScript,allowLogin:allowLogin,allowPOST:allowPOST)}
                activePermission=granted
                let plan=try BookDetailPlan(source:source,hit:hit,permission:granted)
                let loaded=try await plan.load(using:transport)
                try Task.checkCancellation()
                var alreadySaved=false
                var suggested:Int?
                if switchFrom==nil,let existing=try await repository.libraryBook(id:loaded.book.id),existing.origin==source.url{alreadySaved=true}
                if let old=switchFrom {
                    let oldChapters=try await repository.libraryChapters(bookID:old.id)
                    suggested=SourceSwitch.suggestedChapter(previous:old,oldChapters:oldChapters,newChapters:loaded.chapters)
                }
                guard try await repository.load().contains(source),granted.isReusable(for:source,issuer:transport.authorizationStore) else{throw SearchFailure.permission}
                try Task.checkCancellation()
                detail=loaded;switchIndex=suggested;saved=alreadySaved;loadCover()
                status="详情及目录已加载"
                let action=pendingAction;pendingAction=0
                if switchFrom==nil,action != 0{
                    if saved{if action==2{openReading=true}}
                    else{handedOff=true;work=nil;save(loaded,read:action==2)}
                }
            }catch is CancellationError{pendingAction=0;status="已取消"}catch{
                if Task.isCancelled{pendingAction=0;status="已取消";return}
                pendingAction=0;status="加载失败："+error.localizedDescription+"。可重试或更换书源。"
                if reuse,detail==nil{onInitialFailure?()}
            }
        }
    }
    private var coverConsent:String{
        guard let raw=rawCover,let (_,url)=ReaderSourceImage.target(raw,source:source,allowCrossOrigin:true),let origin=HTTPSOrigin(url) else{return "封面地址不受支持。"}
        return "仅匿名访问 "+origin.display+" 的该图片，不发送登录信息。"
    }
    private func loadCover(explicit:Bool=false){
        coverWork?.cancel()
        guard let raw=rawCover else{return}
        if let cached=ReaderSourceImage.cached(raw,source:source){cover=cached;return}
        guard ReaderSourceImage.target(raw,source:source,allowCrossOrigin:explicit) != nil else{return}
        coverWork=Task{@MainActor in
            do{
                guard try await repository.load().contains(source) else{return}
                let lease=activePermission?.authorization
                if !explicit{guard let lease,lease.isActive(capability:.anonymousImage) else{return}}
                let image=try await ReaderSourceImage.load(raw,source:source,transport:transport,authorization:explicit ? nil:lease,allowCrossOrigin:explicit)
                try Task.checkCancellation()
                guard try await repository.load().contains(source) else{return}
                cover=image
            }catch{}
        }
    }
    private func performSwitch(_ detail:BookDetail,index:Int){
        guard let old=switchFrom else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{let replacement=try SourceSwitch.replacement(previous:old,detail:detail,selectedIndex:index)
                try Task.checkCancellation()
                try await repository.switchBook(expected:old,replacement:replacement,chapters:detail.chapters,expectedSource:source)
                saved=true;status="换源成功";onSwitched?(replacement,detail.chapters,source)
            }catch{status="换源失败：书名作者不一致、目标已存在或原记录已修改；原记录未被替换"}
        }
    }
    private func save(_ detail:BookDetail,read:Bool=false){
        work=Task { @MainActor in
            defer{work=nil}
            do{try await repository.addBook(detail.book,chapters:detail.chapters,expectedSource:source);saved=true;status="已保存书籍和目录";if read{openReading=true}}
            catch{
                if let existing=try? await repository.libraryBook(id:detail.book.id),existing.origin==source.url{
                    saved=true;status="已在书架中";if read{openReading=true}
                }else{status="保存失败，可能已存在同地址书籍；未覆盖已有阅读进度"}
            }
        }
    }
}

@MainActor struct LocalShelfView:View {
    let repository:SourceRepository
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    @Environment(\.readerChrome) private var chrome
    @State private var books:[LibraryRecord]=[]
    @State private var shelfPopup=false
    @State private var shelfMenuDestination:String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var importing=false
    @State private var importingEPUB=false
    @State private var keyword=""
    @AppStorage("reader.ccssne.shelf.columns") private var columns=0
    @AppStorage("reader.ccssne.shelf.showUnread") private var showUnread=true
    @AppStorage("reader.ccssne.shelf.showUpdate") private var showUpdate=true
    @AppStorage("reader.ccssne.shelf.showPending") private var showPending=false
    @AppStorage("reader.ccssne.shelf.quickActions") private var quickActions=false
    @State private var shelfExchange=false
    private var pendingCount:Int{
        let eligible=visible.filter{book in !book.isLocalBook && book.fields["canUpdate"] != .bool(false) && records.contains{$0.kind == .book && $0.enabled && $0.url==book.origin}}
        return ShelfRefreshPolicy.due(eligible,now:Date(),intervalHours:autoRefreshHours).count
    }
    @State private var details:LibraryRecord?
    @State private var openingBook:LibraryRecord?
    @AppStorage("reader.ccssne.shelf.sort") private var sort:OriginalShelfSort = .recent
    @State private var layoutSheet=false
    @State private var ordering=false
    @State private var orderDraft:[LibraryRecord]=[]
    @State private var orderExpected:[LibraryRecord]=[]
    @State private var orderSaving=false
    @State private var orderError=""
    @State private var localChoice=false
    @State private var groupSheet=false
    @State private var androidGroupImport=false
    @State private var shelfImport=false
    @State private var shelfExport=false
    @State private var shelfFile=SourceJSONFile()
    @State private var clearCacheConfirm=false
    @AppStorage("reader.ccssne.shelf.groups") private var groupData=Data()
    @AppStorage("reader.ccssne.shelf.hiddenGroups") private var hiddenGroupData=Data()
    @State private var groupSortDraft:OriginalShelfSort?=nil
    @State private var groupCoverDraft=Data()
    @State private var groupAliasDraft=""
    @State private var groupOnlyReadDraft=false
    @State private var coverTarget:LibraryRecord?
    @State private var shelfImages:[String:UIImage]=[:]
    @State private var shelfImageTask:Task<Void,Never>?
    @State private var groupError:String?
    @State private var deletingGroup:String?
    @State private var groupMutation=false
    @State private var systemGroup:ShelfSystemGroup?
    @State private var editingSystemGroup:ShelfSystemGroup?
    @State private var editingAll=false
    @State private var groupRefreshDraft=true
    @AppStorage("reader.ccssne.shelf.groupOptions") private var groupOptionsData=Data()
    @State private var groupEditor:String?
    @State private var groupName=""
    @State private var groupEditing=false
    @State private var group:String?=nil
    @State private var selection=Set<String>()
    @State private var selecting=false
    @State private var deleting=false
    @State private var moving=false
    @State private var targetGroup=""
    @State private var batchRefresh=false
    @State private var autoRefreshSettings=false
    @AppStorage("reader.shelf.autoRefresh.enabled") private var autoRefreshEnabled=false
    @AppStorage("reader.shelf.autoRefresh.hours") private var autoRefreshHours=12
    @Environment(\.scenePhase) private var scenePhase
    @State private var autoRefreshTask:Task<Void,Never>?
    @State private var autoRefreshLeases:[String:SourceAuthorizationLease]=[:]
    @State private var autoRefreshStatus=""
    @State private var groupChange:ShelfGroupChange = .replace
    @State private var editing:LibraryRecord?
    @State private var jobs:[OfflineJob]=[]
    private var visible:[LibraryRecord]{
        let items=systemGroup.map{selected in books.filter{selected.matches($0)}} ?? books
        let filtered=ShelfQuery.filter(items,keyword:keyword,group:group,sort:.recent)
        return (groupSettings[activeGroupKey]?.sort ?? sort).apply(filtered)
    }
    private var refreshSelection:[LibraryRecord]{
        let selected=selecting ? books.filter{selection.contains($0.id)}:visible
        return groupSettings[activeGroupKey]?.onlyRead == true ? selected.filter{OriginalShelfReadStatus.unread($0)==0}:selected
    }
    private var activeGroupKey:String{systemGroup?.key ?? groupKey(group)}
    @State private var error=""
    // Keep SwiftUI generic modifier chains in separate opaque-return
    // properties. No presentation state or existing action is removed.
    var body:some View {
        shelfLifecycle
    }

    private var shelfNavigation:some View{
        shelfList
            .navigationTitle("").readerThemedNavigation()
            .overlay{if shelfPopup{shelfMenuPanel}}
            .navigationDestination(isPresented:Binding(get:{shelfMenuDestination != nil},set:{if !$0{shelfMenuDestination=nil}})){
                if shelfMenuDestination=="jobs"{jobList.readerThemedNavigation()}
                else if shelfMenuDestination=="history"{historyList.readerThemedNavigation()}
                else{DiagnosticsView().readerThemedNavigation()}
            }
            .navigationDestination(isPresented:Binding(get:{openingBook != nil},set:{if !$0{openingBook=nil}})){if let openingBook{destination(openingBook)}}
            .toolbar{
                ToolbarItem(placement:.topBarLeading){shelfHeaderTabs}
                ToolbarItem(placement:.topBarTrailing){NavigationLink{BookSearchView(records:records,repository:repository,transport:transport)}label:{ReaderHeaderIcon(name:"magnifyingglass")}}
                ToolbarItem(placement:.topBarTrailing){shelfMenu}
            }
    }

    private var shelfGroupPresentation:some View{
        shelfNavigation
            .sheet(isPresented:$localChoice,onDismiss:{Task{await reload()}}){LocalBookImportHub(repository:repository)}
            .sheet(isPresented:$shelfExchange,onDismiss:{Task{await reload()}}){
                ShelfExchangeHub(records:records,repository:repository,transport:transport,group:group,books:visible)
            }
            .sheet(isPresented:$layoutSheet){NavigationStack{Form{
                Picker("布局",selection:$columns){Text("列表").tag(0);ForEach(3...6,id:\.self){Text("\($0)列宫格").tag($0)}}
                Toggle("显示未读数",isOn:$showUnread)
                Toggle("显示最后更新时间",isOn:$showUpdate)
                Toggle("显示等待更新数量",isOn:$showPending)
                Toggle("显示快捷功能",isOn:$quickActions)
                Picker("排序",selection:$sort){ForEach(OriginalShelfSort.allCases,id:\.self){option in Text(option.displayTitle).tag(option)}}
                Button("确定"){layoutSheet=false}
            }.navigationTitle("书架布局").readerThemedNavigation()}.presentationDetents([.medium])}
            .fullScreenCover(isPresented:$groupSheet,onDismiss:{groupEditing=false;groupError=nil;deletingGroup=nil}){shelfGroupDialog
            }
            .sheet(isPresented:$androidGroupImport,onDismiss:{Task{await reload()}}){
                AndroidShelfGroupImportView(repository:repository,onApplied:applyImportedGroupSettings)
            }
            .sheet(isPresented:$ordering){manualOrderSheet}
            .sheet(isPresented:$shelfImport,onDismiss:{Task{await reload()}}){OriginalShelfImportView(records:records,repository:repository,transport:transport,group:group)}
    }

    private var shelfFilePresentation:some View{
        shelfGroupPresentation
            .fileExporter(isPresented:$shelfExport,document:shelfFile,contentType:.json,defaultFilename:"books.json"){result in if case .failure(let error)=result{self.error=error.localizedDescription}}
            .confirmationDialog("清除选中书籍的离线缓存？",isPresented:$clearCacheConfirm,titleVisibility:.visible){Button("清除",role:.destructive){clearSelectedCache()}}message:{Text("保留书架、阅读进度和本地原书；移除离线章节和下载任务。")}
            .sheet(item:$editing,onDismiss:{Task{await reload()}}){ShelfEditView(book:$0,repository:repository)}
            .sheet(item:$details,onDismiss:{Task{await reload()}}){book in NavigationStack{SavedTOCView(book:book,repository:repository,records:records,transport:transport,cache:cache)}}
            .sheet(isPresented:$importing,onDismiss:{Task{await reload()}}){TXTImportView(repository:repository)}
            .sheet(isPresented:$importingEPUB,onDismiss:{Task{await reload()}}){EPUBImportView(repository:repository)}
    }

    private var shelfActionPresentation:some View{
        shelfFilePresentation
            .confirmationDialog("永久删除所选书籍？",isPresented:$deleting,titleVisibility:.visible){
                Button("删除",role:.destructive){deleteSelected()}
            }message:{Text("同时移除本地正文、封面、离线下载、目录、书签及进度；无法撤销。")}
            .sheet(isPresented:$batchRefresh,onDismiss:{Task{await reload()}}){
                ShelfBatchRefreshView(books:refreshSelection,records:records,repository:repository,transport:transport)
            }
            .alert("批量分组",isPresented:$moving){
                TextField("分组名称（逗号分隔）",text:$targetGroup)
                Button("替换全部分组"){groupChange = .replace;moveSelected()}
                Button("添加分组"){groupChange = .add;moveSelected()}
                Button("移除分组"){groupChange = .remove;moveSelected()}
                Button("取消",role:.cancel){}
            }message:{Text("仅修改所选书籍的分组，不改变进度和缓存。")}
            .sheet(isPresented:$autoRefreshSettings){shelfAutoRefreshDialog
            }
    }

    private var shelfLifecycle:some View{
        shelfActionPresentation
            .onAppear{Task{await reload();startAutoRefresh()}}
            .onDisappear{autoRefreshTask?.cancel();autoRefreshTask=nil;shelfImageTask?.cancel();shelfPopup=false}
            .confirmationDialog("访问书源以获取封面？",isPresented:Binding(get:{coverTarget != nil},set:{if !$0{coverTarget=nil}}),titleVisibility:.visible){Button("加载"){if let book=coverTarget{loadShelfCover(book)};coverTarget=nil}}message:{Text(shelfCoverConsent)}
            .onChange(of:scenePhase){_,phase in
                if phase == .active{startAutoRefresh()}else{autoRefreshTask?.cancel();autoRefreshTask=nil}
            }
            .onChange(of:autoRefreshEnabled){_,enabled in updateAutoRefresh(enabled)}
            .refreshable{await refreshShelfFromGesture()}
    }
    private var shelfGroupDialog:some View{
        GeometryReader{geo in
                    ZStack{
                        Color.black.opacity(0.60).ignoresSafeArea().onTapGesture{if !groupEditing && !groupMutation{groupSheet=false}}
                        groupManager.frame(width:min(geo.size.width*0.82,520),height:max(180,geo.size.height-32))
                        if groupEditing{
                            Color.black.opacity(0.60).ignoresSafeArea()
                            groupEditorPanel.frame(width:min(geo.size.width*0.82,520))
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }.presentationBackground(.clear).interactiveDismissDisabled(groupMutation)
                .confirmationDialog("删除分组？",isPresented:Binding(get:{deletingGroup != nil},set:{if !$0{deletingGroup=nil}}),titleVisibility:.visible){
                    Button("删除分组",role:.destructive){
                        if let name=deletingGroup{renameGroup(name,to:nil)}
                        deletingGroup=nil
                    }
                    Button("取消",role:.cancel){deletingGroup=nil}
                }message:{Text("删除分组及其归属，不删除任何书籍、正文或阅读进度。")}
    }
    private var shelfAutoRefreshDialog:some View{
        NavigationStack{Form{
                    Toggle("书架前台自动更新",isOn:$autoRefreshEnabled)
                    Picker("检查间隔",selection:$autoRefreshHours){
                        Text("6小时").tag(6);Text("12小时").tag(12);Text("24小时").tag(24)
                    }
                    Text("开启即授权当前启用书源的前台匿名静态访问，30分钟后需重新确认。不会自动续权、运行 JS 或使用登录会话。每批最多10本，跳过正在下载的书籍。").font(.caption)
                    Text(autoRefreshStatus).font(.caption)
                    Button("完成"){autoRefreshSettings=false}
                }.navigationTitle("自动更新").readerThemedNavigation()}
    }
    private func updateAutoRefresh(_ enabled:Bool){
        if enabled{
            autoRefreshLeases=Dictionary(uniqueKeysWithValues:records.compactMap{source -> (String,SourceAuthorizationLease)? in
                guard source.kind == .book,source.enabled,let url=URL(string:source.url),let origin=HTTPSOrigin(url),
                      let lease=try? transport.authorize(sourceID:source.id,origin:origin,purpose:.detail) else{return nil}
                return (source.id,lease)
            })
            startAutoRefresh()
        }else{autoRefreshTask?.cancel();autoRefreshTask=nil;autoRefreshLeases=[:]}
    }
    private func refreshShelfFromGesture()async{
        guard groupSettings[activeGroupKey]?.refresh != false else{return}
        await reload()
        if !selecting,refreshSelection.contains(where:{book in !book.isLocalBook && book.fields["canUpdate"] != .bool(false) && records.contains{$0.kind == .book && $0.enabled && $0.url==book.origin}}){batchRefresh=true}
    }
    private var shelfList:some View{
        VStack(spacing:0){
            if !selecting,showPending || quickActions{
                HStack(spacing:12){
                    if showPending{Text("待更新 \(pendingCount) 本").font(.caption).foregroundStyle(.secondary)}
                    Spacer()
                    if quickActions{
                        Button{localChoice=true}label:{Image(systemName:"square.and.arrow.down")}.accessibilityLabel("导入书籍")
                        Button{batchRefresh=true}label:{Image(systemName:"arrow.clockwise")}.accessibilityLabel("更新目录").disabled(refreshSelection.isEmpty)
                        Button{selecting=true}label:{Image(systemName:"checklist")}.accessibilityLabel("书架管理")
                    }
                }.buttonStyle(.plain).font(.subheadline).padding(.horizontal,16).padding(.vertical,8)
            }
            if selecting{
                HStack{
                    Button(Set(visible.map(\.id)).isSubset(of:selection) && !visible.isEmpty ? "取消全选":"全选"){let ids=Set(visible.map(\.id));if ids.isSubset(of:selection){selection.subtract(ids)}else{selection.formUnion(ids)}}
                    Text("\(selection.count)/\(visible.count)").foregroundStyle(.secondary)
                    Spacer()
                    Button("分组"){targetGroup=group ?? "";moving=true}.disabled(selection.isEmpty)
                    Button("删除",role:.destructive){deleting=true}.disabled(selection.isEmpty)
                    Menu{
                        Button("允许更新"){setSelectedUpdate(true)}
                        Button("禁止更新"){setSelectedUpdate(false)}
                        Button("清除缓存"){clearCacheConfirm=true}
                    }label:{Image(systemName:"ellipsis")}.disabled(selection.isEmpty)
                }.padding(.horizontal,12).padding(.vertical,8)
            }
            if visible.isEmpty{
                VStack(spacing:8){
                    Spacer()
                    Text(error.isEmpty ? (books.isEmpty ? "书架为空":"当前分组为空"):error)
                        .font(.system(size:17*chrome.fontScale)).foregroundStyle(error.isEmpty ? Color.secondary:.red)
                        .multilineTextAlignment(.center).padding(.horizontal,24)
                    Spacer()
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }else if columns>=3 && !selecting{
                ScrollView{
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:min(6,max(3,columns))),spacing:16){
                        ForEach(visible){book in
                            NavigationLink{destination(book)}label:{
                                VStack(alignment:.leading,spacing:5){
                                    shelfCover(book).aspectRatio(66.0/90.0,contentMode:.fit)
                                    Text(book.title).font(.subheadline).lineLimit(2).foregroundStyle(.primary)
                                }
                            }.buttonStyle(.plain).contextMenu{Button("书籍详情"){details=book};Button("编辑"){editing=book};if let raw=book.fields["coverUrl"]?.string,!raw.isEmpty,!book.isLocalBook{Button("加载网络封面"){coverTarget=book}.disabled(shelfImageTask != nil)}}
                        }
                    }.padding(12)
                }
            }else{
                List{
                    if !error.isEmpty{Text(error).foregroundStyle(.red)}
                    ForEach(visible){book in shelfRow(book).listRowInsets(EdgeInsets(top:8,leading:16,bottom:8,trailing:16)).listRowSeparator(.hidden).listRowBackground(Color.clear)}
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }.background{ReaderPageBackground()}
    }
    private var shelfHeaderTabs:some View{
        ScrollView(.horizontal,showsIndicators:false){
            HStack(spacing:20){
                groupTab(groupTitle("全部",key:groupKey(nil)),value:nil)
                ForEach(ShelfSystemGroup.allCases.filter{systemGroupVisible($0) && books.contains(where:$0.matches)},id:\.self){item in systemTab(item)}
                ForEach(groupNames.filter{!hiddenGroups.contains(groupKey($0))},id:\.self){name in groupTab(name,value:name)}
            }.padding(.horizontal,2)
        }.frame(height:44).frame(maxWidth:230,alignment:.leading)
    }
    private func groupTab(_ name:String,value:String?)->some View{
        Button{withAnimation(reduceMotion ? nil:.easeInOut(duration:0.18)){systemGroup=nil;group=value}}label:{
            VStack(spacing:7){Text(name).font(.system(size:16*chrome.fontScale,weight:systemGroup==nil && group==value ? .medium:.regular));Rectangle().fill(systemGroup==nil && group==value ? chrome.accent:.clear).frame(height:2)}
                .foregroundStyle(chrome.headerInk.opacity(systemGroup==nil && group==value ? 1:0.72)).fixedSize(horizontal:true,vertical:false).padding(.top,8)
        }.buttonStyle(.plain)
    }
    private enum ShelfSystemGroup:String,CaseIterable{
        case local="本地",audio="音频",networkNone="网络未分组",localNone="本地未分组",video="视频",failed="更新失败"
        var key:String{"system:"+rawValue}
        func matches(_ book:LibraryRecord)->Bool{
            // Android BookType flags coexist with native iOS media markers.
            // These are display classifications, not permission to open a
            // missing local asset or access a network source.
            let type=book.fields["type"]?.int ?? 0
            let local=book.isLocalBook || type & 256 != 0
            let audio=book.isAudio || type & 32 != 0
            let video=book.isVideo || type & 4 != 0
            switch self{
            case .local:return local
            case .audio:return audio
            case .video:return video
            case .networkNone:return !local && !audio && !video && book.shelfGroups.isEmpty
            case .localNone:return local && !audio && !video && book.shelfGroups.isEmpty
            case .failed:return type & 16 != 0 || book.fields["readerUpdateFailed"] == .bool(true)
            }
        }
    }
    private func systemGroupVisible(_ value:ShelfSystemGroup)->Bool{!hiddenGroups.contains(value.key) && (value != .localNone || hiddenGroups.contains("show:"+value.key))}
    private func setSystemGroupVisible(_ value:ShelfSystemGroup,_ show:Bool){
        var keys=hiddenGroups
        if show{keys.remove(value.key);keys.insert("show:"+value.key)}else{keys.insert(value.key);keys.remove("show:"+value.key)}
        hiddenGroupData=(try? JSONEncoder().encode(keys.sorted())) ?? Data()
        if !show && systemGroup==value{systemGroup=nil;group=nil}
    }
    private func systemTab(_ value:ShelfSystemGroup)->some View{
        Button{withAnimation(reduceMotion ? nil:.easeInOut(duration:0.18)){group=nil;systemGroup=value}}label:{VStack(spacing:7){Text(groupTitle(value.rawValue,key:value.key)).font(.system(size:16*chrome.fontScale));Rectangle().fill(systemGroup==value ? chrome.accent:.clear).frame(height:2)}.foregroundStyle(chrome.headerInk.opacity(systemGroup==value ? 1:0.72)).fixedSize(horizontal:true,vertical:false).padding(.top,8)}.buttonStyle(.plain)
    }
    private var groupNames:[String]{
        let stored=(try? JSONDecoder().decode([String].self,from:groupData)) ?? []
        var seen=Set<String>();return (stored+Array(Set(books.flatMap(\.shelfGroups))).sorted()).filter{seen.insert($0).inserted}
    }
    private struct ShelfGroupSettings:Codable{
        var sortCode:String;var refresh:Bool
        var cover:Data?=nil
        var alias:String?=nil
        var onlyRead:Bool?=nil
        // Existing recent/title/author codes are preserved; inherit is new.
        var sort:OriginalShelfSort?{OriginalShelfSort(rawValue:sortCode)}
    }
    private func groupTitle(_ fallback:String,key:String)->String{groupSettings[key]?.alias.flatMap{$0.isEmpty ? nil:$0} ?? fallback}
    private func groupKey(_ value:String?)->String{value.map{"group:"+$0} ?? "all"}
    private var hiddenGroups:Set<String>{Set((try? JSONDecoder().decode([String].self,from:hiddenGroupData)) ?? [])}
    private var groupSettings:[String:ShelfGroupSettings]{(try? JSONDecoder().decode([String:ShelfGroupSettings].self,from:groupOptionsData)) ?? [:]}
    private func groupVisible(_ value:String?,_ show:Bool){
        var keys=hiddenGroups;let key=groupKey(value)
        if show{keys.remove(key)}else{keys.insert(key)}
        // Always keep the All tab available as a safe navigation fallback.
        keys.remove("all");hiddenGroupData=(try? JSONEncoder().encode(keys.sorted())) ?? Data()
        if !show && systemGroup==nil && group==value{group=nil}
    }
    private func editGroup(_ value:String?){
        editingSystemGroup=nil;editingAll=false;groupError=nil;groupEditor=value;groupName=value ?? "";let options=groupSettings[groupKey(value)]
        groupSortDraft=options?.sort;groupRefreshDraft=options?.refresh ?? true;groupCoverDraft=options?.cover ?? Data();groupAliasDraft=options?.alias ?? "";groupOnlyReadDraft=options?.onlyRead ?? false;groupEditing=true
    }
    private var groupManager:some View{
        VStack(spacing:0){
            HStack{
                Text("分组管理").font(.system(size:21*chrome.fontScale,weight:.medium))
                Spacer()
                Button{editGroup(nil);groupCoverDraft=Data();groupAliasDraft="";groupOnlyReadDraft=false;groupSortDraft=nil;groupRefreshDraft=true}label:{Image(systemName:"plus").font(.system(size:23)).frame(width:44,height:44)}.accessibilityLabel("添加分组")
            }.foregroundStyle(chrome.headerInk).padding(.leading,16).padding(.trailing,8).frame(height:56).background(chrome.header)
            ScrollView{
                VStack(spacing:0){
                    groupManagerRow("全部",value:nil,builtin:true)
                    ForEach(ShelfSystemGroup.allCases.filter{$0 != .video || books.contains(where:$0.matches) || groupSettings[$0.key] != nil || hiddenGroups.contains("show:"+$0.key)},id:\.self){item in systemGroupRow(item)}
                    ForEach(groupNames,id:\.self){name in groupManagerRow(name,value:name,builtin:false)}
                }
            }
            if !groupEditing,let groupError{Text(groupError).font(.footnote).foregroundStyle(.red).padding(8)}
            HStack{Spacer();Button("确认"){groupSheet=false}.foregroundStyle(chrome.accent).frame(width:72,height:56).disabled(groupMutation)}
        }.background(chrome.background).clipShape(RoundedRectangle(cornerRadius:2)).shadow(color:.black.opacity(0.25),radius:15,y:8)
    }
    private var groupEditorPanel:some View{
        VStack(alignment:.leading,spacing:0){
            Text(groupEditor==nil && editingSystemGroup==nil && !editingAll ? "添加分组":"编辑分组")
                .font(.system(size:21*chrome.fontScale,weight:.medium)).foregroundStyle(chrome.headerInk)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).frame(height:56).background(chrome.header)
            HStack(alignment:.center,spacing:10){
                ReaderOriginalGroupCover(bytes:$groupCoverDraft)
                VStack(alignment:.leading,spacing:3){
                    TextField("分组名称",text:editingSystemGroup != nil || editingAll || groupEditor=="" ? $groupAliasDraft:$groupName,prompt:Text("分组名称").foregroundColor(chrome.accent))
                        .font(.system(size:18*chrome.fontScale)).textFieldStyle(.plain).foregroundStyle(chrome.accent)
                    Rectangle().fill(Color.secondary).frame(height:1)
                    HStack{
                        Text("排序").foregroundStyle(chrome.accent)
                        Menu{
                            Button("默认"){groupSortDraft=nil}
                            ForEach(OriginalShelfSort.allCases,id:\.self){option in Button(option.displayTitle){groupSortDraft=option}}
                        }label:{
                            HStack{Text(groupSortDraft?.displayTitle ?? "默认");Spacer(minLength:2);Image(systemName:"arrowtriangle.down.fill").font(.caption2).foregroundStyle(.secondary)}
                                .foregroundStyle(.primary).padding(.vertical,5)
                        }
                    }.font(.system(size:15*chrome.fontScale))
                    ReaderOriginalCheck(label:"允许下拉刷新",isOn:$groupRefreshDraft)
                    if groupRefreshDraft && (groupEditor != nil || editingAll || editingSystemGroup != nil){ReaderOriginalCheck(label:"只更新已读",isOn:$groupOnlyReadDraft)}
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.padding(8).background(Color.primary.opacity(0.025))
            if let groupError{Text(groupError).font(.footnote).foregroundStyle(.red).padding(8)}
            HStack{
                Spacer()
                Button("取消"){groupEditing=false}.disabled(groupMutation).frame(width:60,height:56)
                Button("确认"){confirmGroupEdit()}.disabled(groupMutation).frame(width:60,height:56)
            }.foregroundStyle(chrome.accent).padding(.trailing,8)
        }.background(chrome.background).clipShape(RoundedRectangle(cornerRadius:2)).shadow(color:.black.opacity(0.3),radius:12,y:6)
    }
    private func confirmGroupEdit(){
        let old=groupEditor,new=groupName.trimmingCharacters(in:.whitespacesAndNewlines)
        if let editingSystemGroup{guard saveGroupOptions(key:editingSystemGroup.key,sort:groupSortDraft,refresh:groupRefreshDraft) else{return};groupEditing=false}
        else if editingAll || old==""{guard saveGroupOptions(key:groupKey(old),sort:groupSortDraft,refresh:groupRefreshDraft) else{return};groupEditing=false}
        else{
            guard !new.isEmpty,new.utf8.count<=256,!new.contains(","),!new.contains("，"),new==old || !groupNames.contains(new) else{groupError="分组名称无效或已存在";return}
            guard let options=draftGroupOptions(sort:groupSortDraft,refresh:groupRefreshDraft) else{return}
            renameGroup(old,to:new,replacement:options){groupEditing=false}
        }
    }
    private func groupManagerRow(_ title:String,value:String?,builtin:Bool)->some View{
        VStack(spacing:0){
            HStack(spacing:10){Text(builtin ? groupTitle(title,key:groupKey(value))+"("+title+")":title).font(.system(size:15*chrome.fontScale)).foregroundStyle(.secondary).lineLimit(2);Spacer(minLength:0)
                Button("编辑"){if value==nil{editGroup(nil);editingAll=true;groupName="全部"}else{editGroup(value)}}.buttonStyle(.plain).foregroundStyle(.secondary)
                if !builtin,let value{Menu{Button("上移"){moveGroup(value,by:-1)};Button("下移"){moveGroup(value,by:1)};Button("删除",role:.destructive){deletingGroup=value}}label:{Image(systemName:"ellipsis").foregroundStyle(.secondary)}.disabled(groupMutation)}
                ReaderOriginalSwitch(label:"显示 "+title,isOn:Binding(get:{!hiddenGroups.contains(groupKey(value))},set:{groupVisible(value,$0)})).disabled(value==nil)
            }.padding(.horizontal,8).frame(minHeight:64)
            Rectangle().fill(Color.primary.opacity(0.045)).frame(height:0.5)
        }
    }
    private func systemGroupRow(_ item:ShelfSystemGroup)->some View{
        VStack(spacing:0){HStack(spacing:10){Text(groupTitle(item.rawValue,key:item.key)+"("+item.rawValue+")").font(.system(size:15*chrome.fontScale)).foregroundStyle(.secondary).lineLimit(2);Spacer(minLength:0);Button("编辑"){
            editGroup(nil);editingSystemGroup=item;groupName=item.rawValue;groupSortDraft=groupSettings[item.key]?.sort;groupRefreshDraft=groupSettings[item.key]?.refresh ?? true;groupCoverDraft=groupSettings[item.key]?.cover ?? Data();groupAliasDraft=groupSettings[item.key]?.alias ?? "";groupOnlyReadDraft=groupSettings[item.key]?.onlyRead ?? false
        }.buttonStyle(.plain).foregroundStyle(.secondary)
        ReaderOriginalSwitch(label:"显示 "+item.rawValue,isOn:Binding(get:{systemGroupVisible(item)},set:{setSystemGroupVisible(item,$0)}))}.padding(.horizontal,8).frame(minHeight:64)
        Rectangle().fill(Color.primary.opacity(0.07)).frame(height:0.5)}
    }
    private func groupThumbnail(_ key:String)->some View{
        Group{if let data=groupSettings[key]?.cover,let image=UIImage(data:data){Image(uiImage:image).resizable().scaledToFill()}else{Image(systemName:"folder").foregroundStyle(.secondary)}}.frame(width:32,height:40).clipped()
    }
    private func moveGroup(_ name:String,by delta:Int){var names=groupNames;guard let index=names.firstIndex(of:name),names.indices.contains(index+delta) else{return};names.swapAt(index,index+delta);saveGroups(names)}
    private func draftGroupOptions(sort:OriginalShelfSort?,refresh:Bool)->ShelfGroupSettings?{
        let alias=groupAliasDraft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard alias.utf8.count<=256,groupCoverDraft.count<=512*1024 else{groupError="分组设置超过大小限制";return nil}
        return ShelfGroupSettings(sortCode:sort?.rawValue ?? "inherit",refresh:refresh,cover:groupCoverDraft.isEmpty ? nil:groupCoverDraft,alias:alias.isEmpty ? nil:alias,onlyRead:groupOnlyReadDraft)
    }
    @discardableResult private func saveGroupOptions(key:String,sort:OriginalShelfSort?,refresh:Bool)->Bool{
        guard let draft=draftGroupOptions(sort:sort,refresh:refresh) else{return false}
        var options=groupSettings;options[key]=draft
        guard let data=try? JSONEncoder().encode(options),data.count<=8*1024*1024 else{groupError="分组封面总大小超过限制，请清除其他封面";return false};groupOptionsData=data;return true
    }
    private func applyImportedGroupSettings(_ imported:[OriginalShelfGroupDefinition])->Bool{
        var names=groupNames,hidden=hiddenGroups,options=groupSettings
        var known=Set(names)
        for item in imported where known.insert(item.name).inserted{
            names.append(item.name)
            let key=groupKey(item.name)
            if !item.show{hidden.insert(key)}
            options[key]=ShelfGroupSettings(sortCode:item.sort?.rawValue ?? "inherit",refresh:item.refresh,onlyRead:item.onlyRead)
        }
        guard let groupBytes=try? JSONEncoder().encode(names),
              let hiddenBytes=try? JSONEncoder().encode(hidden.sorted()),
              let optionBytes=try? JSONEncoder().encode(options),optionBytes.count<=8*1024*1024 else{return false}
        groupData=groupBytes;hiddenGroupData=hiddenBytes;groupOptionsData=optionBytes
        return true
    }
    private func saveGroups(_ names:[String]){if let bytes=try? JSONEncoder().encode(names){groupData=bytes}}
    private func renameGroup(_ old:String?,to raw:String?,replacement:ShelfGroupSettings?=nil,onSuccess:@escaping @MainActor ()->Void = {}){
        guard !groupMutation else{return}
        let name=raw?.trimmingCharacters(in:.whitespacesAndNewlines)
        if let name, name.isEmpty || name.utf8.count>256 || name.contains(",") || name.contains("，"){groupError="分组名称无效";return}
        if let name,name != old,groupNames.contains(name){groupError="分组已存在";return}
        let names=groupNames
        if old==nil,name != nil,names.count>=64{groupError="分组已达上限（64个）";return}
        groupError=nil
        var hidden=hiddenGroups,options=groupSettings
        if let old,old != name{
            let wasHidden=hidden.remove(groupKey(old)) != nil,previous=options.removeValue(forKey:groupKey(old))
            if let name{if wasHidden{hidden.insert(groupKey(name))};if let previous{options[groupKey(name)]=previous}}
        }
        if let name,let replacement{options[groupKey(name)]=replacement}
        let nextNames=old.map{previous in names.flatMap{$0==previous ? (name.map{[$0]} ?? []):[$0]}} ?? (names+(name.map{[$0]} ?? []))
        guard let nextGroups=try? JSONEncoder().encode(nextNames),let nextHidden=try? JSONEncoder().encode(hidden.sorted()),
              let nextOptions=try? JSONEncoder().encode(options),nextOptions.count<=8*1024*1024 else{groupError="分组配置超过大小限制";return}
        groupMutation=true
        Task{@MainActor in
            defer{groupMutation=false}
            do{
                if let old,old != name{try await repository.renameShelfGroup(old,to:name)}
                groupData=nextGroups;hiddenGroupData=nextHidden;groupOptionsData=nextOptions
                if systemGroup==nil,group==old{group=name};await reload();onSuccess()
            }catch{self.error=error.localizedDescription;groupError=error.localizedDescription}
        }
    }
    private func setSelectedUpdate(_ enabled:Bool){let ids=selection;Task{@MainActor in do{try await repository.setShelfCanUpdate(ids:ids,enabled:enabled);await reload()}catch{self.error=error.localizedDescription}}}
    private func clearSelectedCache(){let ids=selection;Task{@MainActor in do{for id in ids{try await repository.clearOffline(bookID:id,removeContent:true)};await reload()}catch{self.error=error.localizedDescription}}}
    private var filterSection:some View{
        Section{
            Picker("分组",selection:$group){
                Text("全部").tag(Optional<String>.none)
                Text("未分组").tag(Optional(""))
                ForEach(groupNames,id:\.self){name in Text(name).tag(Optional(name))}
            }
            Picker("排序",selection:$sort){
                ForEach(OriginalShelfSort.allCases,id:\.self){option in Text(option.displayTitle).tag(option)}
            }
            NavigationLink("阅读历史"){historyList}
            if !jobs.isEmpty{NavigationLink("下载任务（\(jobs.count) 本）"){jobList}}
            if selecting{
                Button("选择当前列表"){selection.formUnion(visible.map(\.id))}
                Button("清空选择"){selection.removeAll()}.disabled(selection.isEmpty)
                Button("调整所选 \(selection.count) 本的分组"){targetGroup=group ?? "";moving=true}.disabled(selection.isEmpty)
                Button("删除所选 \(selection.count) 本",role:.destructive){deleting=true}.disabled(selection.isEmpty)
            }
        }
    }
    private var historyList:some View{
        List{
            let history=ShelfReadingHistory.entries(books)
            if history.isEmpty{Text("暂无阅读记录").foregroundStyle(.secondary)}
            ForEach(history){book in
                NavigationLink{destination(book)}label:{
                    VStack(alignment:.leading,spacing:5){
                        Text(book.title).font(.headline)
                        if let position=book.readingPosition{
                            Text(position.chapterTitle).font(.subheadline)
                            Text("第 \(position.chapterIndex+1) 章 · 字符位置 \(position.offset)").font(.caption)
                        }
                        Text(Date(timeIntervalSince1970:Double(book.shelfRecent)/1000),style:.date).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Text("显示仍在书架中的最近500本已读书籍。删除书籍会同时删除对应历史。").font(.caption).foregroundStyle(.secondary)
        }.navigationTitle("阅读历史").readerThemedNavigation()
    }
    private var jobList:some View{
        List{
            ForEach(jobs,id:\.id){job in
                if let book=books.first(where:{$0.id==job.bookID}){
                    NavigationLink(book.title){destination(book)}
                }
            }
        }.navigationTitle("下载任务").readerThemedNavigation()
    }
    private var shelfMenu:some View{
        Button{withAnimation(reduceMotion ? nil:.easeInOut(duration:0.18)){shelfPopup.toggle()}}label:{ReaderHeaderIcon(name:"ellipsis").rotationEffect(.degrees(90)).accessibilityLabel("更多")}.tint(chrome.headerInk)
    }
    private var shelfMenuPanel:some View{
        ReaderOriginalPopup(count:12,close:{shelfPopup=false}){
            Button{shelfPopup=false;batchRefresh=true}label:{ReaderPopupRow(title:"更新目录")}.buttonStyle(.plain).disabled(refreshSelection.isEmpty)
            Button{shelfPopup=false;localChoice=true}label:{ReaderPopupRow(title:"本地书籍")}.buttonStyle(.plain)
            Button{shelfPopup=false;selecting.toggle();selection.removeAll()}label:{ReaderPopupRow(title:selecting ? "退出管理":"书架管理")}.buttonStyle(.plain)
            Button{shelfPopup=false;shelfMenuDestination="jobs"}label:{ReaderPopupRow(title:"缓存/导出")}.buttonStyle(.plain)
            Button{shelfPopup=false;groupSheet=true}label:{ReaderPopupRow(title:"分组管理")}.buttonStyle(.plain)
            Button{shelfPopup=false;androidGroupImport=true}label:{ReaderPopupRow(title:"导入原版分组")}.buttonStyle(.plain)
            Button{shelfPopup=false;layoutSheet=true}label:{ReaderPopupRow(title:"书架布局")}.buttonStyle(.plain)
            Button{shelfPopup=false;openManualOrder()}label:{ReaderPopupRow(title:"手动调整书籍顺序")}.buttonStyle(.plain).disabled(books.count<2 || books.count>4096)
            Button{shelfPopup=false;shelfExchange=true}label:{ReaderPopupRow(title:"书架 / 书单导入导出",icon:"arrow.up.arrow.down.square")}.buttonStyle(.plain)
            Button{shelfPopup=false;shelfMenuDestination="history"}label:{ReaderPopupRow(title:"阅读历史")}.buttonStyle(.plain)
            Button{shelfPopup=false;autoRefreshSettings=true}label:{ReaderPopupRow(title:"自动更新设置")}.buttonStyle(.plain)
            Button{shelfPopup=false;shelfMenuDestination="log"}label:{ReaderPopupRow(title:"日志")}.buttonStyle(.plain)
        }
    }
    private func openManualOrder(){
        guard books.count>=2,books.count<=4096 else{return}
        orderExpected=books;orderDraft=OriginalShelfSort.manual.apply(books)
        orderError="";ordering=true
    }
    private var manualOrderSheet:some View{
        NavigationStack{
            List{
                Section{
                    ForEach(orderDraft){book in
                        VStack(alignment:.leading,spacing:3){
                            Text(book.title).foregroundStyle(.primary)
                            if !book.author.isEmpty{Text(book.author).font(.caption).foregroundStyle(.secondary)}
                        }
                    }.onMove{from,to in if !orderSaving{orderDraft.move(fromOffsets:from,toOffset:to)}}
                }footer:{Text("拖动右侧手柄调整整个书架的顺序。保存后，选择“手动顺序”排序即可显示；不会改变阅读进度、分组或其他排序设置。")}
                if !orderError.isEmpty{Text(orderError).font(.caption).foregroundStyle(.red)}
            }.environment(\.editMode,.constant(.active))
            .navigationTitle("手动调整顺序").readerThemedNavigation()
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("取消"){ordering=false}.disabled(orderSaving)}
                ToolbarItem(placement:.confirmationAction){Button("保存"){saveManualOrder()}.disabled(orderSaving)}
            }
            .interactiveDismissDisabled(orderSaving)
        }
    }
    private func saveManualOrder(){
        guard !orderSaving else{return}
        let expected=orderExpected,ids=orderDraft.map(\.id)
        orderSaving=true;orderError=""
        Task{@MainActor in
            defer{orderSaving=false}
            do{try await repository.reorderShelf(expected:expected,orderedIDs:ids);await reload();ordering=false}
            catch{orderError="书架或排序已发生变化，保存失败。请取消后重新打开。"}
        }
    }
    @ViewBuilder private func shelfRow(_ book:LibraryRecord)->some View{
        if selecting{
            Button{
                if selection.contains(book.id){selection.remove(book.id)}else{selection.insert(book.id)}
            }label:{HStack{Image(systemName:selection.contains(book.id) ? "checkmark.circle.fill":"circle");Text(book.title)}}
        }else{
            Button{openingBook=book}label:{shelfLabel(book)}.buttonStyle(.plain)
                .contextMenu{Button("书籍详情"){details=book};Button("编辑"){editing=book};if let raw=book.fields["coverUrl"]?.string,!raw.isEmpty,!book.isLocalBook{Button("加载网络封面"){coverTarget=book}.disabled(shelfImageTask != nil)}}
                .swipeActions{Button("编辑"){editing=book}.tint(.blue)}
        }
    }
    private func destination(_ book:LibraryRecord)->some View{
        OriginalShelfReader(book:book,repository:repository,records:records,transport:transport,cache:cache)
    }
    private func shelfLabel(_ book:LibraryRecord)->some View{
        HStack(alignment:.top,spacing:12){
            OriginalBookCover(book:book,repository:repository,groupCover:groupSettings[activeGroupKey]?.cover,remote:displayedShelfCover(book)).frame(width:66,height:92)
            VStack(alignment:.leading,spacing:5){
                HStack{
                    Text(book.title).font(.system(size:17*chrome.fontScale)).foregroundStyle(.primary).lineLimit(1)
                    Spacer(minLength:3)
                    if showUnread,OriginalShelfReadStatus.unread(book)>0{Text(String(OriginalShelfReadStatus.unread(book))).font(.system(size:12)).foregroundStyle(.white).padding(.horizontal,6).padding(.vertical,2).background(Color.gray.opacity(0.5),in:Capsule())}
                }
                Label(book.author.isEmpty ? "未知作者":book.author,systemImage:"person.crop.circle").lineLimit(1)
                Label(book.readingPosition?.chapterTitle ?? book.fields["durChapterTitle"]?.string ?? "未阅读",systemImage:"clock").lineLimit(1)
                Label(book.fields["latestChapterTitle"]?.string ?? "",systemImage:"safari").lineLimit(1)
                if showUpdate,let ms=book.fields["latestChapterTime"]?.int,ms>0{Text(Date(timeIntervalSince1970:Double(ms)/1000),style:.relative).font(.caption2)}
            }.font(.system(size:14*chrome.fontScale)).foregroundStyle(.secondary)
            Spacer(minLength:0)
        }.padding(.vertical,6)
    }
    private func shelfCover(_ book:LibraryRecord)->some View{
        OriginalBookCover(book:book,repository:repository,groupCover:groupSettings[activeGroupKey]?.cover,remote:displayedShelfCover(book)).overlay(alignment:.topTrailing){
            let unread=OriginalShelfReadStatus.unread(book)
            if showUnread,unread>0{Text(String(unread)).font(.caption2).padding(4).foregroundStyle(.white).background(Color.accentColor,in:Capsule())}
        }
    }
    private func displayedShelfCover(_ book:LibraryRecord)->UIImage?{
        guard let raw=book.fields["coverUrl"]?.string,
              let source=records.first(where:{$0.kind == .book && $0.enabled && $0.url==book.origin}) else{return nil}
        // Do not display a stale image after source definition changes.
        return ReaderSourceImage.cached(raw,source:source)
    }
    private func shelfImageKey(_ book:LibraryRecord)->String{book.id+"\u{1f}"+(book.fields["coverUrl"]?.string ?? "")}
    private var shelfCoverConsent:String{
        guard let book=coverTarget,let raw=book.fields["coverUrl"]?.string,
              let source=records.first(where:{$0.kind == .book && $0.enabled && $0.url==book.origin}),
              let (_,url)=ReaderSourceImage.target(raw,source:source,allowCrossOrigin:true),let host=HTTPSOrigin(url) else{return "没有可授权的 HTTPS 封面地址。"}
        return "仅访问 "+host.display+" 的这一张图片。匿名 HTTPS，不携带书源请求头、Cookie 或脚本，不跟随重定向。"
    }
    private func loadShelfCover(_ book:LibraryRecord){
        guard shelfImageTask==nil,let raw=book.fields["coverUrl"]?.string,let source=records.first(where:{$0.kind == .book && $0.enabled && $0.url==book.origin}) else{return}
        shelfImageTask=Task{@MainActor in
            defer{shelfImageTask=nil}
            do{
                guard try await repository.load().contains(source) else{throw SearchFailure.permission}
                let image=try await ReaderSourceImage.load(raw,source:source,transport:transport,allowCrossOrigin:true)
                try Task.checkCancellation()
                guard try await repository.load().contains(source),books.contains(where:{$0.id==book.id && shelfImageKey($0)==shelfImageKey(book)}) else{return}
                if shelfImages.count>=32{shelfImages.removeAll()};shelfImages[shelfImageKey(book)]=image
            }
            catch is CancellationError{}catch{self.error="网络封面加载失败，保留原有封面"}
        }
    }
    private func startAutoRefresh(){
        guard autoRefreshEnabled,scenePhase == .active,autoRefreshTask==nil else{return}
        guard autoRefreshLeases.values.contains(where:{$0.isActive(capability:.page)}) else{
            autoRefreshStatus="授权已失效，请关闭后重新开启自动更新";return
        }
        autoRefreshTask=Task{@MainActor in
            defer{if !Task.isCancelled{autoRefreshTask=nil}}
            while !Task.isCancelled && autoRefreshEnabled && scenePhase == .active{
                do{
                    guard autoRefreshLeases.values.contains(where:{$0.isActive(capability:.page)}) else{
                        autoRefreshStatus="授权已失效，请关闭后重新开启自动更新";return
                    }
                    let current=try await repository.libraryBooks(),active=Set(try await repository.offlineJobs().map(\.bookID))
                    let eligible=current.filter{book in !active.contains(book.id) && records.contains{$0.kind == .book && $0.enabled && $0.url==book.origin}}
                    let due=ShelfRefreshPolicy.due(eligible,now:Date(),intervalHours:autoRefreshHours)
                    var success=0,failed=0
                    for book in due{
                        try Task.checkCancellation()
                        guard autoRefreshEnabled,scenePhase == .active,!batchRefresh,!selecting,
                              let source=records.first(where:{$0.kind == .book && $0.enabled && $0.url==book.origin}),
                              let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{break}
                        var attempted:LibraryRecord?
                        do{
                            guard let lease=autoRefreshLeases[source.id],lease.allows(SourceRequest(url:url),capability:.page) else{throw SearchFailure.permission}
                            let baseline=try await repository.markAutoRefreshAttempt(bookID:book.id,now:Date())
                            let plan=try BookDetailPlan(source:source,book:baseline,permission:SearchPermission(sourceID:source.id,origin:origin,authorization:lease))
                            attempted=baseline
                            let detail=try await plan.load(using:transport)
                            try Task.checkCancellation()
                            guard autoRefreshEnabled,scenePhase == .active,!batchRefresh,!selecting else{throw CancellationError()}
                            try await repository.refreshAuthorizedBook(expected:baseline,refreshed:detail.book,chapters:detail.chapters,source:source,lease:lease,issuer:transport.authorizationStore,preserveOfflineJob:true)
                            success+=1
                        }catch is CancellationError{throw CancellationError()}
                        catch{failed+=1;if !Task.isCancelled,let attempted{try? await repository.markShelfRefreshFailure(expected:attempted,source:source)}}
                    }
                    if !due.isEmpty{autoRefreshStatus="本批成功 \(success) · 失败 \(failed)";await reload()}
                    try await Task.sleep(nanoseconds:900_000_000_000)
                }catch is CancellationError{return}
                catch{autoRefreshStatus="自动更新已停止";return}
            }
        }
    }
    private func moveSelected(){
        let ids=selection,groups=targetGroup.replacingOccurrences(of:"，",with:",").components(separatedBy:","),change=groupChange
        Task{@MainActor in
            do{try await repository.changeShelfGroups(ids:ids,groups:groups,change:change);selection.removeAll();await reload()}
            catch{self.error="批量移动失败，未修改分组"}
        }
    }
    private func deleteSelected(){
        let ids=selection
        Task{@MainActor in
            do{try await repository.deleteShelf(ids:ids);selection.removeAll();await reload()}
            catch{self.error="删除失败"}
        }
    }
    private func reload()async {
        do{books=try await repository.libraryBooks();jobs=try await repository.offlineJobs();error=""}catch{self.error="读取书架失败"}
    }
}
@MainActor private struct SavedTOCView:View {
    let book:LibraryRecord
    let repository:SourceRepository
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    @State private var chapters:[ChapterRecord]=[]
    @State private var latestBook:LibraryRecord?
    @State private var offline=Set<String>()
    @State private var refreshing:Task<Void,Never>?
    @State private var refreshConfirm=false
    @State private var refreshStatus=""
    private var activeSource:SourceDocument?{records.first{$0.kind == .book && $0.enabled && $0.url==book.origin}}
    @State private var error=""
    var body:some View{
        List{
            if let cover=book.localCoverAsset{LocalAssetImage(bookID:book.id,asset:cover,repository:repository).frame(maxHeight:220)}
            management
            resumeLink
            if !refreshStatus.isEmpty{Text(refreshStatus).font(.caption)}
            if !error.isEmpty{Text(error)}
            ForEach(chapters,id:\.url){chapter in chapterRow(chapter).disabled(refreshing != nil)}
        }.navigationTitle(book.title).readerThemedNavigation().onAppear{Task{await reload()}}
            .confirmationDialog("重新访问此书源并更新目录？",isPresented:$refreshConfirm,titleVisibility:.visible){
                Button("静态规则更新"){refreshTOC(allowScript:false)}
                Button("允许 JS 更新"){refreshTOC(allowScript:true)}
                Button("允许 POST 更新"){refreshTOC(allowScript:false,allowPOST:true)}
                Button("允许 JS 和 POST 更新"){refreshTOC(allowScript:true,allowPOST:true)}
            }message:{Text("仅同源匿名访问；更新前不会删除旧目录，已保存的未变章节将保留。正在进行的旧下载任务需重新选择。")}
            .onDisappear{refreshing?.cancel()}
    }
    @ViewBuilder private var management:some View{
        if latestBook != nil{NavigationLink("阅读进度迁移"){BookProgressTransferView(bookID:book.id,repository:repository,onRestored:{await reload()})}}
        if !book.isLocalBook,activeSource != nil{
            if refreshing != nil{Button("取消目录更新",role:.cancel){refreshing?.cancel()}}
            else{Button("刷新书籍详情与目录",systemImage:"arrow.clockwise"){refreshConfirm=true}.disabled(latestBook==nil)}
        }
        if !book.isLocalBook,book.isTextBook,!chapters.isEmpty{
            NavigationLink("离线下载（\(offline.count) 章）"){
                OfflineDownloadView(book:latestBook ?? book,chapters:chapters,source:activeSource,repository:repository,transport:transport,cache:cache)
            }
        }
        if let latestBook,!book.isLocalBook,book.isTextBook{
            NavigationLink("切换书源"){BookSearchView(records:records,repository:repository,transport:transport,switchFrom:latestBook)}
        }
    }
    @ViewBuilder private var resumeLink:some View{
        if !chapters.isEmpty{
            if book.isVideo{
                if let source=activeSource,source.bookType == .video{NavigationLink("继续观看"){videoDestination(source,index:(latestBook ?? book).chapterIndex,resume:true)}}
            }else if book.isAudio{
                if let source=activeSource,source.bookType == .audio{
                    NavigationLink("继续听书"){audioDestination(source,index:(latestBook ?? book).chapterIndex,resume:true)}
                }
            }else if book.isComic{
                if let source=activeSource,source.bookType == .image{NavigationLink("继续漫画"){ComicReaderView(book:latestBook ?? book,chapters:chapters,initialIndex:(latestBook ?? book).chapterIndex,source:source,transport:transport,repository:repository,resume:true)}}
            }
            else if book.isLocalBook{
                NavigationLink("继续阅读"){textDestination(nil,index:book.chapterIndex,resume:true)}
            }else if let source=activeSource,source.bookType == .text{
                NavigationLink("继续阅读"){textDestination(source,index:book.chapterIndex,resume:true)}
            }else if !offline.isEmpty{
                NavigationLink("继续离线阅读"){textDestination(nil,index:book.chapterIndex,resume:true)}
            }
        }
    }
    @ViewBuilder private func chapterRow(_ chapter:ChapterRecord)->some View{
        if chapter.isLocalVolumeHeading,book.isTextBook{
            NavigationLink{ textDestination(activeSource,index:chapter.index) }label:{OriginalTOCLabel(chapter:chapter)}
        }else if chapter.fields["isVolume"] == .bool(true){
            OriginalTOCLabel(chapter:chapter).foregroundStyle(.secondary)
        }else if book.isVideo{
            if let source=activeSource,source.bookType == .video{NavigationLink(chapter.title){videoDestination(source,index:chapter.index)}}else{Text(chapter.title).foregroundStyle(.secondary)}
        }else if book.isAudio{
            if let source=activeSource,source.bookType == .audio{
                NavigationLink(chapter.title){audioDestination(source,index:chapter.index)}
            }else{Text(chapter.title).foregroundStyle(.secondary)}
        }else if book.isComic{
            if let source=activeSource,source.bookType == .image{
                NavigationLink(chapter.title){ComicReaderView(book:latestBook ?? book,chapters:chapters,initialIndex:chapter.index,source:source,transport:transport,repository:repository)}
            }else{Text(chapter.title).foregroundStyle(.secondary)}
        }else if book.isLocalBook{
            NavigationLink{ textDestination(nil,index:chapter.index) }label:{OriginalTOCLabel(chapter:chapter)}
        }else if let source=activeSource,source.bookType == .text{
            NavigationLink{ textDestination(source,index:chapter.index) }label:{OriginalTOCLabel(chapter:chapter)}
        }else if offline.contains(chapter.url){
            NavigationLink{ textDestination(nil,index:chapter.index) }label:{OriginalTOCLabel(chapter:chapter,offline:true)}
        }else{Text(chapter.title).foregroundStyle(.secondary)}
    }
    private func videoDestination(_ source:SourceDocument,index:Int,resume:Bool=false)->some View{
        VideoReaderView(book:latestBook ?? book,chapters:chapters,initialIndex:index,source:source,transport:transport,repository:repository,resume:resume)
    }
    private func audioDestination(_ source:SourceDocument,index:Int,resume:Bool=false)->some View{
        AudioReaderView(book:latestBook ?? book,chapters:chapters,initialIndex:index,source:source,transport:transport,repository:repository,resume:resume)
    }
    private func textDestination(_ source:SourceDocument?,index:Int,resume:Bool=false)->some View{
        OriginalReaderSession(book:latestBook ?? book,chapters:chapters,initialIndex:index,source:source,transport:transport,cache:cache,repository:repository,resume:resume)
    }
    private func refreshTOC(allowScript:Bool,allowPOST:Bool=false){
        guard refreshing==nil,let baseline=latestBook,let source=activeSource,
              let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{return}
        refreshStatus="更新中"
        refreshing=Task{@MainActor in
            defer{refreshing=nil}
            do{
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:allowPOST,purpose:.detail)
                let plan=try BookDetailPlan(source:source,book:baseline,permission:SearchPermission(sourceID:source.id,origin:origin,allowPOST:allowPOST,allowScript:allowScript,authorization:lease))
                let result=try await plan.load(using:transport)
                try Task.checkCancellation()
                try await repository.refreshAuthorizedBook(expected:baseline,refreshed:result.book,chapters:result.chapters,source:source,lease:lease,issuer:transport.authorizationStore)
                await reload()
                refreshStatus="目录已更新 · \(result.chapters.count) 章"
            }catch is CancellationError{refreshStatus="已取消更新"}catch{if !Task.isCancelled{try? await repository.markShelfRefreshFailure(expected:baseline,source:source)};refreshStatus="目录更新失败，旧数据未被替换"}
        }
    }
    private func reload()async{
        do{
            latestBook=try await repository.libraryBook(id:book.id)
            chapters=try await repository.libraryChapters(bookID:book.id)
            offline=try await repository.offlineURLs(bookID:book.id)
            error=latestBook==nil ? "书籍已删除或换源，请返回书架":""
        }catch{self.error="目录读取失败"}
    }
}

private struct OriginalBookCover:View{
    @Environment(\.readerChrome) private var chrome
    let book:LibraryRecord
    let repository:SourceRepository
    var groupCover:Data?=nil
    var remote:UIImage?=nil
    var body:some View{
        ZStack{
            RoundedRectangle(cornerRadius:3).fill(Color.secondary.opacity(0.12))
            if let asset=book.localCoverAsset{LocalAssetImage(bookID:book.id,asset:asset,repository:repository)}
            else if let remote{Image(uiImage:remote).resizable().scaledToFill()}
            else if let groupCover,let image=UIImage(data:groupCover){Image(uiImage:image).resizable().scaledToFill()}
            else if !chrome.defaultCover.isEmpty,let image=UIImage(data:chrome.defaultCover){Image(uiImage:image).resizable().scaledToFill()}
            else{VStack(spacing:5){Image(systemName:"book.closed").font(.title2);Text(book.title).font(.caption2).lineLimit(3).multilineTextAlignment(.center)}.foregroundStyle(.secondary).padding(6)}
        }.clipShape(RoundedRectangle(cornerRadius:3))
    }
}

// Direct shelf entry, retaining the original chapter and progress records.
@MainActor private struct OriginalShelfReader:View{
    let book:LibraryRecord
    let repository:SourceRepository
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    var initialPermission:SearchPermission?=nil
    @State private var current:LibraryRecord?
    @State private var chapters:[ChapterRecord]=[]
    @State private var ready=false
    @State private var error=""
    private var source:SourceDocument?{records.first{$0.kind == .book && $0.enabled && $0.url==book.origin}}
    var body:some View{
        Group{
            if ready,let current,!chapters.isEmpty{
                if current.isVideo,let source{VideoReaderView(book:current,chapters:chapters,initialIndex:current.chapterIndex,source:source,transport:transport,repository:repository,resume:true)}
                else if current.isAudio,let source{AudioReaderView(book:current,chapters:chapters,initialIndex:current.chapterIndex,source:source,transport:transport,repository:repository,resume:true)}
                else if current.isComic,let source{ComicReaderView(book:current,chapters:chapters,initialIndex:current.chapterIndex,source:source,transport:transport,repository:repository,resume:true)}
                else if current.isTextBook || current.isLocalBook{OriginalReaderSession(book:current,chapters:chapters,initialIndex:current.chapterIndex,source:source,transport:transport,cache:cache,repository:repository,resume:true,initialPermission:initialPermission)}
                else{SavedTOCView(book:current,repository:repository,records:records,transport:transport,cache:cache)}
            }else if ready{SavedTOCView(book:current ?? book,repository:repository,records:records,transport:transport,cache:cache)}
            else if !error.isEmpty{Text(error)}
            else{ProgressView()}
        }.task{
            guard !ready else{return}
            do{current=try await repository.libraryBook(id:book.id);chapters=try await repository.libraryChapters(bookID:book.id);ready=true}
            catch{self.error=error.localizedDescription}
        }
    }
}
