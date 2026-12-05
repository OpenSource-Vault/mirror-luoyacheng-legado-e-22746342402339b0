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
import DiagnosticsCore

@main
struct ReaderApp:App{
    var body:some Scene{WindowGroup{RootView()}}
}
private enum ReaderSection:String,CaseIterable,Identifiable{
    case shelf,discover,feeds,profile
    var id:String{rawValue}
    var title:String{switch self{case .shelf:return "书架";case .discover:return "发现";case .feeds:return "订阅";case .profile:return "我的"}}
    var icon:String{switch self{case .shelf:return "books.vertical";case .discover:return "safari";case .feeds:return "newspaper";case .profile:return "person.crop.circle"}}
}
@MainActor struct RootView:View{
    @State private var sources:[SourceDocument]=[]
    @State private var generation=UUID()
    @State private var section:ReaderSection = .shelf
    @State private var sidebar:ReaderSection? = .shelf
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("reader.ruleTasks.v1") private var taskData=Data()
    @AppStorage("reader.ruleTasks.paused.v1") private var tasksPaused=false
    @AppStorage("reader.openShelfIntent.v1") private var shelfIntent=""
    @AppStorage("reader.rulesub.catalog.v1") private var ruleCatalogData=Data()
    @AppStorage("reader.appearance.v1") private var appearance:AppAppearance = .system
    @AppStorage("reader.accent.v1") private var accent:AppAccent = .blue
    @State private var searchTransport:AnonymousSearchTransport
    @State private var chapterCache=ChapterCache(folder:URL.cachesDirectory.appendingPathComponent("Reader/ChapterCache-v1"))
    @State private var importing=false
    @State private var status:String?
    @State private var busy=false
    @State private var loginRegistry:LoginRegistry
    @State private var repository=SourceRepository(store:SQLiteSourceStore(file:URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.sqlite"),legacyFile:URL.applicationSupportDirectory.appendingPathComponent("Reader/sources.json")))
    init(){
        let registry=LoginRegistry(vault:KeychainCookieVault())
        _loginRegistry=State(initialValue:registry)
        _searchTransport=State(initialValue:AnonymousSearchTransport(loginRegistry:registry))
    }
    var body:some View{
        navigation
            .id(generation)
            .tint(accentColor)
            .preferredColorScheme(appearance == .system ? nil:(appearance == .dark ? .dark:.light))
            .task{await load()}
            .task(id:scenePhase){await runForegroundTasks()}
            .fileImporter(isPresented:$importing,allowedContentTypes:[.json]){result in
                Task{@MainActor in await importSource(result)}
            }
            .alert("阅读",isPresented:Binding(get:{status != nil},set:{if !$0{status=nil}})){
                Button("确定"){status=nil}
            }message:{Text(status ?? "")}
            .onOpenURL{url in if let route=ReaderRoute(url:url),let target=ReaderSection(rawValue:route.rawValue){section=target}}
            .onChange(of:shelfIntent){_,value in if !value.isEmpty{section = .shelf;shelfIntent=""}}
            .onChange(of:scenePhase){_,value in if value == .active,!shelfIntent.isEmpty{section = .shelf;shelfIntent=""}}
            .onChange(of:section){_,value in sidebar=value}
            .onChange(of:sidebar){_,value in if let value{section=value}}
    }
    private var accentColor:Color{
        switch accent{case .blue:return .blue;case .teal:return .teal;case .purple:return .purple;case .rose:return .pink;case .neutral:return .primary}
    }
    @ViewBuilder private var navigation:some View{
        if width == .regular{
            NavigationSplitView{
                List(ReaderSection.allCases,selection:$sidebar){item in
                    Label(item.title,systemImage:item.icon).tag(item)
                }.navigationTitle("阅读").navigationSplitViewColumnWidth(min:200,ideal:240,max:300)
            }detail:{
                NavigationStack{destination(section)}.id(section)
            }.navigationSplitViewStyle(.balanced)
        }else{
            TabView(selection:$section){
                ForEach(ReaderSection.allCases){item in
                    NavigationStack{destination(item)}
                        .tabItem{Label(item.title,systemImage:item.icon)}.tag(item)
                }
            }
        }
    }
    @ViewBuilder private func destination(_ item:ReaderSection)->some View{
        switch item{
        case .shelf:LocalShelfView(repository:repository,records:sources,transport:searchTransport,cache:chapterCache)
        case .discover:ExploreView(records:sources,transport:searchTransport,repository:repository)
        case .feeds:FeedReaderView(sources:$sources,repository:repository,transport:searchTransport,loginRegistry:loginRegistry)
        case .profile:profile
        }
    }
    private var profile:some View{
        List{
            Section{
                HStack(spacing:16){
                    ReaderMetric(title:"书源",value:sources.filter{$0.kind == .book}.count,icon:"books.vertical")
                    ReaderMetric(title:"订阅源",value:sources.filter{$0.kind == .rss}.count,icon:"newspaper")
                    ReaderMetric(title:"已启用来源",value:sources.filter{$0.enabled}.count,icon:"checkmark.circle")
                }.padding(.vertical,6)
            }
            resourceSection
            readingSection
            dataSection
            toolsSection
            Section("关于"){
                LabeledContent("阅读",value:versionLabel)
                NavigationLink{CompatibilityView()}label:{Label("兼容范围与使用提示",systemImage:"info.circle")}
            }
        }.listStyle(.insetGrouped).navigationTitle("我的")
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
        let channel=Bundle.main.object(forInfoDictionaryKey:"ReaderReleaseChannel") as? String ?? "rc.1"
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
            if !busy,!tasksPaused,let tasks=try? RuleTaskSchedule.decode(taskData){
                for candidate in RuleTaskSchedule.due(tasks,at:Date()){
                    if Task.isCancelled || scenePhase != .active || tasksPaused{break}
                    await runRuleTask(candidate.id)
                }
            }
            do{try await Task.sleep(nanoseconds:30_000_000_000)}catch{return}
        }
    }
    private func runRuleTask(_ id:UUID)async{
        guard var tasks=try? RuleTaskSchedule.decode(taskData),
              let claimed=RuleTaskSchedule.claim(id,in:&tasks,at:Date()),
              let encoded=try? RuleTaskSchedule.encode(tasks) else{return}
        taskData=encoded
        var result="执行失败",success=false
        do{
            let catalog=try RuleSubscriptionCatalog.decode(ruleCatalogData)
            guard catalog.contains(where:{$0.id==claimed.subscriptionID && $0.url==claimed.url && $0.type==claimed.type}),
                  let url=URL(string:claimed.url),let origin=HTTPSOrigin(url) else{throw SourceEditError.invalid}
            try Task.checkCancellation()
            let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:8*1024*1024,loginOrigin:origin)
            let response=try await client.perform(SourceRequest(url:url))
            guard origin.allows(response.url) else{throw NetworkError.invalidURL}
            let docs=try SourceCodec.decode(response.data)
            guard !docs.isEmpty,docs.count<=10000,docs.allSatisfy({$0.kind == (claimed.type==0 ? .book:.rss)}) else{throw SourceEditError.invalid}
            try Task.checkCancellation()
            guard !tasksPaused,let current=try RuleTaskSchedule.decode(taskData).first(where:{$0.id==id}),
                  current.enabled,current.lastAttempt==claimed.lastAttempt,
                  (try RuleSubscriptionCatalog.decode(ruleCatalogData)).contains(where:{$0.id==claimed.subscriptionID && $0.url==claimed.url && $0.type==claimed.type}) else{throw CancellationError()}
            let imported=try await repository.importPreview(docs,mode:.keepExisting)
            sources=try await repository.load()
            result="新增 \(imported.inserted) 条，跳过 \(imported.skipped) 条";success=true
        }catch is CancellationError{result="已取消或停用"}catch{result="失败：订阅已删除、格式或网络不支持"}
        if var current=try? RuleTaskSchedule.decode(taskData),RuleTaskSchedule.finish(claimed,in:&current,at:Date(),result:result,success:success),
           let data=try? RuleTaskSchedule.encode(current){taskData=data}
    }
    private func importSource(_ result:Result<URL,Error>)async{
        guard !busy else{return}
        busy=true;defer{busy=false}
        do{
            let outcome=try await repository.importManagedFile(result.get(),mode:.keepExisting)
            sources=outcome.records;status="新增 \(outcome.inserted) 条，跳过 \(outcome.skipped) 条，文件内重复 \(outcome.duplicates) 条。未验证可用性。"
            await DiagnosticsJournal.shared.record(.sourceImportOK)
        }catch{status="导入失败，请检查 JSON 格式";await DiagnosticsJournal.shared.record(.sourceImportFailed)}
    }
}
