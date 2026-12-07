// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AVFoundation
import AudioCore
import NetworkCore

@MainActor struct HTTPSpeechView:View{
    let text:String
    let start:Int
    let onPosition:(Int)->Void
    @AppStorage("reader.tts.presets.v1") private var presetData=Data()
    @State private var presetName=""
    @State private var selectedID:UUID?
    @State private var endpoint=""
    @State private var method:HTTPSpeechMethod = .get
    @State private var textField="text"
    @State private var speed=50
    @State private var sendSpeed=false
    @State private var confirmation=false
    @State private var work:Task<Void,Never>?
    @State private var player:AVAudioPlayer?
    @State private var nextOffset:Int?
    @State private var status=""
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{Form{
            Section("朗读引擎"){
                if let presets=try? HTTPSpeechPresets.decode(presetData){
                    ForEach(presets){preset in
                        Button(preset.name){selectedID=preset.id;presetName=preset.name;endpoint=preset.endpoint;method=preset.method;textField=preset.textField;sendSpeed=preset.speed != nil;speed=preset.speed ?? 50}
                    }.onDelete{offsets in
                        var next=presets;next.remove(atOffsets:offsets)
                        do{presetData=try HTTPSpeechPresets.encode(next);selectedID=nil}catch{status="配置保存失败"}
                    }
                }else{Text("引擎配置损坏，未覆盖原数据").font(.caption)}
                TextField("引擎名称",text:$presetName)
                Button("保存为引擎"){savePreset()}
                Button("新建引擎"){selectedID=nil;presetName="";endpoint="";method = .get;textField="text";sendSpeed=false}
                Text("地址会保存到本机；请勿将密码或访问令牌写入地址。").font(.caption)
            }.disabled(work != nil)
            Section("自定义在线朗读"){
                TextField("HTTPS 引擎地址",text:$endpoint).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(work != nil)
                Picker("请求方式",selection:$method){Text("GET").tag(HTTPSpeechMethod.get);Text("POST 表单").tag(HTTPSpeechMethod.form);Text("POST JSON").tag(HTTPSpeechMethod.json)}.disabled(work != nil)
                if method == .get{Text("查询参数值使用 {{text}}，例如 https://example.com/tts?q={{text}}。").font(.caption)}
                else{TextField("正文参数名",text:$textField).autocorrectionDisabled().textInputAutocapitalization(.never).disabled(work != nil);Toggle("发送 speakSpeed 参数",isOn:$sendSpeed).disabled(work != nil);if sendSpeed{Stepper("速度参数：\(speed)",value:$speed,in:1...100).disabled(work != nil)}}
                Text("此功能会把当前正文片段发送到你指定的服务；服务可能记录正文及请求。请仅使用有权使用的内容和可信服务。").font(.caption)
                if work != nil{Button("停止",role:.cancel){work?.cancel();player?.stop()}}
                else{Button("确认后朗读下一批"){confirmation=true}.disabled(endpoint.isEmpty || (nextOffset ?? start)>=text.utf16.count)}
                Text(status).font(.caption)
            }
        }.navigationTitle("HTTP 在线朗读").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        .confirmationDialog("将正文发送至自定义朗读服务？",isPresented:$confirmation,titleVisibility:.visible){Button("确认发送并朗读"){load()}}message:{Text("本次最多12个片段，每段400个 UTF-16 单位。只请求指定 HTTPS 主机。")}
        }.onDisappear{work?.cancel();player?.stop()}
    }
    private func savePreset(){
        let value=HTTPSpeechPreset(id:selectedID ?? UUID(),name:presetName.trimmingCharacters(in:.whitespacesAndNewlines),endpoint:endpoint,method:method,textField:textField,speed:sendSpeed && method != .get ? speed:nil)
        do{
            var list=try HTTPSpeechPresets.decode(presetData)
            if let i=list.firstIndex(where:{$0.id==value.id}){list[i]=value}else{list.append(value)}
            presetData=try HTTPSpeechPresets.encode(list);selectedID=value.id;status="引擎已保存"
        }catch{status="引擎配置无效或超过32条"}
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
                    while completion.finished==nil{
                        try Task.checkCancellation()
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
}

private final class HTTPSpeechCompletion:NSObject,AVAudioPlayerDelegate{
    private let lock=NSLock()
    private var value:Bool?
    var finished:Bool?{lock.lock();defer{lock.unlock()};return value}
    private func set(_ flag:Bool){lock.lock();value=flag;lock.unlock()}
    func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool){set(flag)}
    func audioPlayerDecodeErrorDidOccur(_ player:AVAudioPlayer,error:Error?){set(false)}
}
