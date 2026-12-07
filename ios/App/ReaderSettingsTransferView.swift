// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import TypographyCore
import SourceCore
import ContentCore
import DiagnosticsCore
import AudioCore

private struct ReaderSettingsFile:FileDocument{
    static var readableContentTypes:[UTType]{[.json]}
    var data:Data
    init(_ data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let data=configuration.file.regularFileContents,data.count<=2*1024*1024 else{throw SourceEditError.invalid}
        self.data=data
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
private struct ReaderSettingsArchive:Codable,Equatable{
    let version:Int
    let reading:ReadingPreferences
    let cleanup:CleanupPreferences
    let appearance:String
    let accent:String
    let subscriptions:[RuleSubscriptionRecord]
    let tasks:[ScheduledRuleTask]
    let speechPresets:[HTTPSpeechPreset]?
    func checked()throws->Self{
        guard version==1,reading==reading.validated,cleanup.rules.count<=64,cleanup.rules.allSatisfy(\.valid),
              AppAppearance(rawValue:appearance) != nil,AppAccent(rawValue:accent) != nil else{throw SourceEditError.invalid}
        _=try RuleSubscriptionCatalog.encode(subscriptions)
        _=try RuleTaskSchedule.encode(tasks)
        _=try HTTPSpeechPresets.encode(speechPresets ?? [])
        guard tasks.allSatisfy({task in subscriptions.contains{$0.id==task.subscriptionID && $0.url==task.url && $0.type==task.type}}) else{throw SourceEditError.invalid}
        return self
    }
}
@MainActor struct ReaderSettingsTransferView:View{
    @AppStorage("reader.preferences.v1") private var reading=Data()
    @AppStorage("reader.cleanup.v1") private var cleanup=Data()
    @AppStorage("reader.appearance.v1") private var appearance:AppAppearance = .system
    @AppStorage("reader.accent.v1") private var accent:AppAccent = .blue
    @AppStorage("reader.rulesub.catalog.v1") private var subscriptions=Data()
    @AppStorage("reader.ruleTasks.v1") private var tasks=Data()
    @AppStorage("reader.ruleTasks.paused.v1") private var paused=false
    @AppStorage("reader.ruleTasks.background.v1") private var background=false
    @AppStorage("reader.cleanup.rollback.v1") private var rollback=Data()
    @AppStorage("reader.tts.presets.v1") private var speechData=Data()
    @State private var document:ReaderSettingsFile?
    @State private var pending:ReaderSettingsArchive?
    @State private var expected:ReaderSettingsArchive?
    @State private var exporting=false
    @State private var importing=false
    @State private var confirm=false
    @State private var message=""
    var body:some View{
        Form{
            Section("设置迁移"){
                Text("独立 JSON 文件包含主题、排版、手势、替换规则、订阅地址及任务配置。可能含私密订阅地址，请妥善保管。不会导出 Keychain、密码或正文。恢复后所有自动任务关闭，须重新启用。").font(.caption)
                Button("导出设置"){export()}
                Button("选择设置文件"){importing=true}
            }
            if let pending{
                Section("恢复预览"){
                    LabeledContent("替换规则",value:String(pending.cleanup.rules.count))
                    LabeledContent("订阅",value:String(pending.subscriptions.count))
                    LabeledContent("任务",value:String(pending.tasks.count))
                    LabeledContent("朗读引擎",value:String(pending.speechPresets?.count ?? 0))
                    Button("替换当前设置",role:.destructive){confirm=true}
                    Button("取消"){self.pending=nil;expected=nil}
                }
            }
            if !message.isEmpty{Text(message).font(.caption)}
        }.navigationTitle("设置迁移").readerThemedNavigation()
        .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"阅读-设置.json"){_ in document=nil}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]){result in
            do{
                let url=try result.get(),scoped=url.startAccessingSecurityScopedResource()
                defer{if scoped{url.stopAccessingSecurityScopedResource()}}
                let file=try FileHandle(forReadingFrom:url);defer{try? file.close()}
                let bytes=try file.read(upToCount:2*1024*1024+1) ?? Data()
                guard bytes.count<=2*1024*1024 else{throw SourceEditError.invalid}
                pending=try JSONDecoder().decode(ReaderSettingsArchive.self,from:bytes).checked()
                expected=try snapshot();message="已校验，确认后替换"
            }catch{pending=nil;expected=nil;message="文件不兼容或损坏"}
        }
        .confirmationDialog("确认替换当前设置？",isPresented:$confirm){Button("恢复",role:.destructive){restore()}}
    }
    private func snapshot()throws->ReaderSettingsArchive{
        let settings=reading.isEmpty ? ReadingPreferences():try JSONDecoder().decode(ReadingPreferences.self,from:reading)
        let rules=cleanup.isEmpty ? CleanupPreferences():try JSONDecoder().decode(CleanupPreferences.self,from:cleanup)
        return try ReaderSettingsArchive(version:1,reading:settings.validated,cleanup:rules,appearance:appearance.rawValue,accent:accent.rawValue,subscriptions:RuleSubscriptionCatalog.decode(subscriptions),tasks:RuleTaskSchedule.decode(tasks),speechPresets:HTTPSpeechPresets.decode(speechData)).checked()
    }
    private func export(){
        do{let bytes=try JSONEncoder().encode(snapshot());guard bytes.count<=2*1024*1024 else{throw SourceEditError.invalid};document=ReaderSettingsFile(bytes);exporting=true}
        catch{message="当前设置无法导出"}
    }
    private func restore(){
        guard let pending,let expected,(try? snapshot())==expected else{message="本地设置已变化，请重新预览";return}
        do{
            let r=try JSONEncoder().encode(pending.reading),c=try JSONEncoder().encode(pending.cleanup)
            let s=try RuleSubscriptionCatalog.encode(pending.subscriptions)
            let speech=try pending.speechPresets.map{try HTTPSpeechPresets.encode($0)}
            let t=try RuleTaskSchedule.encode(pending.tasks.map{task in var copy=task;copy.enabled=false;copy.lastAttempt=nil;copy.lastSuccess=nil;copy.result=nil;return copy})
            guard let a=AppAppearance(rawValue:pending.appearance),let color=AppAccent(rawValue:pending.accent) else{throw SourceEditError.invalid}
            paused=true;background=false;reading=r;cleanup=c;rollback=Data();subscriptions=s;tasks=t;appearance=a;accent=color
            if let speech{speechData=speech}
            self.pending=nil;self.expected=nil;message="设置已恢复；自动任务保持关闭"
        }catch{message="设置恢复失败"}
    }
}
