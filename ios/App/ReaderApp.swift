// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SourceCore
import StorageCore
import RuleEngine
import WebLoginCore
import NetworkCore
import BookSearchCore
import ContentCore
import TypographyCore
import DiagnosticsCore
import BackgroundTasks

@main
struct ReaderApp:App{
    var body:some Scene{WindowGroup{RootView()}.backgroundTask(.appRefresh(RuleTaskRunner.identifier)){await RuleTaskRunner.shared.background()}}
}
private enum ReaderSection:String,CaseIterable,Identifiable{
    case shelf,discover,feeds,profile
    var id:String{rawValue}
    var title:String{switch self{case .shelf:return "书架";case .discover:return "发现";case .feeds:return "订阅";case .profile:return "我的"}}
    var systemIcon:String{switch self{case .shelf:return "books.vertical";case .discover:return "safari";case .feeds:return "newspaper";case .profile:return "person.crop.circle"}}
    var icon:String{switch self{case .shelf:return "ic_bottom_books";case .discover:return "ic_bottom_explore";case .feeds:return "ic_bottom_rss_feed";case .profile:return "ic_bottom_person"}}
}
@MainActor struct RootView:View{
    @State private var sources:[SourceDocument]=[]
    @State private var generation=UUID()
    @State private var section:ReaderSection = .shelf
    @State private var sidebar:ReaderSection? = .shelf
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("reader.ruleTasks.v1") private var taskData=Data()
    @AppStorage("reader.ruleTasks.paused.v1") private var tasksPaused=false
    @AppStorage("reader.ruleTasks.background.v1") private var backgroundTasks=false
    @AppStorage("reader.openShelfIntent.v1") private var shelfIntent=""
    @AppStorage("reader.rulesub.catalog.v1") private var ruleCatalogData=Data()
    @AppStorage("reader.appearance.v1") private var appearance:AppAppearance = .system
    @AppStorage("reader.accent.v1") private var accent:AppAccent = .blue
    @Environment(\.colorScheme) private var systemScheme
    @AppStorage("reader.ccssne.theme.enabled") private var originalColors=true
    @AppStorage("reader.ccssne.ui.fontScale") private var uiFontScale=1.0
    @AppStorage("reader.ccssne.ui.navShadow") private var navShadow=12.0
    @AppStorage("reader.ui.liquidGlass") private var liquidGlass=true
    @AppStorage("reader.ui.floatingTabBar") private var floatingTabBar=true
    @AppStorage("reader.ccssne.ui.immersiveNavigation") private var immersiveNavigation=true
    @AppStorage("reader.ccssne.day.image") private var dayImage=Data()
    @AppStorage("reader.ccssne.night.image") private var nightImage=Data()
    @AppStorage("reader.ccssne.day.imageBlur") private var dayBlur=0
    @AppStorage("reader.ccssne.night.imageBlur") private var nightBlur=0
    @AppStorage("reader.ccssne.day.transparentNavBar") private var dayTransparent=false
    @AppStorage("reader.ccssne.night.transparentNavBar") private var nightTransparent=false
    @AppStorage("reader.ccssne.ui.defaultCover") private var defaultCover=Data()
    @AppStorage("reader.ccssne.day.primary") private var dayPrimary="795548"
    @AppStorage("reader.ccssne.day.accent") private var dayAccent="E53935"
    @AppStorage("reader.ccssne.day.background") private var dayBackground="F5F5F5"
    @AppStorage("reader.ccssne.day.bottom") private var dayBottom="EEEEEE"
    @AppStorage("reader.ccssne.night.primary") private var nightPrimary="546E7A"
    @AppStorage("reader.ccssne.night.accent") private var nightAccent="D84315"
    @AppStorage("reader.ccssne.night.background") private var nightBackground="212121"
    @AppStorage("reader.ccssne.night.bottom") private var nightBottom="303030"
    @AppStorage("reader.ccssne.showDiscovery") private var showDiscovery=true
    @AppStorage("reader.ccssne.showRss") private var showRss=true
    @AppStorage("reader.ccssne.defaultHome") private var defaultHome="shelf"
    @State private var started=false
    @State private var searchTransport:AnonymousSearchTransport
    @State private var chapterCache=ChapterCache(folder:URL.cachesDirectory.appendingPathComponent("Reader/ChapterCache-v1"))
    @State private var importing=false
    @State private var openedSourceFile:SourceImportFile?
    @State private var status:String?
    @State private var busy=false
    @AppStorage("reader.cleanup.v1") private var cleanupData=Data()
    private var cleanupBinding:Binding<CleanupPreferences>{Binding(get:{CleanupPreferences.decode(cleanupData)},set:{value in if let bytes=try? JSONEncoder().encode(value){cleanupData=bytes}})}
    @State private var loginRegistry:LoginRegistry
    @State private var repository=SourceRepository(store:SQLiteSourceStore(file:URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.sqlite"),legacyFile:URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.json")))
    init(){
        let grants=SourceAuthorizationStore.keychain()
        let registry=LoginRegistry(vault:KeychainCookieVault(),authorizationStore:grants)
        _loginRegistry=State(initialValue:registry)
        _searchTransport=State(initialValue:AnonymousSearchTransport(loginRegistry:registry,authorizationStore:grants))
    }
    var body:some View{
        navigation
            .id(generation)
            .environment(\.readerChrome,chrome)
            .tint(accentColor)
            .preferredColorScheme(appearance == .system ? nil:(appearance == .dark ? .dark:.light))
            .task{if !started{started=true;section=ReaderSection(rawValue:defaultHome).flatMap{availableSections.contains($0) ? $0:nil} ?? .shelf};await load();RuleTaskRunner.shared.schedule()}
            .task(id:scenePhase){await runForegroundTasks()}
            .sourceLocalImporter(isPresented:$importing,externalFile:$openedSourceFile,repository:repository,preferredKind:nil,onSave:sourceImportCompleted)
            .alert("阅读",isPresented:Binding(get:{status != nil},set:{if !$0{status=nil}})){
                Button("确定"){status=nil}
            }message:{Text(status ?? "")}
            .onOpenURL{url in
                if let route=ReaderRoute(url:url),let target=ReaderSection(rawValue:route.rawValue){section=availableSections.contains(target) ? target:.shelf}
                else if url.isFileURL,["json","txt"].contains(url.pathExtension.lowercased()){
                    openedSourceFile=SourceImportFile(url:url)
                }
            }
            .onChange(of:shelfIntent){_,value in if !value.isEmpty{section = .shelf;shelfIntent=""}}
            .onChange(of:scenePhase){_,value in
                if value == .active{if !shelfIntent.isEmpty{section = .shelf;shelfIntent=""};Task{@MainActor in if let current=try? await repository.load(){sources=current}}}
                if value == .background{RuleTaskRunner.shared.schedule()}
            }
            .onChange(of:taskData){_,_ in RuleTaskRunner.shared.schedule()}
            .onChange(of:tasksPaused){_,_ in RuleTaskRunner.shared.schedule()}
            .onChange(of:backgroundTasks){_,_ in RuleTaskRunner.shared.schedule()}
            .onChange(of:showDiscovery){_,_ in normalizeHome()}
            .onChange(of:showRss){_,_ in normalizeHome()}
            .onChange(of:section){_,value in sidebar=value}
            .onChange(of:sidebar){_,value in if let value{section=value}}
    }
    private func normalizeHome(){
        if !availableSections.contains(section){section = .shelf}
        if !availableSections.contains(where:{$0.rawValue==defaultHome}){defaultHome=ReaderSection.shelf.rawValue}
    }
    private var nativeTabBar:Bool{ReaderNativeUI.available && liquidGlass && floatingTabBar}
    private var darkTheme:Bool{appearance == .dark || (appearance == .system && systemScheme == .dark)}
    private var availableSections:[ReaderSection]{ReaderSection.allCases.filter{($0 != .discover || showDiscovery) && ($0 != .feeds || showRss)}}
    private var accentColor:Color{
        if originalColors,let color=ReadingPreferences.rgb(darkTheme ? nightAccent:dayAccent){return Color(cgColor:color)}
        switch accent{case .blue:return .blue;case .teal:return .teal;case .purple:return .purple;case .rose:return .pink;case .neutral:return .primary}
    }
    private var chrome:ReaderChrome{
        let raw=darkTheme ? nightPrimary:dayPrimary
        let hex=UInt32(raw.trimmingCharacters(in:CharacterSet(charactersIn:"#")),radix:16) ?? 0x795548
        let r=Double((hex>>16)&255)/255,g=Double((hex>>8)&255)/255,b=Double(hex&255)/255
        func linear(_ value:Double)->Double{value<=0.04045 ? value/12.92:pow((value+0.055)/1.055,2.4)}
        let dark=originalColors ? (0.2126*linear(r)+0.7152*linear(g)+0.0722*linear(b)<0.179):darkTheme
        let bg=originalColors ? Color(cgColor:ReadingPreferences.rgb(darkTheme ? nightBackground:dayBackground) ?? CGColor(gray:1,alpha:1)):Color(uiColor:.systemBackground)
        let header=originalColors ? Color(cgColor:ReadingPreferences.rgb(raw) ?? CGColor(gray:0.5,alpha:1)):Color(uiColor:.systemBackground)
        return ReaderChrome(background:bg,header:header,headerInk:ReaderNativeUI.available && liquidGlass ? .primary:(dark ? .white:.black),accent:accentColor,fontScale:min(1.3,max(0.85,uiFontScale)),shadow:min(24,max(0,navShadow)),image:originalColors ? (darkTheme ? nightImage:dayImage):Data(),imageBlur:originalColors ? Double(min(100,max(0,darkTheme ? nightBlur:dayBlur))):0,defaultCover:defaultCover,darkHeader:dark,liquidGlass:liquidGlass)
    }
    private var bottomColor:Color{
        guard immersiveNavigation,originalColors else{return Color(uiColor:.systemBackground)}
        return Color(cgColor:ReadingPreferences.rgb(darkTheme ? nightBottom:dayBottom) ?? CGColor(gray:0.9,alpha:1))
    }
    private var originalBottomBar:some View{
        HStack(spacing:0){
            ForEach(availableSections){item in
                Button{withAnimation(reduceMotion ? nil:.easeInOut(duration:0.20)){section=item}}label:{
                    Image(item.icon+(item==section ? "_s":"_e")).renderingMode(.template).resizable().scaledToFit()
                        .frame(width:25,height:25)
                        .foregroundStyle(item==section ? chrome.accent:Color.secondary)
                        .scaleEffect(item==section ? 1.06:1)
                        .animation(reduceMotion ? nil:.easeInOut(duration:0.20),value:section)
                        .frame(maxWidth:.infinity).frame(height:50)
                        .background{
                            if floatingTabBar && item==section{Capsule().fill(chrome.accent.opacity(0.12)).padding(.horizontal,6).padding(.vertical,5)}
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityAddTraits(item==section ? .isSelected:[])
            }
        }.modifier(ReaderBottomBarSurface(floating:floatingTabBar,tint:bottomColor,transparent:originalColors && (darkTheme ? nightTransparent:dayTransparent)))
    }
    private var navigation:some View{
        TabView(selection:$section){
            ForEach(availableSections){item in
                NavigationStack{
                    destination(item)
                        .safeAreaInset(edge:.bottom,spacing:0){if !nativeTabBar{originalBottomBar}}
                        .readerThemedNavigation()
                }.toolbar(nativeTabBar ? .automatic:.hidden,for:.tabBar)
                    .tabItem{Label(item.title,systemImage:item.systemIcon)}.tag(item)
            }
        }.environment(\.readerChrome,chrome)
    }
    @ViewBuilder private func destination(_ item:ReaderSection)->some View{
        switch item{
        case .shelf:LocalShelfView(repository:repository,records:sources,transport:searchTransport,cache:chapterCache)
        case .discover:ExploreView(records:$sources,transport:searchTransport,repository:repository,loginRegistry:loginRegistry)
        case .feeds:OriginalRSSHomeView(sources:$sources,repository:repository,transport:searchTransport,loginRegistry:loginRegistry)
        case .profile:profile
        }
    }
    private var profile:some View{
        List{
            Section{
                NavigationLink{SourceManagerView(kind:.book,records:$sources,repository:repository,loginRegistry:loginRegistry,transport:searchTransport)}label:{preference("书源管理","新建、导入、编辑或管理书源","ic_cfg_source")}
                NavigationLink{OriginalTXTTOCRuleView()}label:{preference("TXT 目录规则","配置 TXT 目录规则","ic_cfg_source")}
                NavigationLink{CleanupSettingsView(preferences:cleanupBinding,presentedAsSheet:false)}label:{preference("替换净化","配置替换净化规则","ic_cfg_replace")}
                NavigationLink{OriginalDictionaryRuleView()}label:{preference("字典规则","配置字典规则","ic_translate")}
                Menu{
                    Button("跟随系统"){appearance = .system}
                    Button("日间"){appearance = .light}
                    Button("夜间"){appearance = .dark}
                }label:{preference("主题模式","选择主题模式","ic_cfg_theme")}.buttonStyle(.plain)
                NavigationLink{LocalReaderServiceView(repository:repository)}label:{preference("Web 服务","用浏览器写源或看书","ic_cfg_web")}
            }
            Section("设置"){
                NavigationLink{BackupSettingsView(repository:repository){updated in sources=updated;generation=UUID();status="恢复成功"}}label:{preference("备份与恢复","WebDav 设置/导入旧版本数据","ic_cfg_backup")}
                NavigationLink{AppearanceSettingsView(appearance:$appearance,accent:$accent)}label:{preference("主题设置","与界面/颜色相关的一些设置","ic_cfg_theme")}
                NavigationLink{List{
                    Section("主界面"){
                        Toggle("显示发现",isOn:$showDiscovery)
                        Toggle("显示订阅",isOn:$showRss)
                        Picker("默认主页",selection:$defaultHome){ForEach(availableSections){item in Text(item.title).tag(item.rawValue)}}
                        Toggle("自动刷新书架",isOn:Binding(get:{UserDefaults.standard.bool(forKey:"reader.shelf.autoRefresh.enabled")},set:{UserDefaults.standard.set($0,forKey:"reader.shelf.autoRefresh.enabled")}))
                    }
                    NavigationLink("规则订阅"){RuleSubscriptionView(repository:repository){sources=$0}}
                    NavigationLink("定时任务"){RuleTaskCenterView(data:$taskData)}
                    NavigationLink("设置迁移"){ReaderSettingsTransferView()}
                    NavigationLink("批量书源检测"){SourceCheckView(records:sources,transport:searchTransport)}
                    NavigationLink("诊断日志"){DiagnosticsView()}
                    NavigationLink("离线规则调试"){RuleDebugView()}
                    NavigationLink("离线脚本调试"){ScriptDebugView()}
                    Toggle("暂停全部自动任务",isOn:$tasksPaused)
                }.listStyle(.insetGrouped).font(.system(size:17*chrome.fontScale)).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationTitle("其它设置").readerThemedNavigation()}label:{preference("其它设置","与功能相关的一些设置","ic_cfg_other")}
            }
            Section("其它"){
                NavigationLink{OriginalLibraryRecordsView(repository:repository,bookmarks:true)}label:{preference("书签","所有书签","ic_bookmark")}
                NavigationLink{OriginalLibraryRecordsView(repository:repository,bookmarks:false)}label:{preference("阅读记录","阅读时间记录","ic_history")}
                NavigationLink{StorageManagementView(repository:repository,chapterCache:chapterCache)}label:{preference("文件管理","管理私有文件夹的文件","ic_folder_outline")}
                NavigationLink{List{LabeledContent("阅读",value:versionLabel);NavigationLink("兼容范围"){CompatibilityView()}}.navigationTitle("关于").readerThemedNavigation()}label:{preference("关于","","ic_cfg_about")}
                Button{section = .shelf}label:{preference("退出","","ic_exit")}.buttonStyle(.plain).accessibilityHint("iOS 不允许程序主动退出；返回书架")
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationTitle("我的").navigationBarTitleDisplayMode(.inline)
        .readerThemedNavigation()
        .toolbar{ToolbarItem(placement:.topBarTrailing){NavigationLink{CompatibilityView()}label:{ReaderHeaderIcon(name:"questionmark.circle")}}}
    }
    private func preference(_ title:String,_ summary:String,_ icon:String)->some View{
        HStack(spacing:16){
            Image(icon).renderingMode(.template).resizable().scaledToFit().foregroundStyle(.secondary).frame(width:24,height:24)
            ReaderSettingsLabel(title:title,subtitle:summary)
            Spacer(minLength:0)
        }.frame(minHeight:50,alignment:.leading)
    }
    private var resourceSection:some View{
        Section("资源管理"){
            NavigationLink{
                SourceManagerView(kind:.book,records:$sources,repository:repository,loginRegistry:loginRegistry,transport:searchTransport)
            }label:{Label("书源管理",systemImage:"books.vertical")}
            NavigationLink{
                SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry)
            }label:{Label("订阅源管理",systemImage:"newspaper")}
            NavigationLink{RuleSubscriptionView(repository:repository){sources=$0}}label:{Label("规则订阅",systemImage:"arrow.triangle.2.circlepath")}
            NavigationLink{RuleTaskCenterView(data:$taskData)}label:{Label("定时任务",systemImage:"clock.arrow.circlepath")}
            Button("导入 JSON 文件",systemImage:"square.and.arrow.down"){importing=true}.disabled(busy)
        }
    }
    private var readingSection:some View{
        Section("阅读与外观"){
            NavigationLink{AppearanceSettingsView(appearance:$appearance,accent:$accent)}label:{Label("外观与阅读设置",systemImage:"paintbrush")}
        }
    }
    private var dataSection:some View{
        Section("数据与存储"){
            NavigationLink{
                BackupSettingsView(repository:repository){updated in
                    sources=updated;generation=UUID();status="恢复成功，请重新进入书架与订阅"
                }
            }label:{Label("备份与恢复",systemImage:"externaldrive")}
            NavigationLink{ReaderSettingsTransferView()}label:{Label("设置迁移",systemImage:"slider.horizontal.3")}
            NavigationLink{StorageManagementView(repository:repository,chapterCache:chapterCache)}label:{Label("存储空间",systemImage:"internaldrive")}
        }
    }
    private var toolsSection:some View{
        Section("工具与诊断"){
            NavigationLink{SourceCheckView(records:sources,transport:searchTransport)}label:{Label("批量书源检测",systemImage:"checklist")}
            NavigationLink{LocalReaderServiceView(repository:repository)}label:{Label("Web / MCP 服务",systemImage:"network")}
            Toggle("暂停全部自动任务",isOn:$tasksPaused)
            NavigationLink{DiagnosticsView()}label:{Label("诊断日志",systemImage:"list.bullet.rectangle")}
            NavigationLink{RuleDebugView()}label:{Label("离线规则调试",systemImage:"text.magnifyingglass")}
            NavigationLink{ScriptDebugView()}label:{Label("离线脚本调试",systemImage:"terminal")}
        }
    }
    private var versionLabel:String{
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.0.0"
        let channel=Bundle.main.object(forInfoDictionaryKey:"ReaderReleaseChannel") as? String ?? "rc.3"
        return version+"-"+channel
    }
    private func load()async{
        busy=true;defer{busy=false}
        ReaderFontLibrary.shared.restore()
        do{sources=try await repository.load();await DiagnosticsJournal.shared.record(.startupOK)}
        catch{status="读取数据库失败";await DiagnosticsJournal.shared.record(.startupFailed)}
    }
    private func runForegroundTasks()async{
        guard scenePhase == .active else{return}
        while !Task.isCancelled{
            if !busy,!tasksPaused,await RuleTaskRunner.shared.runDue(){
                if let current=try? await repository.load(){sources=current}
            }
            do{try await Task.sleep(nanoseconds:30_000_000_000)}catch{return}
        }
    }
    private func sourceImportCompleted(_ result:ManagedImportResult){
        sources=result.records
        status="新增 \(result.inserted) 条，更新 \(result.replaced) 条，跳过 \(result.skipped) 条，文件内重复 \(result.duplicates) 条；当前共有 \(result.records.filter{$0.kind == .book}.count) 条书源、\(result.records.filter{$0.kind == .rss}.count) 条订阅源。未验证在线可用性。"
        Task{await DiagnosticsJournal.shared.record(.sourceImportOK)}
    }
}

// Keep the original four navigation items and their independent stacks.
private struct ReaderBottomBarSurface:ViewModifier{
    let floating:Bool
    let tint:Color
    let transparent:Bool
    @ViewBuilder func body(content:Content)->some View{
        if floating{
            content.padding(4).readerGlass(radius:32,tint:tint)
                .padding(.horizontal,16).padding(.bottom,4)
        }else{
            content.background{
                if transparent{Color.clear}
                else{tint.ignoresSafeArea(edges:.bottom)}
            }
        }
    }
}
