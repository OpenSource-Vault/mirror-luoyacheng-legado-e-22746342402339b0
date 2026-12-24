// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AVFoundation
import AudioCore
import MediaPlayer
import SigmaCore

@MainActor private final class SpeechPlayback:NSObject,ObservableObject,AVSpeechSynthesizerDelegate{
    @Published var running=false
    @Published var paused=false
    @Published var offset=0
    @Published var status=""
    @Published var speaking=false
    private let synthesizer=AVSpeechSynthesizer()
    private var segments:[SpeechSegment]=[]
    private var cursor=0
    private var active:AVSpeechUtterance?
    private var voice="zh-CN"
    private var speed:Double=1
    private var callback:((Int)->Void)?
    private var lastReported=0
    private var remoteTargets:[(MPRemoteCommand,Any)]=[]
    private var voiceID:String?
    private var pageMode=false
    var onListeningSeconds:((Int)->Void)?
    private var clock=ReaderActivityClock()
    private var pitch:Float=1
    override init(){super.init();synthesizer.delegate=self}
    func start(text:String,at offset:Int,voice:String,voiceID:String?,speed:Double,pitch:Double,mediaButtons:Bool,pageMode:Bool,onPosition:@escaping(Int)->Void){
        stop()
        do{
            segments=try SpeechSegments.make(text,start:offset)
            guard !segments.isEmpty,AVSpeechSynthesisVoice(language:voice) != nil else{status="没有可朗读文字或系统语音";return}
            try AVAudioSession.sharedInstance().setCategory(.playback,mode:.spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            self.voice=voice;self.voiceID=voiceID;self.pageMode=pageMode;self.speed=speed;self.pitch=Float(min(2,max(0.5,pitch)))
            callback=onPosition;cursor=0;running=true;paused=false;status=""
            if mediaButtons{installMediaControls()}
            speakNext()
        }catch{status="无法启动系统朗读"}
    }
    private func speakNext(){
        while cursor<segments.count,segments[cursor].text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{cursor+=1}
        guard cursor<segments.count else{stop();status=pageMode ? "本页朗读结束":"本章朗读结束";return}
        let segment=segments[cursor]
        offset=segment.offset;lastReported=offset;callback?(offset)
        let item=AVSpeechUtterance(string:segment.text)
        item.voice=voiceID.flatMap{AVSpeechSynthesisVoice(identifier:$0)} ?? AVSpeechSynthesisVoice(language:voice)
        item.pitchMultiplier=pitch
        item.rate=max(AVSpeechUtteranceMinimumSpeechRate,min(AVSpeechUtteranceMaximumSpeechRate,AVSpeechUtteranceDefaultSpeechRate*Float(speed)))
        active=item;synthesizer.speak(item)
    }
    func toggle(){
        if paused{if synthesizer.continueSpeaking(){paused=false}}
        else if running,synthesizer.pauseSpeaking(at:.immediate){paused=true}
    }
    func measureListening(stopping:Bool=false){
        let seconds=clock.measure(at:ProcessInfo.processInfo.systemUptime,stopping:stopping)
        if seconds>0{onListeningSeconds?(seconds)}
    }
    private func setSpeaking(_ value:Bool){
        speaking=value
        if value{clock.start(at:ProcessInfo.processInfo.systemUptime)}
        else{measureListening(stopping:true)}
    }
    private func installMediaControls(){
        let commands=MPRemoteCommandCenter.shared()
        for (command,action) in [(commands.playCommand,0),(commands.pauseCommand,1),(commands.togglePlayPauseCommand,2),(commands.stopCommand,3)]{
            let token=command.addTarget{[weak self] _ in
                Task{@MainActor in
                    guard let self,self.running else{return}
                    switch action{case 0:if self.paused{self.toggle()}
                    case 1:if !self.paused{self.toggle()}
                    case 2:self.toggle()
                    default:self.stop()}
                }
                return .success
            }
            remoteTargets.append((command,token))
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo=[MPMediaItemPropertyTitle:"阅读 · 语音朗读",MPNowPlayingInfoPropertyPlaybackRate:1.0]
    }
    func stop(){
        setSpeaking(false)
        let hadAudio=running
        if !remoteTargets.isEmpty{
            for (command,token) in remoteTargets{command.removeTarget(token)}
            remoteTargets.removeAll();MPNowPlayingInfoCenter.default().nowPlayingInfo=nil
        }
        if running{callback?(offset)}
        active=nil;running=false;paused=false;callback=nil
        synthesizer.stopSpeaking(at:.immediate)
        if hadAudio{try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didStart utterance:AVSpeechUtterance){
        Task{@MainActor [weak self] in guard let self,self.active===utterance else{return};self.setSpeaking(true)}
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didPause utterance:AVSpeechUtterance){
        Task{@MainActor [weak self] in guard let self,self.active===utterance else{return};self.setSpeaking(false)}
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didContinue utterance:AVSpeechUtterance){
        Task{@MainActor [weak self] in guard let self,self.active===utterance else{return};self.setSpeaking(true)}
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,willSpeakRangeOfSpeechString characterRange:NSRange,utterance:AVSpeechUtterance){
        Task{@MainActor [weak self] in
            guard let self,self.active===utterance,self.running,self.segments.indices.contains(self.cursor),
                  let next=self.segments[self.cursor].readingOffset(at:characterRange.location) else{return}
            self.offset=next
            if next-self.lastReported>=64{self.lastReported=next;self.callback?(next)}
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance){
        Task{@MainActor [weak self] in
            guard let self,self.active===utterance,self.running else{return}
            self.setSpeaking(false);self.cursor+=1;self.speakNext()
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didCancel utterance:AVSpeechUtterance){
        Task{@MainActor [weak self] in
            guard let self,self.active===utterance else{return}
            self.stop();self.status="朗读已中止"
        }
    }
}
@MainActor struct SpeechReaderView:View{
    let text:String
    let start:Int
    let onPosition:(Int)->Void
    var pageEnd:Int?=nil
    var onListeningSeconds:((Int)->Void)?=nil
    @StateObject private var speech=SpeechPlayback()
    @AppStorage("reader.speech.voice") private var voice="zh-CN"
    @AppStorage("reader.speech.voiceID") private var voiceID=""
    @AppStorage("reader.speech.pitch") private var pitch=1.0
    @AppStorage("reader.speech.speed") private var speed=1.0
    @AppStorage("reader.speech.engine") private var engine="default"
    @AppStorage("reader.speech.mediaButtons") private var mediaButtons=true
    @AppStorage("reader.speech.pageOnly") private var pageOnly=false
    @AppStorage("reader.history.enabled") private var historyEnabled=true
    @AppStorage("reader.speech.sleepMinutes") private var sleepMinutes=0
    @State private var speechSettings=false
    private var selectedText:String{
        guard pageOnly,let pageEnd,pageEnd>start,pageEnd<text.utf16.count else{return text}
        let ns=text as NSString
        let end=ns.rangeOfComposedCharacterSequence(at:pageEnd).location
        return ns.substring(to:end)
    }
    @State private var began=false
    @State private var online=false
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{Form{
            Section{
                NavigationLink{settingsPage}label:{Label("朗读设置",systemImage:"gearshape")}.disabled(speech.running)
                if usesOnline{
                    Button("选择在线引擎并朗读",systemImage:"globe"){speech.stop();online=true}
                }
            }
            if !usesOnline{Section("系统朗读"){
                Picker("语音",selection:$voice){Text("普通话").tag("zh-CN");Text("台湾国语").tag("zh-TW");Text("粤语").tag("zh-HK");Text("英语").tag("en-US")}.disabled(speech.running)
                ReaderNumberRow(title:"语速",value:$speed,range:0.5...2,step:0.05,unit:"×").disabled(speech.running)
                if speech.running{
                    Button(speech.paused ? "继续":"暂停"){speech.toggle()}
                    Button("停止",role:.cancel){speech.stop()}
                }else{Button(began ? "从最近段落继续":"从当前阅读位置朗读"){
                    let offset=began ? speech.offset:start
                    began=true
                    let chosen=engine=="system" && !voiceID.isEmpty ? voiceID:nil
                    speech.start(text:selectedText,at:offset,voice:voice,voiceID:chosen,speed:speed,pitch:pitch,mediaButtons:mediaButtons,pageMode:pageOnly,onPosition:onPosition)
                }}
                if speech.running{Text("朗读位置：\(speech.offset) / \(text.utf16.count)").font(.caption.monospacedDigit())}
                Text(speech.status).font(.caption)
                if sleepMinutes>0{Label("\(sleepMinutes) 分钟后停止",systemImage:"moon.zzz").font(.caption).foregroundStyle(.secondary)}
            }}
        }.navigationTitle("语音朗读").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}}
        .sheet(isPresented:$online){HTTPSpeechView(text:selectedText,start:max(start,began ? speech.offset:start),onPosition:onPosition,onListeningSeconds:{seconds in if historyEnabled{onListeningSeconds?(seconds)}})}
        .task{
            speech.onListeningSeconds={seconds in if historyEnabled{onListeningSeconds?(seconds)}}
            do{while !Task.isCancelled{try await Task.sleep(for:.seconds(5));try Task.checkCancellation();speech.measureListening()}}catch{}
        }
        .task(id:speech.running){
            guard speech.running,sleepMinutes>0 else{return}
            do{try await Task.sleep(for:.seconds(sleepMinutes*60));try Task.checkCancellation();speech.stop()}catch{}
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){note in
            if let type=note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,type==AVAudioSession.InterruptionType.began.rawValue{speech.stop()}
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)){note in
            if let reason=note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,reason==AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue{speech.stop()}
        }
        .onDisappear{speech.stop()}
    }
    private var usesOnline:Bool{["baidu","ali","https"].contains(engine)}
    private var settingsPage:some View{
            Form{
                Section("朗读设置"){
                    if !usesOnline{Toggle("媒体按钮控制",isOn:$mediaButtons)}
                    Toggle("只朗读当前页",isOn:$pageOnly)
                    Picker("朗读引擎",selection:Binding(get:{usesOnline ? "https":engine},set:{engine=$0})){
                        Text("默认").tag("default");Text("系统语音引擎").tag("system")
                        Text("自定义 HTTPS 引擎").tag("https")
                    }
                    if !usesOnline{Picker("定时停止",selection:$sleepMinutes){Text("关闭").tag(0);ForEach([5,10,15,30,45,60],id:\.self){Text("\($0) 分钟").tag($0)}}}
                }
                if !usesOnline{Section("系统 TTS 设置"){
                    if engine=="system"{Picker("系统声音",selection:$voiceID){
                        Text("系统默认").tag("")
                        ForEach(AVSpeechSynthesisVoice.speechVoices().filter{$0.language.hasPrefix("zh") || $0.language.hasPrefix("en")},id:\.identifier){item in
                            Text(item.name+" · "+item.language).tag(item.identifier)
                        }
                    }}
                    ReaderNumberRow(title:"音调",value:$pitch,range:0.5...2,step:0.05,unit:"×")
                    ReaderNumberRow(title:"语速",value:$speed,range:0.5...2,step:0.05,unit:"×")
                }}
                Section{DisclosureGroup("朗读帮助"){
                    Text("系统声音可以在 iOS 设置中安装。朗读保存当前位置；关闭朗读界面会停止播放。在线引擎使用你配置的 HTTPS 服务，发送正文前会确认。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }}
            }.disabled(speech.running).navigationTitle("朗读设置").readerThemedNavigation()
    }
}
