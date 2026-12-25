// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SigmaCore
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
    var body:some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if let raw=ProcessInfo.processInfo.environment["READER_UI_TEST_LIBRARY"],
               let id=UUID(uuidString:raw),let defaults=UserDefaults(suiteName:"ReaderUITests."+id.uuidString) {
                RootView().defaultAppStorage(defaults)
            } else {
                RootView()
            }
            #else
            RootView()
            #endif
        }.backgroundTask(.appRefresh(RuleTaskRunner.identifier)){await RuleTaskRunner.shared.background()}
    }
}
private enum ReaderSection:String,CaseIterable,Identifiable{
    case shelf,discover,statistics,search,profile
    var id:String{rawValue}
    var title:String{switch self{case .shelf:return "书架";case .discover:return "发现";case .statistics:return "统计";case .search:return "搜索";case .profile:return "设置"}}
    var systemIcon:String{switch self{case .shelf:return "books.vertical";case .discover:return "safari";case .statistics:return "chart.bar";case .search:return "magnifyingglass";case .profile:return "gearshape"}}
}
@MainActor struct RootView:View{
    @State private var sources:[SourceDocument]=[]
    @State private var generation=UUID()
    @State private var section:ReaderSection = .shelf
    @State private var sidebar:ReaderSection? = .shelf
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("reader.ui.language") private var language="zh-Hans"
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
    @AppStorage("reader.discoveryHub.mode") private var discoveryMode="discover"
    @State private var resumingBook:LibraryRecord?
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
        var grants=SourceAuthorizationStore.keychain()
        #if DEBUG && targetEnvironment(simulator)
        if let input = ProcessInfo.processInfo.environment["READER_UI_TEST_LIBRARY"],
           let id = UUID(uuidString:input) {
            _repository = State(initialValue:ReaderSimulatorLibrary.make(id))
            if ProcessInfo.processInfo.environment["READER_UI_TEST_BATCH"] == "quota" {
                grants=SourceAuthorizationStore(maxRequests:1)
            }
        }
        #endif
        let registry=LoginRegistry(vault:KeychainCookieVault(),authorizationStore:grants)
        _loginRegistry=State(initialValue:registry)
        _searchTransport=State(initialValue:AnonymousSearchTransport(loginRegistry:registry,authorizationStore:grants))
    }
    var body:some View{
        navigation
            .id(generation)
            .environment(\.readerChrome,chrome)
            .environment(\.locale,Locale(identifier:language))
            .tint(accentColor)
            .preferredColorScheme(appearance == .system ? nil:(appearance == .dark ? .dark:.light))
            .task{if !started{started=true;if defaultHome=="feeds"{defaultHome="discover";discoveryMode="subscriptions"};section=ReaderSection(rawValue:defaultHome).flatMap{availableSections.contains($0) ? $0:nil} ?? .shelf};await load();RuleTaskRunner.shared.schedule()}
            .task(id:scenePhase){await runForegroundTasks()}
            .sourceLocalImporter(isPresented:$importing,externalFile:$openedSourceFile,repository:repository,preferredKind:nil,onSave:sourceImportCompleted)
            .alert("阅读",isPresented:Binding(get:{status != nil},set:{if !$0{status=nil}})){
                Button("确定"){status=nil}
            }message:{Text(status ?? "")}
            .onOpenURL{url in
                if let route=ReaderRoute(url:url){
                    if route == .feeds{discoveryMode="subscriptions"}
                    let target=ReaderSection(rawValue:route == .feeds ? "discover":route.rawValue) ?? .shelf
                    section=availableSections.contains(target) ? target:.shelf
                }
                else if url.isFileURL,["json","txt"].contains(url.pathExtension.lowercased()){
                    openedSourceFile=SourceImportFile(url:url)
                }
            }
            .onChange(of:shelfIntent){_,value in if !value.isEmpty{section = .shelf;shelfIntent=""}}
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("ReaderSourcesChanged"))){_ in Task{@MainActor in if let updated=try? await repository.load(){sources=updated}}}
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
            .fullScreenCover(item:$resumingBook){book in
                NavigationStack{OriginalShelfReader(book:book,repository:repository,records:sources,transport:searchTransport,cache:chapterCache,presentedAsCover:true)}
            }
    }
    private func normalizeHome(){
        if !availableSections.contains(section){section = .shelf}
        if !availableSections.contains(where:{$0.rawValue==defaultHome}){defaultHome=ReaderSection.shelf.rawValue}
    }
    private var darkTheme:Bool{appearance == .dark || (appearance == .system && systemScheme == .dark)}
    private var availableSections:[ReaderSection]{ReaderSection.allCases.filter{$0 != .discover || showDiscovery || showRss}}
    private var accentColor:Color{
        if originalColors,let color=ReadingPreferences.rgb(darkTheme ? nightAccent:dayAccent){return Color(cgColor:color)}
        switch accent{case .blue:return .blue;case .teal:return .teal;case .purple:return .purple;case .rose:return .pink;case .neutral:return .primary}
    }
    private var chrome:ReaderChrome{
        let bg=originalColors ? Color(cgColor:ReadingPreferences.rgb(darkTheme ? nightBackground:dayBackground) ?? CGColor(gray:1,alpha:1)):Color(uiColor:.systemGroupedBackground)
        let ink=originalColors ? ReaderChrome.symbolColor(darkTheme ? nightPrimary:dayPrimary,over:darkTheme ? nightBackground:dayBackground):Color.primary
        return ReaderChrome(background:bg,header:bg,headerInk:.primary,accent:accentColor,fontScale:min(1.3,max(0.85,uiFontScale)),shadow:min(24,max(0,navShadow)),image:originalColors ? (darkTheme ? nightImage:dayImage):Data(),imageBlur:originalColors ? Double(min(100,max(0,darkTheme ? nightBlur:dayBlur))):0,defaultCover:defaultCover,darkHeader:darkTheme,liquidGlass:true,symbolInk:ink)
    }
    private var navigation:some View{
        // Each tab owns its native navigation bar and navigation history.
        // A NavigationStack outside TabView loses child toolbar/search preferences.
        TabView(selection:$section){
            ForEach(availableSections){item in
                NavigationStack{
                    destination(item)
                        .environment(\.horizontalSizeClass,width)
                }
                .tabItem{Label(LocalizedStringKey(item.title),systemImage:item.systemIcon)}.tag(item)
            }
        }
        // Regular-width TabView moves these controls into the navigation bar
        // on iPad. Keep just the tab container compact. Restore the scene's
        // actual size class inside every destination for lists and popovers.
        .environment(\.horizontalSizeClass,.compact)
        .environment(\.readerChrome,chrome)
    }
    @ViewBuilder private func destination(_ item:ReaderSection)->some View{
        switch item{
        case .shelf:LocalShelfView(repository:repository,records:sources,transport:searchTransport,cache:chapterCache,
                                  importSourceFile:{importing=true},openHistoryBook:{resumingBook=$0})
        case .discover:DiscoverSubscriptionHub(records:$sources,transport:searchTransport,repository:repository,loginRegistry:loginRegistry,showDiscovery:showDiscovery,showSubscriptions:showRss)
        case .statistics:ReadingStatisticsView(repository:repository,openBook:{resumingBook=$0})
        case .search:BookSearchView(records:sources,repository:repository,transport:searchTransport,rootNavigation:true)
        case .profile:profile
        }
    }
    private var profile:some View{
        List{
            Section{
                NavigationLink{SourceManagerView(kind:.book,records:$sources,repository:repository,loginRegistry:loginRegistry,transport:searchTransport)}label:{preference("书源管理","新建、导入、编辑或管理书源","ic_cfg_source")}
                NavigationLink{OriginalTXTTOCRuleView()}label:{preference("TXT 目录规则","配置 TXT 目录规则","ic_cfg_source")}
                NavigationLink{CleanupSettingsView(preferences:cleanupBinding,presentedAsSheet:false)}label:{preference("正文净化","替换规则与内容整理","ic_cfg_replace")}
                NavigationLink{OriginalDictionaryRuleView()}label:{preference("字典规则","配置字典规则","ic_translate")}
                NavigationLink{HTTPSpeechView(text:"",start:0,onPosition:{_ in},managementOnly:true)}label:{preference("TTS 管理","管理在线朗读引擎","ic_speech")}
                NavigationLink{LocalReaderServiceView(repository:repository)}label:{preference("Web 服务","查看已授权的书籍与规则","ic_cfg_web")}
            }
            Section("设置"){
                NavigationLink{BackupSettingsView(repository:repository){updated in sources=updated;generation=UUID();status="恢复成功"}}label:{preference("备份与恢复","WebDav 设置/导入旧版本数据","ic_cfg_backup")}
                NavigationLink{AppearanceSettingsView(appearance:$appearance,accent:$accent)}label:{preference("主题设置","与界面/颜色相关的一些设置","ic_cfg_theme")}
                NavigationLink{List{
                    Section{Picker("语言",selection:$language){Text("简体中文").tag("zh-Hans");Text("繁體中文").tag("zh-Hant");Text("English").tag("en")}}
                    Section("主界面"){
                        Toggle("显示发现",isOn:$showDiscovery)
                        Toggle("显示订阅",isOn:$showRss)
                        Picker("默认主页",selection:$defaultHome){ForEach(availableSections){item in Text(LocalizedStringKey(item.title)).tag(item.rawValue)}}
                        Toggle("自动刷新书架",isOn:Binding(get:{UserDefaults.standard.bool(forKey:"reader.shelf.autoRefresh.enabled")},set:{UserDefaults.standard.set($0,forKey:"reader.shelf.autoRefresh.enabled")}))
                    }
                    NavigationLink("规则订阅"){RuleSubscriptionView(repository:repository){sources=$0}}
                    NavigationLink("定时任务"){RuleTaskCenterView(data:$taskData)}
                    NavigationLink("设置迁移"){ReaderSettingsTransferView()}
                    NavigationLink("批量书源检测"){SourceCheckView(records:sources,transport:searchTransport)}
                    Toggle("暂停全部自动任务",isOn:$tasksPaused)
                }.listStyle(.insetGrouped).font(.system(size:17*chrome.fontScale)).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationTitle("其它设置").readerThemedNavigation()}label:{preference("其它设置","与功能相关的一些设置","ic_cfg_other")}
            }
            Section("其它"){
                NavigationLink{OriginalLibraryRecordsView(repository:repository,bookmarks:true)}label:{preference("书签","所有书签","ic_bookmark")}
                NavigationLink{OriginalLibraryRecordsView(repository:repository,bookmarks:false,openBook:{resumingBook=$0})}label:{preference("阅读记录","阅读时间记录","ic_history")}
                NavigationLink{StorageManagementView(repository:repository,chapterCache:chapterCache,openBook:{resumingBook=$0})}label:{preference("文件管理","导入文件、离线下载与缓存","ic_folder_outline")}
                NavigationLink{about}label:{preference("关于","","ic_cfg_about")}
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
        .readerThemedNavigation(root:true)
    }
    private var about:some View{
        List{
            Section{
                Label("阅读",systemImage:"books.vertical.fill").font(.title2.weight(.semibold)).padding(.vertical,8)
                LabeledContent("版本与构建",value:versionLabel)
                LabeledContent("平台",value:"iPhone · iPad")
            }
            Section("项目"){
                Link(destination:URL(string:"https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0")!){Label("开源项目",systemImage:"chevron.left.forwardslash.chevron.right")}
                Link(destination:URL(string:"https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/issues")!){Label("反馈问题",systemImage:"bubble.left.and.bubble.right")}
                Link(destination:URL(string:"https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/blob/legado-E-iOS/LICENSE")!){Label("开源许可",systemImage:"doc.text")}
                NavigationLink{DiagnosticsView().readerThemedNavigation()}label:{Label("诊断与日志",systemImage:"stethoscope")}
            }
        }.navigationTitle("关于").readerThemedNavigation()
    }
    private func preference(_ title:String,_ summary:String,_ icon:String)->some View{
        HStack(spacing:16){
            Image(systemName:profileSymbol(icon)).font(.title3).foregroundStyle(chrome.accent).frame(width:24)
            ReaderSettingsLabel(title:title,subtitle:summary)
            Spacer(minLength:0)
        }.frame(minHeight:50,alignment:.leading)
    }
    private func profileSymbol(_ icon:String)->String{
        switch icon{
        case "ic_cfg_source":return "books.vertical"
        case "ic_cfg_replace":return "text.badge.checkmark"
        case "ic_translate":return "character.book.closed"
        case "ic_cfg_theme":return "paintpalette"
        case "ic_speech":return "waveform"
        case "ic_cfg_web":return "globe"
        case "ic_cfg_backup":return "externaldrive"
        case "ic_cfg_other":return "gearshape"
        case "ic_bookmark":return "bookmark"
        case "ic_history":return "clock"
        case "ic_folder_outline":return "folder"
        case "ic_cfg_about":return "info.circle"
        default:return "arrow.backward"
        }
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
        let build=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—"
        return version+"-"+channel+" · "+build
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

