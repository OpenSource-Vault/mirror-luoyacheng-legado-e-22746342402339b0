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
    var onSwitched:((LibraryRecord,[ChapterRecord],SourceDocument,SearchPermission)->Void)?=nil
    var initialPermission:SearchPermission?=nil
    var onInitialFailure:(()->Void)?=nil
    @State private var showDetailLog=false
    @State private var activePermission:SearchPermission?
    @State private var switchIndex:Int?=nil
    @State private var switchConfirm=false
    @State private var confirmSavingForSwitch=false
    @State private var switchWarning=""
    @State private var switchAllowed=false
    @State private var needsAuthorConfirmation=false
    @State private var detail:BookDetail?
    @State private var work:Task<Void,Never>?
    @State private var cover:UIImage?
    @State private var coverStatus=""
    @State private var status=""
    @State private var initialLoad=false
    @State private var allowPOST=true
    @State private var coverWork:Task<Void,Never>?
    @State private var approveCover=false
    private var rawCover:String?{let raw=detail?.book.fields["coverUrl"]?.string;return raw?.isEmpty==false ? raw:hit.coverURL?.absoluteString}
    @State private var saved=false
    @State private var shelfBook:LibraryRecord?
    @State private var availableSources:[SourceDocument]=[]
    @State private var showGroups=false
    @State private var showSourceSearch=false
    @State private var openReading=false
    @State private var showTOC=false
    @State private var selectedChapterURL:String?
    @State private var queuedChapterURL:String?
    @State private var tocQuery=""
    @State private var tocReverse=false
    @State private var detailOptions=false
    @State private var pendingAction=0
    @Environment(\.readerChrome) private var chrome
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
                    }.frame(width:112,height:160).clipShape(RoundedRectangle(cornerRadius:8)).shadow(radius:5)
                    Text(detail?.book.title ?? hit.name).font(.title3).bold()
                    if !hit.kind.isEmpty{Text(hit.kind).font(.caption).foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity).padding(.vertical,12)
                LabeledContent("作者",value:detail?.book.author ?? hit.author)
                Button{if saved{prepareSourceSwitch()}else{confirmSavingForSwitch=true}}label:{HStack{LabeledContent("来源",value:hit.sourceName);Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)}}.buttonStyle(.plain).disabled(detail==nil || work != nil || switchFrom != nil)
                LabeledContent("最新",value:detail?.book.fields["latestChapterTitle"]?.string ?? hit.lastChapter)
                if let detail{
                    Button{showGroups=true}label:{HStack{LabeledContent("分组",value:(shelfBook ?? detail.book).shelfGroups.isEmpty ? "未分组":(shelfBook ?? detail.book).shelfGroups.joined(separator:"、"));Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)}}.buttonStyle(.plain).disabled(switchFrom != nil)
                    Button{showTOC=true}label:{HStack{LabeledContent("目录",value:"\(detail.chapters.count) 章");Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)}}.buttonStyle(.plain)
                }
            }
            Section("简介"){Text(detail?.book.fields["intro"]?.string ?? hit.intro).font(.subheadline)}
            Section {
                if work != nil {HStack{ProgressView("正在加载…");Spacer();Button("取消",role:.cancel){pendingAction=0;work?.cancel()}}.buttonStyle(.borderless)}
                else if detail==nil{Button("重新加载"){load(allowScript:true,allowPOST:allowPOST)}}
                if let detail {
                    if switchFrom != nil {
                        Picker("换源后章节",selection:$switchIndex){Text("请选择章节").tag(Optional<Int>.none);ForEach(detail.chapters.filter{SourceSwitch.isReadable($0)},id:\.url){Text($0.title).tag(Optional($0.index))}}
                        Button(saved ? "已换源":"确认换源"){switchConfirm=true}.disabled(saved || work != nil || switchIndex==nil || !switchAllowed)
                        if saved{Button("阅读此版本",systemImage:"book"){openReading=true}}
                        if !switchWarning.isEmpty{Text(switchWarning).font(.caption).foregroundStyle(.secondary)}
                        Text("正文或原段落匹配时续读，否则从所选章开头阅读。原书、进度、书签和下载仍保留。").font(.caption)
                    }
                }
                if !status.isEmpty {Text(status).font(.caption).foregroundStyle(.secondary)}
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationTitle("书籍详情").readerThemedNavigation()
        .toolbar{ToolbarItem(placement:.topBarTrailing){
            Menu{detailMenuItems}label:{ReaderHeaderIcon(name:"ellipsis")}.accessibilityLabel("更多")
        }}
        .navigationDestination(isPresented:$showDetailLog){DiagnosticsView().readerThemedNavigation()}
        .navigationDestination(isPresented:$showGroups){if let detail{BookGroupingView(book:shelfBook ?? detail.book,chapters:detail.chapters,source:source,repository:repository){book in shelfBook=book;saved=true}}}
        .navigationDestination(isPresented:$showSourceSearch){if let detail{BookSearchView(records:availableSources,repository:repository,transport:transport,switchFrom:shelfBook ?? detail.book)}}
        .safeAreaInset(edge:.bottom){
            if switchFrom==nil{
                HStack(spacing:12){
                    Button(saved ? "已加入书架":"加入书架"){
                        if let detail{save(detail)}else{pendingAction=1;load(allowScript:true,allowPOST:allowPOST)}
                    }.frame(maxWidth:.infinity).readerGlassButton().disabled(saved || work != nil)
                    Button("阅读"){
                        if let detail{if saved{openReading=true}else{save(detail,read:true)}}else{pendingAction=2;load(allowScript:true,allowPOST:allowPOST)}
                    }.frame(maxWidth:.infinity).readerGlassProminentButton().disabled(work != nil)
                }.controlSize(.large).readerGlassGroup().padding(.horizontal,16).padding(.bottom,4)
            }
        }
        .navigationDestination(isPresented:$showTOC){directorySheet.onDisappear{if !showTOC{openSelectedChapter()}}}
        .onChange(of:showTOC){_,visible in if !visible{openSelectedChapter()}}
        .fullScreenCover(isPresented:$openReading,onDismiss:{
            selectedChapterURL=nil
            if let id=detail?.book.id{Task{@MainActor in
                if let fresh=try? await repository.libraryBook(id:id),fresh.origin==source.url{shelfBook=fresh}
            }}
        }){if let detail{NavigationStack{OriginalShelfReader(book:shelfBook ?? detail.book,repository:repository,records:[source],transport:transport,cache:detailCache,initialPermission:activePermission,presentedAsCover:true,selectedChapterURL:selectedChapterURL)}}}
        .task{
            guard !initialLoad else{return};initialLoad=true
            availableSources=(try? await repository.load()) ?? [source]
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
        .alert("先将原书加入书架？",isPresented:$confirmSavingForSwitch){
            Button("取消",role:.cancel){}
            Button("加入并查找其他来源"){prepareSourceSwitch()}
        }message:{Text("换源会保留原书和新版本，方便随时返回。")}
        .confirmationDialog("确认切换到新书源？",isPresented:$switchConfirm,titleVisibility:.visible){Button(needsAuthorConfirmation ? "我已核对是同一本书" : "确认换源"){if let detail,let index=switchIndex{performSwitch(detail,index:index)}}}message:{Text(needsAuthorConfirmation ? "作者信息不全，请核对书名、简介和目录后再确认。原书会保留。" : "新版本加入书架，原书及下载保留。")}
        .onDisappear{work?.cancel();coverWork?.cancel()}
    }
    @ViewBuilder private var detailMenuItems:some View{
        ShareLink(item:hit.bookURL){Label("分享书籍链接",systemImage:"square.and.arrow.up")}
        Button("刷新",systemImage:"arrow.clockwise"){pendingAction=0;load(allowScript:true,allowPOST:allowPOST)}.disabled(work != nil)
        if let detail,saved,switchFrom==nil{NavigationLink("书籍管理"){SavedTOCView(book:detail.book,repository:repository,records:[source],transport:transport,cache:detailCache)}}
        Button("刷新封面",systemImage:"photo"){loadCover(explicit:true)}
        Button("复制书籍链接",systemImage:"doc.on.doc"){UIPasteboard.general.string=hit.bookURL.absoluteString}
        if let url=detail?.book.tocURL{Button("复制目录链接",systemImage:"link"){UIPasteboard.general.string=url}}
    }
    private func permission(allowScript:Bool=false,allowLogin:Bool=false,allowPOST:Bool=false)throws->SearchPermission {
        guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
        let network=allowScript && MainSourceEngine.needsNetwork(source) && !allowLogin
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
                var detailTransport:any BookPageTransport=transport
                #if DEBUG && targetEnvironment(simulator)
                if let fixture=ReaderSimulatorLibrary.searchFixture{detailTransport=fixture}
                #endif
                let loaded=try await plan.load(using:detailTransport)
                try Task.checkCancellation()
                var alreadySaved=false
                var suggested:Int?
                if switchFrom==nil,let existing=try await repository.libraryBook(id:loaded.book.id),existing.origin==source.url{alreadySaved=true;shelfBook=existing}
                if let old=switchFrom {
                    let oldChapters=try await repository.libraryChapters(bookID:old.id)
                    needsAuthorConfirmation=SourceSwitch.requiresAuthorConfirmation(title:old.title,author:old.author,otherTitle:loaded.book.title,otherAuthor:loaded.book.author)
                    switchAllowed=SourceSwitch.catalogCoverage(old:oldChapters,new:loaded.chapters) && (needsAuthorConfirmation || SourceSwitch.matchesBook(title:old.title,author:old.author,otherTitle:loaded.book.title,otherAuthor:loaded.book.author))
                    suggested=needsAuthorConfirmation ? nil : SourceSwitch.suggestedChapter(previous:old,oldChapters:oldChapters,newChapters:loaded.chapters)
                    switchWarning = !switchAllowed ? "目录明显缩短或书名作者不一致，不能换源；原书保留。" : needsAuthorConfirmation ? "作者信息不全，请核对简介并手动选择章节。" : (suggested==nil ? "没有唯一匹配章节，请手动选择。" : "已匹配原章节；提交前将验证正文。")
                }
                guard try await repository.load().contains(source),granted.isReusable(for:source,issuer:transport.authorizationStore) else{throw SearchFailure.permission}
                try Task.checkCancellation()
                detail=loaded;switchIndex=suggested;saved=alreadySaved;loadCover()
                status=""
                let action=pendingAction;pendingAction=0
                if switchFrom==nil,action != 0{
                    if saved{if action==2{openReading=true}}
                    else{handedOff=true;work=nil;save(loaded,read:action==2)}
                }
            }catch is CancellationError{pendingAction=0;status="已取消"}catch{
                if Task.isCancelled{pendingAction=0;status="已取消";return}
                pendingAction=0;status="加载失败："+SearchDiagnostic.message(error)+"。可重试或更换书源。"
                if reuse,detail==nil{onInitialFailure?()}
            }
        }
    }
    private var coverConsent:String{
        guard let raw=rawCover,let (_,url)=ReaderSourceImage.target(raw,source:source,allowCrossOrigin:true),let origin=HTTPSOrigin(url) else{return "封面地址不受支持。"}
        return "仅匿名访问 "+origin.display+" 的该图片，不发送登录信息。同源图片失败时可重试一次，附带公开站点根地址。"
    }
    private func loadCover(explicit:Bool=false){
        coverWork?.cancel()
        guard let raw=rawCover else{return}
        if !explicit,let cached=ReaderSourceImage.cached(raw,source:source){cover=cached;coverStatus="";return}
        guard ReaderSourceImage.target(raw,source:source,allowCrossOrigin:true) != nil else{return}
        coverWork=Task{@MainActor in
            do{
                guard try await repository.load().contains(source) else{return}
                let image=try await ReaderSourceImage.load(raw,source:source,transport:transport,allowCrossOrigin:true)
                try Task.checkCancellation()
                guard try await repository.load().contains(source) else{return}
                cover=image;coverStatus=""
            }catch is CancellationError{}catch{coverStatus=SearchDiagnostic.message(error)}
        }
    }
    private func performSwitch(_ detail:BookDetail,index:Int){
        guard let old=switchFrom,switchAllowed,work==nil else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard let permission=activePermission,permission.isReusable(for:source,issuer:transport.authorizationStore),try await repository.load().contains(source),let chapter=detail.chapters.first(where:{$0.index==index}) else{throw SearchFailure.permission}
                let oldChapters=try await repository.libraryChapters(bookID:old.id)
                guard SourceSwitch.catalogCoverage(old:oldChapters,new:detail.chapters) else{throw SearchFailure.invalidResponse}
                let candidate=try SourceSwitch.replacement(previous:old,detail:detail,selectedIndex:index,confirmUnknownAuthor:needsAuthorConfirmation)
                status="正在验证目标章节正文"
                let plan=try ChapterContentPlan(source:source,book:detail.book,chapter:chapter,permission:permission,knownChapters:detail.chapters)
                let verified=try await ChapterLoader(transport:transport,cache:detailCache).load(plan,refresh:true)
                let replacement=try SourceSwitch.restoringPosition(in:candidate,previous:old,oldChapters:oldChapters,
                    newChapters:detail.chapters,verifiedText:verified.text)
                try Task.checkCancellation()
                guard permission.isReusable(for:source,issuer:transport.authorizationStore) else{throw SearchFailure.permission}
                try await repository.switchBook(expected:old,replacement:replacement,chapters:detail.chapters,expectedSource:source,keepOriginal:true)
                shelfBook=replacement;saved=true;switchWarning=""
                status=replacement.readingPosition?.contentDigest==nil ? "换源成功，从所选章开头阅读":"换源成功，已定位到原文"
                onSwitched?(replacement,detail.chapters,source,permission)
            }catch is CancellationError{status="换源已取消，原书保留"}catch{status="换源失败：目标正文、目录、授权或书架记录校验未通过；原书保留。"}
        }
    }
    @ViewBuilder private var directorySheet: some View {
        if let detail{ScrollViewReader{proxy in
            List{
                let filtered=detail.chapters.filter{tocQuery.isEmpty || $0.title.localizedCaseInsensitiveContains(tocQuery)}
                if filtered.isEmpty{ContentUnavailableView("没有匹配章节",systemImage:"magnifyingglass")}
                ForEach(tocReverse ? Array(filtered.reversed()):filtered,id:\.url) { chapter in
                    if switchFrom != nil, SourceSwitch.isReadable(chapter) {
                        Button { switchIndex = chapter.index; showTOC = false } label: {
                            OriginalTOCLabel(chapter:chapter,selected:switchIndex == chapter.index)
                        }
                    } else if switchFrom == nil, detail.book.isTextBook, SourceSwitch.isReadable(chapter), let activePermission {
                        NavigationLink {
                            ChapterPreview(detail:detail, chapter:chapter, source:source, permission:activePermission,
                                           repository:repository, transport:transport, cache:detailCache, saved:saved) {
                                queuedChapterURL = chapter.url
                                showTOC = false
                            }
                        } label: { OriginalTOCLabel(chapter:chapter) }
                    } else { OriginalTOCLabel(chapter:chapter) }
                }
            }.listStyle(.insetGrouped).searchable(text:$tocQuery,prompt:"搜索章节").navigationTitle("目录").readerThemedNavigation().toolbar{
                ToolbarItem(placement:.topBarTrailing){Button{tocReverse.toggle()}label:{Image(systemName:"arrow.up.arrow.down")}.accessibilityLabel("反转目录顺序")}
                ToolbarItem(placement:.confirmationAction){Button("关闭"){showTOC=false}}
            }
            .safeAreaInset(edge:.bottom){
                let visible=detail.chapters.filter{tocQuery.isEmpty || $0.title.localizedCaseInsensitiveContains(tocQuery)}
                let ordered=tocReverse ? Array(visible.reversed()):visible
                let current=directoryTarget(in:detail)
                HStack{
                    Button{if let first=ordered.first{withAnimation{proxy.scrollTo(first.url,anchor:.top)}}}label:{Label("到顶部",systemImage:"arrow.up.to.line")}
                    Spacer()
                    Button{
                        if let current{
                            tocQuery=""
                            DispatchQueue.main.async{withAnimation{proxy.scrollTo(current,anchor:.center)}}
                        }
                    }label:{Label("当前章",systemImage:"scope")}.disabled(current==nil)
                    Spacer()
                    Button{if let last=ordered.last{withAnimation{proxy.scrollTo(last.url,anchor:.bottom)}}}label:{Label("到底部",systemImage:"arrow.down.to.line")}
                }.font(.subheadline).padding(14).readerGlass(radius:22).padding(.horizontal,12)
            }
        }.onAppear{tocQuery=""}}
    }
    private func directoryTarget(in detail:BookDetail)->String?{
        if let switchIndex{return detail.chapters.first{$0.index==switchIndex}?.url}
        let book=shelfBook ?? detail.book
        if let url=book.readingPosition?.chapterURL{
            return detail.chapters.contains{$0.url==url} ? url:nil
        }
        return detail.chapters.first{$0.index==book.chapterIndex}?.url
    }
    private func openSelectedChapter() {
        guard let url = queuedChapterURL, let detail else { return }
        queuedChapterURL = nil
        selectedChapterURL = url
        if saved { openReading = true } else { save(detail, read:true) }
    }
    private func save(_ detail:BookDetail,read:Bool=false){
        work=Task { @MainActor in
            defer{work=nil}
            do{try await repository.addBook(detail.book,chapters:detail.chapters,expectedSource:source);saved=true;status="已保存书籍和目录";if read{openReading=true}}
            catch{
                if let existing=try? await repository.libraryBook(id:detail.book.id),existing.origin==source.url{
                    saved=true;status="已在书架中";if read{openReading=true}
                }else{selectedChapterURL=nil;status="保存失败，可能已存在同地址书籍；未覆盖已有阅读进度"}
            }
        }
    }
    private func prepareSourceSwitch(){
        guard let detail,work==nil else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                if let existing=try await repository.libraryBook(id:detail.book.id){
                    guard existing.origin==source.url else{throw ReadingStateError.conflict}
                    shelfBook=existing
                }
                else{try await repository.addBook(detail.book,chapters:detail.chapters,expectedSource:source);shelfBook=detail.book}
                saved=true;availableSources=try await repository.load()
                try Task.checkCancellation();showSourceSearch=true
            }catch{status="暂时无法打开换源，请重试。"}
        }
    }
}

