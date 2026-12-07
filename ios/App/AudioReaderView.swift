// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AVFoundation
import MediaPlayer
import SigmaCore
import SourceCore
import StorageCore
import NetworkCore
import BookSearchCore
import AudioCore
import VideoCore

@MainActor private final class AudioPlayback:ObservableObject{
    @Published var time=0.0
    @Published var duration=0.0
    @Published var playing=false
    @Published var rate:Double=1
    private var player:AVAudioPlayer?
    private var remoteTargets:[(MPRemoteCommand,Any)]=[]
    private var mediaTitle=""
    private var mediaAlbum=""
    func prepare(_ data:Data,offset:Int)throws{
        stop()
        let p=try AVAudioPlayer(data:data)
        guard p.duration.isFinite,p.duration>0,p.duration<=86400,p.prepareToPlay() else{throw SearchFailure.invalidResponse}
        p.enableRate=true;p.rate=Float(rate);p.currentTime=min(Double(max(0,offset)),max(0,p.duration-0.05))
        player=p;duration=p.duration;time=p.currentTime
    }
    func toggle()throws{
        guard let player else{return}
        if player.isPlaying{pause();return}
        try AVAudioSession.sharedInstance().setCategory(.playback,mode:.spokenAudio)
        try AVAudioSession.sharedInstance().setActive(true)
        player.rate=Float(rate)
        if time>=duration{player.currentTime=0;time=0}
        guard player.play() else{
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            throw SearchFailure.invalidResponse
        }
        playing=true;publishNowPlaying()
    }
    func pause(){player?.pause();tick();publishNowPlaying();try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}
    func tick(){
        guard let player else{return}
        if !playing,!player.isPlaying,time>=duration{return}
        let ended=playing && !player.isPlaying
        if ended && player.currentTime<0.1 && time>duration-2{time=duration}
        else{time=player.currentTime}
        playing=player.isPlaying;publishNowPlaying()
        if ended{try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}
    }
    func seek(_ seconds:Double){guard let player else{return};player.currentTime=max(0,min(seconds,max(0,duration-0.05)));time=player.currentTime;publishNowPlaying()}
    func setRate(_ value:Double){rate=value;player?.rate=Float(value);publishNowPlaying()}
    func stop(){clearRemote();if player != nil{player?.stop();try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)};player=nil;time=0;duration=0;playing=false}
    func installRemote(title:String,album:String,onSave:@escaping()->Void){
        clearRemote();mediaTitle=title;mediaAlbum=album
        let center=MPRemoteCommandCenter.shared()
        func bind(_ command:MPRemoteCommand,_ action:@escaping @MainActor (AudioPlayback,MPRemoteCommandEvent)->Void){
            command.isEnabled=true
            let token=command.addTarget{[weak self] event in
                Task{@MainActor in
                    guard let self,self.player != nil else{return}
                    action(self,event);onSave()
                }
                return .success
            }
            remoteTargets.append((command,token))
        }
        bind(center.playCommand){player,_ in if !player.playing{try? player.toggle()}}
        bind(center.pauseCommand){player,_ in player.pause()}
        bind(center.togglePlayPauseCommand){player,_ in try? player.toggle()}
        center.skipForwardCommand.preferredIntervals=[15]
        center.skipBackwardCommand.preferredIntervals=[15]
        bind(center.skipForwardCommand){player,_ in player.seek(player.time+15)}
        bind(center.skipBackwardCommand){player,_ in player.seek(player.time-15)}
        bind(center.changePlaybackPositionCommand){player,event in
            if let event=event as? MPChangePlaybackPositionCommandEvent{player.seek(event.positionTime)}
        }
        publishNowPlaying()
    }
    private func publishNowPlaying(){
        guard player != nil,!mediaTitle.isEmpty else{return}
        MPNowPlayingInfoCenter.default().nowPlayingInfo=[MPMediaItemPropertyTitle:mediaTitle,MPMediaItemPropertyAlbumTitle:mediaAlbum,
            MPMediaItemPropertyPlaybackDuration:duration,MPNowPlayingInfoPropertyElapsedPlaybackTime:time,
            MPNowPlayingInfoPropertyPlaybackRate:playing ? rate:0]
    }
    private func clearRemote(){
        for (command,token) in remoteTargets{command.removeTarget(token)}
        if !remoteTargets.isEmpty{MPNowPlayingInfoCenter.default().nowPlayingInfo=nil}
        remoteTargets=[];mediaTitle="";mediaAlbum=""
    }
}
@MainActor struct AudioReaderView:View{
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let initialIndex:Int
    let source:SourceDocument
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    var resume=false
    @StateObject private var player=AudioPlayback()
    @State private var position=0
    @State private var task:Task<Void,Never>?
    @State private var saves:Task<LibraryRecord?,Never>?
    @State private var current:LibraryRecord?
    @State private var digest:String?
    @State private var restored:ReadingPosition?
    @State private var message=""
    @State private var confirm=false
    @State private var lastSaved = -10
    @State private var initialized=false
    @State private var seeking=false
    @State private var sleepMinutes=0
    @State private var sleepDeadline:Date?
    @State private var lyrics:TimedText?
    private var chapter:ChapterRecord?{chapters.indices.contains(position) ? chapters[position]:nil}
    var body:some View{
        VStack(spacing:24){
            Image(systemName:"headphones").font(.system(size:72)).foregroundStyle(.secondary)
            Text(book.title).font(.title2)
            Text(chapter?.title ?? "").font(.headline)
            controls
            Picker("定时停止",selection:$sleepMinutes){ForEach([0,15,30,60,90],id:\.self){value in Text(value==0 ? "关闭":"\(value) 分钟").tag(value)}}
            if let sleepDeadline{Text("停止时间：\(sleepDeadline.formatted(date:.omitted,time:.shortened))").font(.caption)}
            TimedTextPanel(time:player.time,track:$lyrics,formats:[.lrc,.srt,.vtt])
            HStack{
                Button("上一章"){change(-1)}.disabled(position==0 || task != nil)
                Spacer()
                if task != nil{Button("取消加载"){task?.cancel()}}else{Button(player.duration>0 ? "重新加载":"加载音频"){confirm=true}}
                Spacer()
                Button("下一章"){change(1)}.disabled(position+1>=chapters.count || task != nil)
            }
            Text(message).font(.caption)
            Text("同源完整音频文件，最多 8 MiB。不支持流媒体或付费内容。").font(.caption).foregroundStyle(.secondary)
        }.padding().navigationTitle("听书").readerThemedNavigation().toolbar(.hidden,for:.tabBar)
        .confirmationDialog("访问可信书源并加载音频？",isPresented:$confirm,titleVisibility:.visible){Button("加载"){load()};Button("允许 POST 并加载"){load(allowPOST:true)}}
        .task{
            guard !initialized else{return};initialized=true
            position=chapters.firstIndex(where:{$0.index==initialIndex}) ?? 0
            current=try? await repository.libraryBook(id:book.id)
            if resume,let saved=current?.readingPosition,let i=chapters.firstIndex(where:{$0.url==saved.chapterURL}){position=i;restored=saved}
        }
        .task{
            while !Task.isCancelled{
                try? await Task.sleep(nanoseconds:500_000_000)
                guard !Task.isCancelled else{return}
                if let sleepDeadline,Date()>=sleepDeadline{
                    player.pause();save();self.sleepDeadline=nil;sleepMinutes=0;message="定时停止已触发"
                }
                if !seeking{
                    let was=player.playing
                    player.tick()
                    if (player.playing && abs(Int(player.time)-lastSaved)>=10) || (was && !player.playing){save()}
                }
            }
        }
        .onChange(of:sleepMinutes){_,value in sleepDeadline=value==0 ? nil:Date().addingTimeInterval(Double(value*60))}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){note in
            if let type=note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,type==AVAudioSession.InterruptionType.began.rawValue{
                player.pause();save();message="音频被中断，请手动恢复"
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)){note in
            if let reason=note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,reason==AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue{
                player.pause();save()
            }
        }
        .onDisappear{task?.cancel();player.tick();save();player.stop()}
    }
    private var controls:some View{
        VStack{
            Slider(value:Binding(get:{player.time},set:{player.seek($0)}),in:0...max(1,player.duration),onEditingChanged:{active in seeking=active;if !active{save()}}).disabled(player.duration==0 || task != nil)
            HStack{Text(format(player.time));Spacer();Text(format(player.duration))}.font(.caption.monospacedDigit())
            HStack(spacing:32){
                Button{player.seek(player.time-15);save()}label:{Image(systemName:"gobackward.15")}
                Button{do{try player.toggle();save()}catch{message="播放失败"}}label:{Image(systemName:player.playing ? "pause.circle.fill":"play.circle.fill").font(.system(size:44))}
                Button{player.seek(player.time+15);save()}label:{Image(systemName:"goforward.15")}
            }.disabled(player.duration==0 || task != nil)
            Picker("速度",selection:Binding(get:{player.rate},set:{player.setRate($0)})){
                ForEach([0.75,1.0,1.25,1.5,2.0],id:\.self){Text("\($0.formatted())×").tag($0)}
            }.pickerStyle(.segmented)
        }
    }
    private func format(_ value:Double)->String{
        let seconds=Int(max(0,value));return String(format:"%02d:%02d",seconds/60,seconds%60)
    }
    private func change(_ delta:Int){
        guard task==nil else{return}
        var target=position+delta
        while chapters.indices.contains(target),chapters[target].fields["isVolume"] == .bool(true){target+=delta}
        guard chapters.indices.contains(target) else{return}
        player.tick();save();player.stop();position=target;lyrics=nil;restored=nil;digest=nil;lastSaved = -10;message=""
    }
    private func load(allowPOST:Bool=false){
        guard task==nil,let chapter else{return}
        player.tick();save()
        let prior=player.duration>0 ? Int(player.time):restored?.offset ?? 0
        let priorDigest=digest ?? restored?.contentDigest
        player.stop();digest=nil;message="加载中"
        task=Task{@MainActor in
            defer{task=nil}
            do{
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:allowPOST,purpose:.detail)
                let plan=try AudioPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,allowPOST:allowPOST,authorization:lease))
                let loaded=try await AudioLoader(transport:transport).loadWithTrack(plan)
                let data=loaded.data
                if let track=loaded.track{lyrics=try? TimedText(data:Data(track.utf8),format:.lrc)}
                try Task.checkCancellation()
                let hash=AudioPlan.digest(data)
                try player.prepare(data,offset:priorDigest==hash ? prior:0)
                digest=hash;restored=nil;lastSaved = -10;message="已加载，点击播放"
                player.installRemote(title:chapter.title,album:book.title,onSave:{save()});save()
            }catch is CancellationError{message="已取消"}catch{message="音频加载失败、格式不支持或超过限制"}
        }
    }
    private func save(){
        guard let baseline=current,let chapter,let digest,player.duration>0 else{return}
        let offset=Int(max(0,player.time));lastSaved=offset
        // For audio books only, ReadingPosition.offset is elapsed whole seconds.
        let value=ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:offset,contentDigest:digest)
        let previous=saves
        saves=Task{@MainActor in
            let expected:LibraryRecord
            if let previous{guard let result=await previous.value else{return nil};expected=result}else{expected=baseline}
            do{let updated=try await repository.updateReading(expected:expected,position:value,bookmark:nil);current=updated;return updated}
            catch{message="播放进度保存冲突，请重新进入";return nil}
        }
    }
}
