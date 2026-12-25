// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import AudioCore
import NetworkCore

@MainActor struct HTTPSpeechView:View{
    let text:String
    let start:Int
    let onPosition:(Int)->Void
    var onListeningSeconds:((Int)->Void)?=nil
    var managementOnly=false
    @State private var marked=Set<UUID>()
    @State private var exportFile=SourceJSONFile()
    @State private var confirmExport=false
    @State private var exporting=false
    @State private var priorID:UUID?
    @AppStorage("reader.tts.presets.v1") private var presetData=Data()
    @State private var presetName=""
    @State private var selectedID:UUID?
    @State private var endpoint=""
    @State private var method:HTTPSpeechMethod = .get
    @State private var textField="text"
    @State private var speed=50
    @State private var sendSpeed=false
    @State private var confirmation=false
    @State private var editing=false
    @State private var configurationError:String?
    @State private var work:Task<Void,Never>?
    @State private var player:AVAudioPlayer?
    @State private var nextOffset:Int?
    @State private var status=""
    @Environment(\.dismiss) private var dismiss
    private var presets:[HTTPSpeechPreset]{(try? HTTPSpeechPresets.decode(presetData)) ?? []}
    private var selection:Set<UUID>{managementOnly ? marked:Set([selectedID].compactMap{$0})}
    var body:some View{
        if managementOnly{contents}
        else{NavigationStack{contents}.onDisappear{work?.cancel();player?.pause()}}
    }
    private var contents:some View{
            Form{
                Section("朗读引擎"){
                    if let presets=try? HTTPSpeechPresets.decode(presetData){
                        if presets.isEmpty{Text("添加你的在线朗读引擎").foregroundStyle(.secondary)}
                        ForEach(presets){preset in
                            HStack(spacing:12){
                                Button{
                                    if managementOnly{
                                        if !marked.insert(preset.id).inserted{marked.remove(preset.id)}
                                    }else{select(preset)}
                                }label:{ReaderChoiceRow(title:preset.name,symbol:"waveform",selected:selection.contains(preset.id))}.buttonStyle(.plain)
                                ReaderDeleteButton(message:"删除“\(preset.name)”？"){remove([preset.id])}
                                    .accessibilityIdentifier("speech.deletePreset")
                            }
                        }
                    }else{Text("引擎配置无法读取，原数据已保留").foregroundStyle(.secondary)}
                    Button{edit(nil)}label:{ReaderActionRow(title:"添加引擎",symbol:"plus")}
                }.disabled(work != nil)
                if managementOnly{
                    if !status.isEmpty{Text(status).foregroundStyle(.secondary)}
                    if !marked.isEmpty{
                        Section("已选择 "+String(marked.count)+" 个引擎"){
                            ReaderDeleteButton(message:"删除所选 \(marked.count) 个引擎？",showTitle:true,fillsRow:true){[ids=marked] in remove(ids)}
                                .accessibilityIdentifier("speech.deleteSelection")
                        }
                    }
                }else{Section("朗读"){
                    LabeledContent("当前引擎",value:presetName.isEmpty ? "未选择":presetName)
                    if work != nil{Button("停止朗读",systemImage:"stop.circle",role:.cancel){work?.cancel();player?.pause()}}
                    else{Button("朗读下一批",systemImage:"play.circle"){confirmation=true}.disabled(endpoint.isEmpty || (nextOffset ?? start)>=text.utf16.count)}
                    if !status.isEmpty{Text(status).font(.subheadline).foregroundStyle(.secondary)}
                }}
                Section{
                    NavigationLink{helpPage}label:{ReaderActionRow(title:"在线朗读帮助",symbol:"questionmark.circle")}
                }
            }.navigationTitle(managementOnly ? "TTS 管理":"在线朗读").readerThemedNavigation()
                .toolbar{
                    if !managementOnly{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
                    ToolbarItem(placement:.topBarTrailing){
                        ReaderAnchoredMenu(title:"引擎管理",symbol:"ellipsis"){
                            if managementOnly{
                                ReaderMenuButton(title:marked.count==presets.count ? "取消全选":"全选",symbol:"checkmark.circle"){
                                    marked=marked.count==presets.count ? []:Set(presets.map(\.id))
                                }.disabled(presets.isEmpty)
                            }
                            ReaderMenuButton(title:"编辑选中引擎",symbol:"square.and.pencil"){
                                if let item=presets.first(where:{selection.contains($0.id)}){edit(item)}
                            }.disabled(selection.count != 1)
                            ReaderMenuButton(title:"导出选中",symbol:"square.and.arrow.up"){prepareExport()}.disabled(selection.isEmpty)
                            ReaderMenuButton(title:"添加引擎",symbol:"plus"){edit(nil)}
                        }.disabled(work != nil)
                    }
                }
                .navigationDestination(isPresented:$editing){engineSettings}
                .confirmationDialog("将正文发送至自定义朗读服务？",isPresented:$confirmation,titleVisibility:.visible){Button("确认发送并朗读"){load()}}message:{Text("本次最多 12 个片段，仅发送至你配置的 HTTPS 引擎。")}
                .onChange(of:editing){_,open in
                    guard !open else{return}
                    if let original=presets.first(where:{$0.id==priorID}){select(original)}else{newPreset()}
                }
                .alert("导出选中的引擎配置？",isPresented:$confirmExport){
                    Button("取消",role:.cancel){exportFile=SourceJSONFile()}
                    Button("导出"){exporting=true}
                }message:{Text("JSON 含完整服务地址，可能含私人参数。请仅保存到可信位置。")}
                .fileExporter(isPresented:$exporting,document:exportFile,contentType:.json,defaultFilename:"reader-tts.json"){result in
                    if case .failure = result{status="导出失败，请重新选择保存位置。"}
                    exportFile=SourceJSONFile()
                }
    }
    private func edit(_ preset:HTTPSpeechPreset?){
        priorID=selectedID
        if let preset{select(preset)}else{newPreset()}
        configurationError=nil;editing=true
    }
    private func prepareExport(){
        do{
            exportFile=SourceJSONFile(data:try HTTPSpeechPresets.export(presetData,ids:selection))
            confirmExport=true
        }catch{status="选中的引擎已变更，请重新选择。"}
    }
    private var engineSettings:some View{
        Form{
            Section("引擎"){
                TextField("引擎名称",text:$presetName)
                TextField("HTTPS 引擎地址",text:$endpoint).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Section("请求方式"){
                ForEach(HTTPSpeechMethod.allCases,id:\.self){value in
                    Button{method=value}label:{ReaderChoiceRow(title:value == .get ? "GET":value == .form ? "POST 表单":"POST JSON",symbol:"arrow.up.arrow.down",selected:method==value)}.buttonStyle(.plain)
                }
            }
            if method != .get{Section("参数"){
                TextField("正文参数名",text:$textField).autocorrectionDisabled().textInputAutocapitalization(.never)
                Toggle("发送速度参数",isOn:$sendSpeed)
                if sendSpeed{Stepper("速度：\(speed)",value:$speed,in:1...100)}
            }}
            Section{NavigationLink{helpPage}label:{ReaderActionRow(title:"配置帮助",symbol:"questionmark.circle")}}
        }.navigationTitle(selectedID==nil ? "添加引擎":"编辑引擎").readerThemedNavigation()
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("保存"){if savePreset(){editing=false}}}}
            .alert("引擎配置",isPresented:Binding(get:{configurationError != nil},set:{if !$0{configurationError=nil}})){Button("确定"){configurationError=nil}}message:{Text(configurationError ?? "")}
    }
    private var helpPage:some View{
        List{
            Section("引擎地址"){
                Text("GET 地址中的正文参数使用 {{text}}，例如 https://example.com/tts?q={{text}}。POST 引擎需填写正文参数名。")
                Text("配置保存在本机；不要在地址中保存密码或访问令牌。")
            }
            Section("发送的内容"){
                Text("在线朗读会把正文片段发送到你选择的引擎，服务可能保留请求。开始朗读前会展示确认。")
                Text("每批最多 12 个片段，每段最多 400 个 UTF-16 单位；停止时保留最近的朗读位置。")
            }
        }.navigationTitle("在线朗读帮助").readerThemedNavigation()
    }
    private func select(_ preset:HTTPSpeechPreset){
        selectedID=preset.id;presetName=preset.name;endpoint=preset.endpoint;method=preset.method;textField=preset.textField;sendSpeed=preset.speed != nil;speed=preset.speed ?? 50
    }
    private func newPreset(){selectedID=nil;presetName="";endpoint="";method = .get;textField="text";sendSpeed=false}
    private func remove(_ ids:Set<UUID>){
        do{
            let next=try HTTPSpeechPresets.decode(presetData).filter{!ids.contains($0.id)}
            presetData=try HTTPSpeechPresets.encode(next)
            marked.subtract(ids);status=""
            if let selectedID,ids.contains(selectedID){newPreset()}
        }catch{status="配置保存失败"}
    }
    private func savePreset()->Bool{
        let value=HTTPSpeechPreset(id:selectedID ?? UUID(),name:presetName.trimmingCharacters(in:.whitespacesAndNewlines),endpoint:endpoint,method:method,textField:textField,speed:sendSpeed && method != .get ? speed:nil)
        do{
            var list=try HTTPSpeechPresets.decode(presetData)
            if let i=list.firstIndex(where:{$0.id==value.id}){list[i]=value}else{list.append(value)}
            presetData=try HTTPSpeechPresets.encode(list);selectedID=value.id;priorID=value.id;status="引擎已保存";return true
        }catch{configurationError="请检查引擎名称、HTTPS 地址和参数；最多可以保存 32 个引擎。";return false}
    }
    private func load(){
        guard work==nil else{return}
        let offset=nextOffset ?? start
        work=Task{@MainActor in
            defer{player?.stop();player=nil;try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation);work=nil}
            do{
                let plan=try HTTPSpeechPlan(template:endpoint,method:method,textField:textField,speed:sendSpeed ? speed:nil)
                let segments=try SpeechSegments.make(text,start:offset,maximum:400).prefix(12)
                let grants=SourceAuthorizationStore(maxRequests:12,maxConcurrent:1)
                let sourceID="speech:"+UUID().uuidString
                let lease=try grants.grant(sourceKey:sourceID,origin:plan.origin,expiresAt:Date().addingTimeInterval(1800),allowPOST:method != .get)
                let context=try AuthorizedRequestContext(sourceID:sourceID,origin:plan.origin,lease:lease,issuer:grants,capability:.page)
                let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:2*1024*1024,loginOrigin:plan.origin)
                try AVAudioSession.sharedInstance().setCategory(.playback,mode:.spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
                var pendingListeningSeconds:TimeInterval=0
                for segment in segments{
                    try Task.checkCancellation()
                    if segment.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{nextOffset=segment.end;continue}
                    nextOffset=segment.offset;status="正在朗读位置 \(segment.offset)"
                    let response=try await SourceRequestExecutor.execute(plan.request(text:segment.text),context:context,client:client)
                    try Task.checkCancellation()
                    let audio=try AVAudioPlayer(data:plan.audio(response))
                    let completion=HTTPSpeechCompletion()
                    audio.delegate=completion
                    guard audio.duration.isFinite,audio.duration>0,audio.duration<=300,audio.prepareToPlay(),audio.play() else{throw HTTPSpeechError.invalid}
                    player=audio;onPosition(segment.offset)
                    var reportedPosition:TimeInterval=0
                    // Account only audio playback progress, never request latency.
                    defer{accountPlayback(audio,completed:completion.finished==true,lastPosition:&reportedPosition,pending:&pendingListeningSeconds)}
                    while completion.finished==nil{
                        try Task.checkCancellation()
                        accountPlayback(audio,completed:false,lastPosition:&reportedPosition,pending:&pendingListeningSeconds)
                        try await Task.sleep(nanoseconds:200_000_000)
                        if !audio.isPlaying,completion.finished==nil{try await Task.sleep(nanoseconds:200_000_000);guard completion.finished != nil else{throw HTTPSpeechError.invalid}}
                    }
                    try Task.checkCancellation()
                    guard completion.finished==true else{throw HTTPSpeechError.invalid}
                    nextOffset=segment.end
                    if segment.end<text.utf16.count{onPosition(segment.end)}
                    player=nil
                }
                status=(nextOffset ?? offset)>=text.utf16.count ? "本章朗读结束":"本批结束，可确认继续"
            }catch is CancellationError{status="已停止，保留最近片段"}
            catch{status="朗读失败：地址、网络或音频格式不支持"}
        }
    }
    private func accountPlayback(_ audio:AVAudioPlayer,completed:Bool,lastPosition:inout TimeInterval,pending:inout TimeInterval){
        let current=completed ? audio.duration:audio.currentTime
        guard current.isFinite,current>=0 else{return}
        let bounded=min(current,audio.duration)
        if bounded>=lastPosition{pending += bounded-lastPosition}
        lastPosition=bounded
        while pending>=1{
            let seconds=min(60,Int(pending))
            pending -= Double(seconds)
            onListeningSeconds?(seconds)
        }
    }

}

private final class HTTPSpeechCompletion:NSObject,AVAudioPlayerDelegate{
    private let lock=NSLock()
    private var value:Bool?
    var finished:Bool?{lock.lock();defer{lock.unlock()};return value}
    private func set(_ flag:Bool){lock.lock();value=flag;lock.unlock()}
    func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool){set(flag)}
    func audioPlayerDecodeErrorDidOccur(_ player:AVAudioPlayer,error:Error?){set(false)}
}
