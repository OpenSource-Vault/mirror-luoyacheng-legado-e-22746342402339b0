// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AVFoundation
import AudioCore

@MainActor private final class SpeechPlayback:NSObject,ObservableObject,AVSpeechSynthesizerDelegate{
    @Published var running=false
    @Published var paused=false
    @Published var offset=0
    @Published var status=""
    private let synthesizer=AVSpeechSynthesizer()
    private var segments:[SpeechSegment]=[]
    private var cursor=0
    private var active:AVSpeechUtterance?
    private var voice="zh-CN"
    private var speed:Double=1
    private var callback:((Int)->Void)?
    private var lastReported=0
    override init(){super.init();synthesizer.delegate=self}
    func start(text:String,at offset:Int,voice:String,speed:Double,onPosition:@escaping(Int)->Void){
        stop()
        do{
            segments=try SpeechSegments.make(text,start:offset)
            guard !segments.isEmpty,AVSpeechSynthesisVoice(language:voice) != nil else{status="没有可朗读文字或系统语音";return}
            try AVAudioSession.sharedInstance().setCategory(.playback,mode:.spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            self.voice=voice;self.speed=speed;callback=onPosition;cursor=0;running=true;paused=false;status=""
            speakNext()
        }catch{status="无法启动系统朗读"}
    }
    private func speakNext(){
        while cursor<segments.count,segments[cursor].text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{cursor+=1}
        guard cursor<segments.count else{stop();status="本章朗读结束";return}
        let segment=segments[cursor]
        offset=segment.offset;lastReported=offset;callback?(offset)
        let item=AVSpeechUtterance(string:segment.text)
        item.voice=AVSpeechSynthesisVoice(language:voice)
        item.rate=max(AVSpeechUtteranceMinimumSpeechRate,min(AVSpeechUtteranceMaximumSpeechRate,AVSpeechUtteranceDefaultSpeechRate*Float(speed)))
        active=item;synthesizer.speak(item)
    }
    func toggle(){
        if paused{if synthesizer.continueSpeaking(){paused=false}}
        else if running,synthesizer.pauseSpeaking(at:.immediate){paused=true}
    }
    func stop(){
        let hadAudio=running
        if running{callback?(offset)}
        active=nil;running=false;paused=false;callback=nil
        synthesizer.stopSpeaking(at:.immediate)
        if hadAudio{try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}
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
            self.cursor+=1;self.speakNext()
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
    @StateObject private var speech=SpeechPlayback()
    @State private var voice="zh-CN"
    @State private var speed=1.0
    @State private var began=false
    @State private var online=false
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{Form{
            Section("在线朗读"){Button("自定义 HTTP 引擎"){speech.stop();online=true}}
            Section("系统朗读"){
                Picker("语音",selection:$voice){Text("普通话").tag("zh-CN");Text("台湾国语").tag("zh-TW");Text("粤语").tag("zh-HK");Text("英语").tag("en-US")}.disabled(speech.running)
                Picker("语速",selection:$speed){ForEach([0.75,1.0,1.25,1.5],id:\.self){Text("\($0.formatted())×").tag($0)}}.disabled(speech.running)
                if speech.running{
                    Button(speech.paused ? "继续":"暂停"){speech.toggle()}
                    Button("停止",role:.cancel){speech.stop()}
                }else{Button(began ? "从最近段落继续":"从当前阅读位置朗读"){
                    let offset=began ? speech.offset:start
                    began=true;speech.start(text:text,at:offset,voice:voice,speed:speed,onPosition:onPosition)
                }}
                if speech.running{Text("朗读位置：\(speech.offset) / \(text.utf16.count)").font(.caption.monospacedDigit())}
                Text(speech.status).font(.caption)
                Text("朗读当前章节的显示正文；语音依赖设备系统语音，跟随系统朗读范围，按有限间隔保存阅读位置。关闭此界面停止朗读。").font(.caption)
            }
        }.navigationTitle("语音朗读").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}}
        .sheet(isPresented:$online){HTTPSpeechView(text:text,start:began ? speech.offset:start,onPosition:onPosition)}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){note in
            if let type=note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,type==AVAudioSession.InterruptionType.began.rawValue{speech.stop()}
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)){note in
            if let reason=note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,reason==AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue{speech.stop()}
        }
        .onDisappear{speech.stop()}
    }
}