@MainActor struct LocalShelfView:View {
    let repository:SourceRepository
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    let importSourceFile: () -> Void
    let openHistoryBook: (LibraryRecord) -> Void
    @Environment(\.readerChrome) private var chrome
    @State private var books:[LibraryRecord]=[]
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
    @State private var autoRefreshConsent=false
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
            .navigationTitle(LocalizedStringKey(selecting ? "书架管理":"书架")).readerThemedNavigation(root:!selecting)
            .searchable(text:$keyword,placement:.navigationBarDrawer(displayMode:.always),prompt:"筛选书架")
            .navigationDestination(isPresented:Binding(get:{shelfMenuDestination != nil},set:{if !$0{shelfMenuDestination=nil}})){
                if shelfMenuDestination=="jobs"{jobList.readerThemedNavigation()}
                else if shelfMenuDestination=="history"{historyList.readerThemedNavigation()}
                else{DiagnosticsView().readerThemedNavigation()}
            }
            .fullScreenCover(item:$openingBook,onDismiss:{Task{await reload()}}){book in
                NavigationStack{destination(book,presentedAsCover:true)}
            }
            .toolbar{
                if selecting{
                    ToolbarItem(placement:.cancellationAction){Button("完成"){selecting=false;selection.removeAll()}}
                    ToolbarItem(placement:.topBarTrailing){Button("调整顺序",systemImage:"arrow.up.arrow.down"){openManualOrder()}.disabled(books.count<2 || books.count>4096)}
                }else{
                    ToolbarItem(placement:.topBarTrailing){shelfGroupMenu}
                    ToolbarItem(placement:.topBarTrailing){Menu{
                        Picker("排序",selection:$sort){ForEach(OriginalShelfSort.allCases,id:\.self){option in Text(option.displayTitle).tag(option)}}
                    }label:{Image(systemName:"arrow.up.arrow.down")}.accessibilityLabel("书架排序")}
                    ToolbarItem(placement:.topBarTrailing){NavigationLink{BookSearchView(records:records,repository:repository,transport:transport)}label:{ReaderHeaderIcon(name:"magnifyingglass")}.accessibilityLabel("搜索书源")}
                    ToolbarItem(placement:.topBarTrailing){shelfMenu}
                }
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
            .sheet(isPresented:$groupSheet,onDismiss:{groupEditing=false;groupError=nil;deletingGroup=nil}){shelfGroupDialog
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
            .confirmationDialog("移除选中书籍的下载？",isPresented:$clearCacheConfirm,titleVisibility:.visible){Button("移除下载",role:.destructive){removeSelectedDownloads()}}message:{Text("保留书架、阅读进度和本地原书；移除离线章节和下载任务。")}
            .sheet(item:$editing,onDismiss:{Task{await reload()}}){ShelfEditView(book:$0,repository:repository)}
            .sheet(item:$details,onDismiss:{Task{await reload()}}){book in NavigationStack{SavedTOCView(book:book,repository:repository,records:records,transport:transport,cache:cache)}}
            .sheet(isPresented:$importing,onDismiss:{Task{await reload()}}){TXTImportView(repository:repository)}
            .sheet(isPresented:$importingEPUB,onDismiss:{Task{await reload()}}){EPUBImportView(repository:repository)}
    }

    private var shelfActionPresentation:some View{
        shelfFilePresentation
            .confirmationDialog("永久删除所选书籍？",isPresented:$deleting,titleVisibility:.visible){
                Button("删除",role:.destructive){deleteSelected()}
            }message:{Text("同时移除本地正文、封面、离线下载、目录、书签及进度；保留阅读历史。无法撤销。")}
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
            .onDisappear{autoRefreshTask?.cancel();autoRefreshTask=nil}
            .onChange(of:scenePhase){_,phase in
                if phase == .active{startAutoRefresh()}else{autoRefreshTask?.cancel();autoRefreshTask=nil}
            }
            .onChange(of:autoRefreshEnabled){_,enabled in updateAutoRefresh(enabled)}
            .refreshable{await refreshShelfFromGesture()}
    }
    private var shelfGroupDialog:some View{
        NavigationStack{groupManager
            .navigationTitle("分组管理").readerThemedNavigation()
            .toolbar{
                ToolbarItem(placement:.confirmationAction){Button("完成"){groupSheet=false}.disabled(groupMutation)}
                ToolbarItem(placement:.topBarTrailing){Button{editGroup(nil);groupCoverDraft=Data();groupAliasDraft="";groupOnlyReadDraft=false;groupSortDraft=nil;groupRefreshDraft=true}label:{Image(systemName:"plus")}.accessibilityLabel("添加分组")}
            }
        }
        .sheet(isPresented:$groupEditing){NavigationStack{groupEditorPanel}.presentationDetents([.medium,.large]).presentationDragIndicator(.visible).interactiveDismissDisabled(groupMutation)}
        .interactiveDismissDisabled(groupMutation)
        .confirmationDialog("删除分组？",isPresented:Binding(get:{deletingGroup != nil},set:{if !$0{deletingGroup=nil}}),titleVisibility:.visible){
            Button("删除分组",role:.destructive){if let name=deletingGroup{renameGroup(name,to:nil)};deletingGroup=nil}
            Button("取消",role:.cancel){deletingGroup=nil}
        }message:{Text("删除分组及其归属，不删除任何书籍、正文或阅读进度。")}
    }
    private var shelfAutoRefreshDialog:some View{
        NavigationStack{Form{
                    Toggle("书架前台自动更新",isOn:Binding(get:{autoRefreshEnabled},set:{enabled in if enabled{autoRefreshConsent=true}else{autoRefreshEnabled=false}}))
                    Picker("检查间隔",selection:$autoRefreshHours){
                        Text("6小时").tag(6);Text("12小时").tag(12);Text("24小时").tag(24)
                    }
                }.navigationTitle("自动更新").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){autoRefreshSettings=false}}}
                    .confirmationDialog("开启书架前台自动更新？",isPresented:$autoRefreshConsent,titleVisibility:.visible){Button("确认开启"){autoRefreshEnabled=true}}message:{Text("仅授权当前启用书源的匿名静态访问，30分钟后需重新确认，不运行 JS 或使用登录会话。")}}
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
    private var emptyShelf:some View {
        let hasSources = records.contains { $0.kind == .book && $0.enabled }
        return ContentUnavailableView {
            Label("书架为空",systemImage:"books.vertical")
        } description: {
            Text(hasSources ? "搜索感兴趣的书，也可以导入本地书籍。" : "导入 TXT 或 EPUB 即可阅读。在线搜索需要先添加书源。")
        } actions: {
            VStack(spacing:12) {
                if hasSources {
                    NavigationLink {
                        BookSearchView(records:records,repository:repository,transport:transport)
                    } label: { Label("搜索书籍",systemImage:"magnifyingglass") }
                    .readerGlassProminentButton()
                } else {
                    Button(action:importSourceFile) {
                        Label("导入书源文件",systemImage:"doc.badge.plus")
                    }.readerGlassProminentButton()
                }
                Button { localChoice=true } label: {
                    Label("导入本地书籍",systemImage:"square.and.arrow.down")
                }.readerGlassButton()
            }.controlSize(.large)
        }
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
            if books.isEmpty, error.isEmpty, keyword.isEmpty, !selecting {
                emptyShelf
            } else if visible.isEmpty {
                VStack(spacing:8){
                    Spacer()
                    Text(error.isEmpty ? (books.isEmpty ? "书架为空":(!keyword.isEmpty ? "没有匹配的书籍":"当前分组为空")):error)
                        .font(.system(size:17*chrome.fontScale)).foregroundStyle(error.isEmpty ? Color.secondary:.red)
                        .multilineTextAlignment(.center).padding(.horizontal,24)
                    if !error.isEmpty { Button("重新加载") { Task { await reload() } }.buttonStyle(.bordered) }
                    else if !keyword.isEmpty { Button("清除筛选"){keyword=""}.buttonStyle(.bordered) }
                    else if !books.isEmpty { Button("显示全部书籍"){group=nil;systemGroup=nil}.buttonStyle(.bordered) }
                    Spacer()
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }else if columns>=3 && !selecting{
                ScrollView{
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:min(6,max(3,columns))),spacing:16){
                        ForEach(visible){book in
                            Button{openingBook=book}label:{
                                VStack(alignment:.leading,spacing:5){
                                    shelfCover(book).aspectRatio(66.0/90.0,contentMode:.fit)
                                    Text(book.title).font(.subheadline).lineLimit(2).foregroundStyle(.primary)
                                }
                            }.buttonStyle(.plain).contextMenu{Button("书籍详情",systemImage:"info.circle"){details=book};Button("编辑",systemImage:"square.and.pencil"){editing=book}}
                        }
                    }.padding(12)
                }
            }else{
                List{
                    if !error.isEmpty{Text(error).foregroundStyle(.red)}
                    Section{ForEach(visible){book in shelfRow(book)}}
                }.listStyle(.insetGrouped).scrollContentBackground(.hidden)
            }
        }.background{ReaderPageBackground()}
        .safeAreaInset(edge:.bottom){if selecting{shelfSelectionBar}}
    }
    private var shelfSelectionBar:some View{
        VStack(spacing:10){
            HStack{
                Button{let ids=Set(visible.map(\.id));if ids.isSubset(of:selection){selection.subtract(ids)}else{selection.formUnion(ids)}}label:{Label(!visible.isEmpty && Set(visible.map(\.id)).isSubset(of:selection) ? "取消全选":"全选",systemImage:"checklist")}
                Spacer();Text("已选 \(selection.count) 本").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing:16){
                Button{targetGroup=group ?? "";moving=true}label:{Label("分组",systemImage:"folder")}.disabled(selection.isEmpty)
                Spacer();Button(role:.destructive){deleting=true}label:{Label("删除",systemImage:"trash")}.disabled(selection.isEmpty)
                Spacer();Menu{
                    Button("允许更新",systemImage:"checkmark.circle"){setSelectedUpdate(true)}
                    Button("禁止更新",systemImage:"minus.circle"){setSelectedUpdate(false)}
                    Button("移除下载",systemImage:"trash"){clearCacheConfirm=true}
                    Button("更新目录",systemImage:"arrow.clockwise"){batchRefresh=true}
                    Button("调整顺序",systemImage:"arrow.up.arrow.down"){openManualOrder()}.disabled(books.count<2 || books.count>4096)
                }label:{Label("更多",systemImage:"ellipsis.circle")}
            }
        }.readerBatchBar()
    }
    private var shelfGroupMenu:some View{
        ReaderAnchoredMenu(title:"书架分组",symbol:"rectangle.3.group"){
            ReaderMenuButton(title:groupTitle("全部",key:groupKey(nil)),symbol:"books.vertical",selected:systemGroup==nil && group==nil){systemGroup=nil;group=nil}
            ForEach(ShelfSystemGroup.allCases.filter{systemGroupVisible($0) && books.contains(where:$0.matches)},id:\.self){item in
                ReaderMenuButton(title:groupTitle(item.rawValue,key:item.key),symbol:"folder",selected:systemGroup==item){group=nil;systemGroup=item}
            }
            ForEach(groupNames.filter{!hiddenGroups.contains(groupKey($0))},id:\.self){name in
                ReaderMenuButton(title:name,symbol:"folder",selected:systemGroup==nil && group==name){systemGroup=nil;group=name}
            }
        }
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
        List{
            Section{
                groupManagerRow("全部",value:nil,builtin:true)
                ForEach(ShelfSystemGroup.allCases.filter{$0 != .video || books.contains(where:$0.matches) || groupSettings[$0.key] != nil || hiddenGroups.contains("show:"+$0.key)},id:\.self){item in systemGroupRow(item)}
            }
            Section("自定义分组"){ForEach(groupNames,id:\.self){name in groupManagerRow(name,value:name,builtin:false)}}
            if let groupError{Text(groupError).font(.footnote).foregroundStyle(.red)}
        }.listStyle(.insetGrouped)
    }
    private var groupEditorPanel:some View{
        Form{
            Section("分组资料"){
                ReaderOriginalGroupCover(bytes:$groupCoverDraft)
                TextField("分组名称",text:editingSystemGroup != nil || editingAll || groupEditor=="" ? $groupAliasDraft:$groupName)
                Picker("排序",selection:$groupSortDraft){
                    Text("默认").tag(nil as OriginalShelfSort?)
                    ForEach(OriginalShelfSort.allCases,id:\.self){option in Text(option.displayTitle).tag(Optional(option))}
                }
            }
            Section("更新设置"){
                Toggle("允许下拉刷新",isOn:$groupRefreshDraft)
                if groupRefreshDraft && (groupEditor != nil || editingAll || editingSystemGroup != nil){Toggle("只更新已读",isOn:$groupOnlyReadDraft)}
            }
            if let groupError{Text(groupError).font(.footnote).foregroundStyle(.red)}
        }.navigationTitle(groupEditor==nil && editingSystemGroup==nil && !editingAll ? "添加分组":"编辑分组")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.cancellationAction){Button("取消"){groupEditing=false}.disabled(groupMutation)}
            ToolbarItem(placement:.confirmationAction){Button("保存"){confirmGroupEdit()}.disabled(groupMutation)}
        }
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
                Button("编辑",systemImage:"square.and.pencil"){if value==nil{editGroup(nil);editingAll=true;groupName="全部"}else{editGroup(value)}}.buttonStyle(.plain).foregroundStyle(.secondary)
                if !builtin,let value{Menu{Button("上移",systemImage:"arrow.up"){moveGroup(value,by:-1)};Button("下移",systemImage:"arrow.down"){moveGroup(value,by:1)};Button("删除",role:.destructive){deletingGroup=value}}label:{Image(systemName:"ellipsis").foregroundStyle(.secondary)}.disabled(groupMutation)}
                ReaderOriginalSwitch(label:"显示 "+title,isOn:Binding(get:{!hiddenGroups.contains(groupKey(value))},set:{groupVisible(value,$0)})).disabled(value==nil)
            }.padding(.horizontal,8).frame(minHeight:64)
        }
    }
    private func systemGroupRow(_ item:ShelfSystemGroup)->some View{
        VStack(spacing:0){HStack(spacing:10){Text(groupTitle(item.rawValue,key:item.key)+"("+item.rawValue+")").font(.system(size:15*chrome.fontScale)).foregroundStyle(.secondary).lineLimit(2);Spacer(minLength:0);Button("编辑",systemImage:"square.and.pencil"){
            editGroup(nil);editingSystemGroup=item;groupName=item.rawValue;groupSortDraft=groupSettings[item.key]?.sort;groupRefreshDraft=groupSettings[item.key]?.refresh ?? true;groupCoverDraft=groupSettings[item.key]?.cover ?? Data();groupAliasDraft=groupSettings[item.key]?.alias ?? "";groupOnlyReadDraft=groupSettings[item.key]?.onlyRead ?? false
        }.buttonStyle(.plain).foregroundStyle(.secondary)
        ReaderOriginalSwitch(label:"显示 "+item.rawValue,isOn:Binding(get:{systemGroupVisible(item)},set:{setSystemGroupVisible(item,$0)}))}.padding(.horizontal,8).frame(minHeight:64)
        }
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
    private func removeSelectedDownloads(){let ids=selection;Task{@MainActor in do{for id in ids{try await repository.clearOffline(bookID:id,removeContent:true)};await reload()}catch{self.error=error.localizedDescription}}}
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
    private var historyList:some View{OriginalLibraryRecordsView(repository:repository,bookmarks:false,openBook:openHistoryBook)}
    private var jobList:some View{ReaderCacheExportView(repository:repository,records:records,transport:transport,cache:cache,initialGroup:group)}
    private var shelfMenu:some View{
        Menu{
            Button("更新目录",systemImage:"arrow.clockwise"){batchRefresh=true}.disabled(refreshSelection.isEmpty)
            Button("导入书籍",systemImage:"tray.and.arrow.down"){localChoice=true}
            Button("书架管理",systemImage:"checklist"){selecting=true;selection.removeAll()}
            Button("缓存/导出",systemImage:"arrow.down.to.line"){shelfMenuDestination="jobs"}
            Button("分组管理",systemImage:"folder"){groupSheet=true}
            Button("导入原版分组",systemImage:"folder.badge.plus"){androidGroupImport=true}
            Button("书架布局",systemImage:"square.grid.2x2"){layoutSheet=true}
            Button("书架书单",systemImage:"books.vertical"){shelfExchange=true}
            Button("阅读历史",systemImage:"clock.arrow.circlepath"){shelfMenuDestination="history"}
            Button("自动更新设置",systemImage:"arrow.trianglehead.clockwise"){autoRefreshSettings=true}
            Button("日志",systemImage:"list.bullet.rectangle"){shelfMenuDestination="log"}
        }label:{ReaderHeaderIcon(name:"ellipsis")}.accessibilityLabel("更多")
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
            Button{openingBook=book}label:{
                HStack{ shelfLabel(book);Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)}
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .contextMenu{Button("书籍详情",systemImage:"info.circle"){details=book};Button("编辑",systemImage:"square.and.pencil"){editing=book}}
                .swipeActions{Button("编辑",systemImage:"square.and.pencil"){editing=book}.tint(.blue)}
        }
    }
    private func destination(_ book:LibraryRecord,presentedAsCover:Bool=false)->some View{
        OriginalShelfReader(book:book,repository:repository,records:records,transport:transport,cache:cache,presentedAsCover:presentedAsCover)
    }
    private func shelfLabel(_ book:LibraryRecord)->some View{
        HStack(alignment:.center,spacing:12){
            OriginalBookCover(book:book,repository:repository,groupCover:groupSettings[activeGroupKey]?.cover,source:records.first{$0.kind == .book && $0.enabled && $0.url==book.origin},transport:transport).frame(width:54,height:76)
            VStack(alignment:.leading,spacing:5){
                HStack{
                    Text(book.title).font(.headline).foregroundStyle(.primary).lineLimit(1)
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
        OriginalBookCover(book:book,repository:repository,groupCover:groupSettings[activeGroupKey]?.cover,source:records.first{$0.kind == .book && $0.enabled && $0.url==book.origin},transport:transport).overlay(alignment:.topTrailing){
            let unread=OriginalShelfReadStatus.unread(book)
            if showUnread,unread>0{Text(String(unread)).font(.caption2).padding(4).foregroundStyle(.white).background(Color.accentColor,in:Capsule())}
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
    @Environment(\.dismiss) private var dismiss
    @State private var chapters:[ChapterRecord]=[]
    @State private var latestBook:LibraryRecord?
    @State private var offline=Set<String>()
    @State private var refreshing:Task<Void,Never>?
    @State private var refreshStatus=""
    @State private var availableSources:[SourceDocument]=[]
    @State private var editing=false
    @State private var grouping=false
    @State private var changingCover=false
    @State private var coverAddress=""
    @State private var deleting=false
    @State private var directoryQuery=""
    @State private var reverse=false
    @State private var error=""
    private var current:LibraryRecord{latestBook ?? book}
    private var activeSource:SourceDocument?{(availableSources.isEmpty ? records:availableSources).first{$0.kind == .book && $0.enabled && $0.url==book.origin}}
    var body:some View{
        List{
            Section{
                VStack(spacing:12){
                    OriginalBookCover(book:current,repository:repository,source:activeSource,transport:transport)
                        .frame(width:126,height:180).clipShape(RoundedRectangle(cornerRadius:8)).shadow(radius:6)
                    Text(current.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                    if let kind=current.fields["kind"]?.string,!kind.isEmpty{Text(kind).font(.subheadline).foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity).padding(.vertical,16)
                LabeledContent("作者",value:current.author.isEmpty ? "未知作者":current.author)
                HStack{
                    LabeledContent("来源",value:activeSource?.name ?? current.fields["originName"]?.string ?? (current.isLocalBook ? "本地书籍":"书源不可用"))
                    if !current.isLocalBook,current.isTextBook{
                        NavigationLink("换源"){BookSearchView(records:availableSources.isEmpty ? records:availableSources,repository:repository,transport:transport,switchFrom:current,onSwitched:{_,_,_,_ in dismiss()})}.fixedSize()
                    }
                }
                LabeledContent("最新",value:current.fields["latestChapterTitle"]?.string ?? chapters.last?.title ?? "暂无")
                Button{grouping=true}label:{HStack{LabeledContent("分组",value:current.shelfGroups.isEmpty ? "未分组":current.shelfGroups.joined(separator:"、"));Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)}}.buttonStyle(.plain)
                NavigationLink{directoryView}label:{LabeledContent("目录",value:"\(chapters.count) 章")}
                if let count=current.fields["wordCount"]?.string,!count.isEmpty{LabeledContent("字数",value:count)}
            }
            Section("简介"){Text(current.fields["intro"]?.string ?? "暂无简介").font(.body)}
            if !current.isLocalBook,current.isTextBook,!chapters.isEmpty{
                Section{NavigationLink("离线下载"){OfflineDownloadView(book:current,chapters:chapters,source:activeSource,repository:repository,transport:transport,cache:cache)}}
            }
            if !refreshStatus.isEmpty{Text(refreshStatus).font(.caption)}
            if !error.isEmpty{Text(error).foregroundStyle(.secondary)}
        }.listStyle(.insetGrouped).navigationTitle("书籍信息").readerThemedNavigation()
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){Button{editing=true}label:{Image(systemName:"square.and.pencil")}.accessibilityLabel("编辑")}
            ToolbarItem(placement:.topBarTrailing){ShareLink(item:current.isLocalBook ? current.title:current.id){Image(systemName:"square.and.arrow.up")}}
            ToolbarItem(placement:.topBarTrailing){Menu{
                if activeSource != nil{
                    Button("更换网络封面",systemImage:"photo"){coverAddress=current.fields["readerCoverOverride"]?.string ?? current.fields["coverUrl"]?.string ?? "";changingCover=true}
                    if current.fields["readerCoverOverride"] != nil{Button("恢复原封面"){saveCover(nil)}}
                    Button("刷新详情与目录",systemImage:"arrow.clockwise"){refreshTOC(allowScript:true,allowPOST:true)}.disabled(refreshing != nil)
                }
                NavigationLink("阅读进度迁移"){BookProgressTransferView(bookID:book.id,repository:repository,onRestored:{await reload()})}
            }label:{Image(systemName:"ellipsis.circle")}}
        }
        .safeAreaInset(edge:.bottom){
            HStack(spacing:12){
                Button("删除书籍",role:.destructive){deleting=true}.frame(maxWidth:.infinity).readerGlassButton()
                NavigationLink{OriginalShelfReader(book:current,repository:repository,records:availableSources.isEmpty ? records:availableSources,transport:transport,cache:cache)}label:{Text("阅读").frame(maxWidth:.infinity)}.readerGlassProminentButton().disabled(chapters.isEmpty)
            }.padding(12).readerGlass(radius:24).padding(.horizontal,8)
        }
        .sheet(isPresented:$editing,onDismiss:{Task{await reload()}}){ShelfEditView(book:current,repository:repository)}
        .navigationDestination(isPresented:$grouping){BookGroupingView(book:current,chapters:chapters,source:activeSource,repository:repository){latestBook=$0}}
        .alert("更换网络封面",isPresented:$changingCover){
            TextField("图片 HTTPS 地址",text:$coverAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("保存"){saveCover(coverAddress.trimmingCharacters(in:.whitespacesAndNewlines))}
            Button("取消",role:.cancel){}
        }
        .confirmationDialog("删除这本书？",isPresented:$deleting,titleVisibility:.visible){
            Button("删除",role:.destructive){Task{@MainActor in do{try await repository.deleteShelf(ids:[book.id]);dismiss()}catch{self.error="删除失败"}}}
        }
        .onAppear{Task{await reload()}}
        .onDisappear{refreshing?.cancel()}
    }
    private var directoryView:some View{
        let completed = current.completedChapterURLs
        let ordered=reverse ? Array(filteredChapters.reversed()):filteredChapters
        return ScrollViewReader{proxy in
            List{
                ForEach(ordered,id:\.url){chapter in chapterRow(chapter,read:completed.contains(chapter.url))}
            }.listStyle(.plain).tint(.primary).navigationTitle("目录").readerThemedNavigation()
                .searchable(text:$directoryQuery,prompt:"搜索章节")
                .toolbar{ToolbarItem(placement:.topBarTrailing){Button{reverse.toggle()}label:{Image(systemName:"arrow.up.arrow.down")}.accessibilityLabel(reverse ? "恢复正序":"倒序")}}
                .safeAreaInset(edge:.bottom){
                    HStack{
                        Button{if let row=ordered.first{withAnimation{proxy.scrollTo(row.url,anchor:.top)}}}label:{Label("到顶部",systemImage:"arrow.up.to.line")}
                        Spacer()
                        if let selected=current.readingPosition?.chapterURL,ordered.contains(where:{$0.url==selected}){
                            Button("当前章节"){withAnimation{proxy.scrollTo(selected,anchor:.center)}}
                            Spacer()
                        }
                        Button{if let row=ordered.last{withAnimation{proxy.scrollTo(row.url,anchor:.bottom)}}}label:{Label("到底部",systemImage:"arrow.down.to.line")}
                    }.font(.subheadline).padding(14).readerGlass(radius:22).padding(.horizontal,12)
                }
        }
    }
    private var filteredChapters:[ChapterRecord]{chapters.filter{directoryQuery.isEmpty || $0.title.localizedCaseInsensitiveContains(directoryQuery)}}
    private func saveCover(_ address:String?){
        Task{@MainActor in
            do{
                if let address{
                    guard let source=activeSource else{throw SearchFailure.permission}
                    _=try await ReaderSourceImage.load(address,source:source,transport:transport,allowCrossOrigin:true)
                }
                try await repository.setShelfCover(bookID:book.id,url:address)
                await reload()
            }catch{self.error="封面更换失败，请检查图片地址"}
        }
    }
    @ViewBuilder private func chapterRow(_ chapter:ChapterRecord,read:Bool)->some View{
        if chapter.isLocalVolumeHeading,book.isTextBook{
            NavigationLink{ textDestination(activeSource,index:chapter.index) }label:{OriginalTOCLabel(chapter:chapter,read:read)}
        }else if chapter.fields["isVolume"] == .bool(true){
            OriginalTOCLabel(chapter:chapter,read:read).foregroundStyle(.secondary)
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
            NavigationLink{ textDestination(nil,index:chapter.index) }label:{OriginalTOCLabel(chapter:chapter,read:read)}
        }else if let source=activeSource,source.bookType == .text{
            NavigationLink{ textDestination(source,index:chapter.index) }label:{OriginalTOCLabel(chapter:chapter,offline:offline.contains(chapter.url),selected:current.readingPosition?.chapterURL == chapter.url,read:read)}
        }else if offline.contains(chapter.url){
            NavigationLink{ textDestination(nil,index:chapter.index) }label:{OriginalTOCLabel(chapter:chapter,offline:true,read:read)}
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
                refreshStatus=""
            }catch is CancellationError{refreshStatus="已取消更新"}catch is ReadingStateError{refreshStatus="目录或下载有变化，已保留原数据。请先核对下载任务，或重新打开本书。"}catch{if !Task.isCancelled{try? await repository.markShelfRefreshFailure(expected:baseline,source:source)};refreshStatus="目录更新失败，旧数据未被替换"}
        }
    }
    private func reload()async{
        do{
            availableSources=try await repository.load()
            latestBook=try await repository.libraryBook(id:book.id)
            chapters=try await repository.libraryChapters(bookID:book.id)
            offline=try await repository.offlineURLs(bookID:book.id)
            error=latestBook==nil ? "书籍已删除或换源，请返回书架":""
        }catch{self.error="目录读取失败"}
    }
}

@MainActor private struct OriginalBookCover:View{
    @Environment(\.readerChrome) private var chrome
    let book:LibraryRecord
    let repository:SourceRepository
    var groupCover:Data?=nil
    var remote:UIImage?=nil
    var source:SourceDocument?=nil
    var transport:AnonymousSearchTransport?=nil
    @State private var loaded:UIImage?
    private var raw:String?{book.fields["readerCoverOverride"]?.string ?? book.fields["coverUrl"]?.string}
    var body:some View{
        ZStack{
            RoundedRectangle(cornerRadius:3).fill(Color.secondary.opacity(0.12))
            if let asset=book.localCoverAsset{LocalAssetImage(bookID:book.id,asset:asset,repository:repository)}
            else if let image=loaded ?? remote{Image(uiImage:image).resizable().scaledToFill()}
            else if let groupCover,let image=UIImage(data:groupCover){Image(uiImage:image).resizable().scaledToFill()}
            else if !chrome.defaultCover.isEmpty,let image=UIImage(data:chrome.defaultCover){Image(uiImage:image).resizable().scaledToFill()}
            else{VStack(spacing:5){Image(systemName:"book.closed").font(.title2);Text(book.title).font(.caption2).lineLimit(3).multilineTextAlignment(.center)}.foregroundStyle(.secondary).padding(6)}
        }.clipShape(RoundedRectangle(cornerRadius:3))
        .task(id:(source?.id ?? "")+"|"+(raw ?? "")){
            loaded=nil
            guard !book.isLocalBook,let source,let transport,let raw,!raw.isEmpty else{return}
            if let image=ReaderSourceImage.cached(raw,source:source){loaded=image;return}
            do{
                guard try await repository.load().contains(source) else{return}
                let image=try await ReaderSourceImage.load(raw,source:source,transport:transport,allowCrossOrigin:true)
                try Task.checkCancellation();loaded=image
            }catch{}
        }
    }
}

// Direct shelf entry, retaining the original chapter and progress records.
@MainActor struct OriginalShelfReader:View{
    let book:LibraryRecord
    let repository:SourceRepository
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    var initialPermission:SearchPermission?=nil
    var presentedAsCover=false
    var selectedChapterURL:String?=nil
    @Environment(\.dismiss) private var dismiss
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
                else if current.isTextBook || current.isLocalBook{
                    let target = chapters.first { $0.url == selectedChapterURL }
                    OriginalReaderSession(book:current,chapters:chapters,initialIndex:target?.index ?? current.chapterIndex,source:source,transport:transport,cache:cache,repository:repository,resume:target == nil,initialPermission:initialPermission)
                }
                else{SavedTOCView(book:current,repository:repository,records:records,transport:transport,cache:cache)}
            }else if ready{SavedTOCView(book:current ?? book,repository:repository,records:records,transport:transport,cache:cache)}
            else if !error.isEmpty{Text(error)}
            else{ProgressView()}
        }.toolbar(.hidden,for:.tabBar)
        .toolbar{
            if presentedAsCover && (!ready || chapters.isEmpty || current?.isTextBook != true){
                ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}
            }
        }
        .task{
            guard !ready else{return}
            do {
                current = try await repository.libraryBook(id:book.id)
                chapters = try await repository.libraryChapters(bookID:book.id)
                if let selectedChapterURL, !chapters.contains(where:{ $0.url == selectedChapterURL }) {
                    error = "书架目录与当前版本不同，请在书籍管理中更新目录。"
                    return
                }
                ready = true
            }
            catch{self.error=error.localizedDescription}
        }
    }
}
