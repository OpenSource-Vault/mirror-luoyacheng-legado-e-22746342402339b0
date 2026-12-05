// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AVFoundation
import AudioCore
import NetworkCore

@MainActor struct HTTPSpeechView:View{
    let text:String
    let start:Int
    let onPosition:(Int)->Void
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
        }.navigationTitle("HTTP 在线朗读").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        .confirmationDialog("将正文发送至自定义朗读服务？",isPresented:$confirmation,titleVisibility:.visible){Button("确认发送并朗读"){load()}}message:{Text("本次最多12个片段，每段400个 UTF-16 单位。只请求指定 HTTPS 主机。")}
        }.onDisappear{work?.cancel();player?.stop()}
    }
    private func load(){
        guard work==nil else{return}
        let offset=nextOffset ?? start
        work=Task{@MainActor in
            defer{player?.stop();player=nil;try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation);work=nil}
            do{
                let plan=try HTTPSpeechPlan(template:endpoint,method:method,textField:textField,speed:sendSpeed ? speed:nil)
                let segments=try SpeechSegments.make(text,start:offset,maximum:400).prefix(12)
                let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:2*1024*1024,loginOrigin:plan.origin)
                try AVAudioSession.sharedInstance().setCategory(.playback,mode:.spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
                for segment in segments{
                    try Task.checkCancellation()
                    if segment.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{nextOffset=segment.end;continue}
                    nextOffset=segment.offset;status="正在朗读位置 \(segment.offset)"
                    let response=try await client.perform(plan.request(text:segment.text))
                    try Task.checkCancellation()
                    let audio=try AVAudioPlayer(data:plan.audio(response))
                    guard audio.duration.isFinite,audio.duration>0,audio.duration<=300,audio.prepareToPlay(),audio.play() else{throw HTTPSpeechError.invalid}
                    player=audio;onPosition(segment.offset)
                    while audio.isPlaying{try await Task.sleep(nanoseconds:200_000_000)}
                    try Task.checkCancellation()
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
