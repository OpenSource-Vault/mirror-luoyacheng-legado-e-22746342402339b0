// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AVKit
import AVFoundation
import SigmaCore
import SourceCore
import StorageCore
import NetworkCore
import BookSearchCore
import VideoCore

@MainActor struct VideoReaderView:View{
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let initialIndex:Int
    let source:SourceDocument
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    var resume=false
    @State private var player=AVPlayer()
    @State private var file:URL?
    @State private var stream:HLSLoopback?
    @State private var confirmStream=false
    @State private var streamVariant=0
    private var loaded:Bool{file != nil || stream != nil}
    @State private var position=0
    @State private var task:Task<Void,Never>?
    @State private var saves:Task<LibraryRecord?,Never>?
    @State private var current:LibraryRecord?
    @State private var digest:String?
    @State private var restored:ReadingPosition?
    @State private var confirm=false
    @State private var initialized=false
    @State private var message=""
    @State private var seconds=0.0
    @State private var duration=0.0
    @State private var seeking=false
    @State private var pipActive=false
    @State private var lastSaved = -10
    @State private var rate=1.0
    @State private var captions:TimedText?
    @State private var comments:TimedText?
    @Environment(\.scenePhase) private var scene
    private var chapter:ChapterRecord?{chapters.indices.contains(position) ? chapters[position]:nil}
    var body:some View{
        ScrollView{
            VStack(spacing:16){
                Text(chapter?.title ?? "").font(.headline)
                if loaded{
                    NativeVideoPlayer(player:player,pipActive:$pipActive).frame(height:240)
                    Slider(value:$seconds,in:0...max(1,duration),onEditingChanged:{active in
                        seeking=active
                        if !active,let item=player.currentItem{let target=seconds;seeking=true;Task{@MainActor in await player.seek(to:CMTime(seconds:target,preferredTimescale:600));guard player.currentItem === item else{return};seeking=false;save()}}
                    }).disabled(duration<=0 || task != nil)
                    HStack{Text(formatTime(seconds));Spacer();Text(formatTime(duration))}.font(.caption.monospacedDigit())
                    Picker("播放速度",selection:$rate){ForEach([0.75,1.0,1.25,1.5,2.0],id:\.self){Text("\($0.formatted())×").tag($0)}}.pickerStyle(.segmented)
                    Button(player.rate==0 ? "播放":"暂停"){if player.rate==0{do{try AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback);try AVAudioSession.sharedInstance().setActive(true);player.playImmediately(atRate:Float(rate))}catch{message="播放会话启动失败"}}else{player.pause();save()}}
                }else{ContentUnavailableView("尚未加载视频",systemImage:"play.rectangle").frame(height:180)}
                TimedTextPanel(time:seconds,track:$captions,formats:[.srt,.vtt])
                Text("定时评论（JSON / XML）").font(.caption)
                TimedTextPanel(time:seconds,track:$comments,formats:[.json,.xml])
                chapterControls
                Stepper("HLS 清晰度序号：\(streamVariant+1)",value:$streamVariant,in:0...15).disabled(task != nil)
                Text("按播放列表中的顺序选择；超出可选数量则选最后一项，不代表按画质排序。").font(.caption)
                Button("HLS 点播（同源、未加密 TS）"){confirmStream=true}.disabled(task != nil)
                Text(message).font(.caption)
                Text("同源完整 MP4/MOV，最多 24 MiB；支持静态副文字幕或定时评论，同源读取，亦可本地导入，HLS 入口支持同源未加密 MPEG-TS 点播；不支持直播、DRM 或付费内容。").font(.caption).foregroundStyle(.secondary)
            }.padding()
        }.navigationTitle("视频").readerThemedNavigation().toolbar(.hidden,for:.tabBar)
        .confirmationDialog("访问可信视频书源？",isPresented:$confirm,titleVisibility:.visible){Button("加载"){load()};Button("允许 POST 并加载"){load(allowPOST:true)}}
        .confirmationDialog("访问可信 HLS 点播源？",isPresented:$confirmStream,titleVisibility:.visible){Button("加载 HLS"){load(streaming:true)};Button("允许 POST 并加载 HLS"){load(streaming:true,allowPOST:true)}}message:{Text("仅同源 HTTPS 未加密 TS 片段，按需下载，通过本机临时代理播放。不会传递登录凭证。")}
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
                if loaded{
                    let time=player.currentTime().seconds
                    if !seeking,time.isFinite,time>=0{seconds=min(time,max(0,duration));if abs(Int(time)-lastSaved)>=10{save()}}
                    if player.currentItem?.status == .failed{message="视频解码失败";player.pause()}
                }
            }
        }
        .onChange(of:rate){_,value in if player.rate != 0{player.rate=Float(value)}}
        .onChange(of:scene){_,value in if value != .active{if !pipActive{player.pause()};save()}}
        .onDisappear{task?.cancel();player.pause();save();release()}
    }
    private func formatTime(_ value:Double)->String{
        let count=Int(max(0,min(86400,value)));return String(format:"%02d:%02d",count/60,count%60)
    }
    private var chapterControls:some View{
        HStack{
            Button("上一章"){change(-1)}.disabled(position==0 || task != nil)
            Spacer()
            if task != nil{Button("取消"){task?.cancel()}}
            else{Button(loaded ? "重新加载本地视频":"加载完整视频"){confirm=true}}
            Spacer()
            Button("下一章"){change(1)}.disabled(position+1>=chapters.count || task != nil)
        }
    }
    private func change(_ delta:Int){
        guard task==nil else{return}
        var target=position+delta
        while chapters.indices.contains(target),chapters[target].fields["isVolume"] == .bool(true){target+=delta}
        guard chapters.indices.contains(target) else{return}
        player.pause();save();release();position=target;restored=nil;captions=nil;comments=nil;message=""
    }
    private func release(){
        player.pause();player.replaceCurrentItem(with:nil)
        if let file{try? FileManager.default.removeItem(at:file)}
        stream?.stop();stream=nil;file=nil;digest=nil;seconds=0;duration=0;seeking=false;pipActive=false;lastSaved = -10
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
    private func load(streaming:Bool=false,allowPOST:Bool=false){
        guard task==nil,let chapter else{return}
        player.pause();save()
        let prior=loaded ? Int(seconds):restored?.offset ?? 0,priorDigest=digest ?? restored?.contentDigest
        release();message="正在加载"
        task=Task{@MainActor in
            defer{task=nil}
            var temporary:URL?,pendingStream:HLSLoopback?
            defer{if let temporary{player.replaceCurrentItem(with:nil);try? FileManager.default.removeItem(at:temporary)};if let pendingStream{player.replaceCurrentItem(with:nil);pendingStream.stop()}}
            do{
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:allowPOST,purpose:.detail)
                let plan=try VideoPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,allowPOST:allowPOST,authorization:lease))
                if streaming{
                    let manifest=plan.needsManifest ? try await transport.fetchPage(plan.request,source:source,permission:plan.permission):nil
                    let media=try await HLSLoopback.prepare(request:plan.videoRequest(manifest),origin:origin,authorization:lease,sourceID:source.id,issuer:transport.authorizationStore,variant:streamVariant)
                    pendingStream=media
                    let local=try await media.start{[weak media] in
                        // Only invalidate this playback, never a newly loaded chapter.
                        guard let media,stream === media else{return}
                        player.pause();save();release()
                        message="视频来源授权已失效，请重新确认加载"
                    }
                    let asset=AVURLAsset(url:local)
                    guard try await asset.load(.isPlayable) else{throw SearchFailure.invalidResponse}
                    try Task.checkCancellation()
                    guard media.hasActiveAuthorization else{throw SearchFailure.permission}
                    let item=AVPlayerItem(asset:asset)
                    let offset=priorDigest==media.digest ? min(Double(prior),max(0,media.duration-0.05)):0
                    player.replaceCurrentItem(with:item)
                    await player.seek(to:CMTime(seconds:offset,preferredTimescale:600))
                    try Task.checkCancellation()
                    guard media.hasActiveAuthorization else{throw SearchFailure.permission}
                    stream=media;pendingStream=nil;digest=media.digest;seconds=offset;duration=media.duration;restored=nil
                    message="HLS 已加载，请点击播放"
                    return
                }
                let loaded=try await VideoLoader(transport:transport).loadWithTrack(plan)
                guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                let bytes=loaded.data
                if let track=loaded.track{
                    let data=Data(track.utf8)
                    if let parsed=try? TimedText(data:data,format:.json){comments=parsed}
                    else if let parsed=try? TimedText(data:data,format:.xml){comments=parsed}
                    else if let parsed=try? TimedText(data:data,format:.vtt){captions=parsed}
                    else if let parsed=try? TimedText(data:data,format:.srt){captions=parsed}
                }
                try Task.checkCancellation()
                let url=FileManager.default.temporaryDirectory.appendingPathComponent("reader-video-"+UUID().uuidString+".mp4")
                temporary=url;try bytes.write(to:url,options:.atomic)
                let asset=AVURLAsset(url:url)
                let duration=try await asset.load(.duration).seconds
                let playable=try await asset.load(.isPlayable)
                let tracks=try await asset.loadTracks(withMediaType:.video)
                try Task.checkCancellation()
                guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                guard playable,!tracks.isEmpty,duration.isFinite,duration>0,duration<=86400 else{throw SearchFailure.invalidResponse}
                let hash=VideoPlan.digest(bytes)
                let offset=priorDigest==hash ? min(Double(prior),max(0,duration-0.05)):0
                player.replaceCurrentItem(with:AVPlayerItem(asset:asset))
                await player.seek(to:CMTime(seconds:offset,preferredTimescale:600))
                try Task.checkCancellation()
                guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                file=url;temporary=nil;digest=hash;seconds=offset;self.duration=duration;restored=nil;message="加载完成，请点击播放"
            }catch is CancellationError{message="已取消"}catch{message="视频加载失败或格式不支持"}
        }
    }
    private func save(){
        guard let baseline=current,let chapter,let digest,loaded else{return}
        let time=player.currentTime().seconds
        let offset=Int(max(0,time.isFinite ? min(86400,time):seconds))
        lastSaved=offset
        let value=ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:offset,contentDigest:digest)
        let previous=saves
        saves=Task{@MainActor in
            let expected:LibraryRecord
            if let previous{guard let result=await previous.value else{return nil};expected=result}else{expected=baseline}
            do{let updated=try await repository.updateReading(expected:expected,position:value,bookmark:nil);current=updated;return updated}
            catch{message="播放进度保存冲突";return nil}
        }
    }
}

private struct NativeVideoPlayer:UIViewControllerRepresentable{
    let player:AVPlayer
    @Binding var pipActive:Bool
    func makeCoordinator()->Coordinator{Coordinator(active:$pipActive)}
    func makeUIViewController(context:Context)->AVPlayerViewController{
        let controller=AVPlayerViewController()
        controller.player=player
        controller.allowsPictureInPicturePlayback=true
        controller.canStartPictureInPictureAutomaticallyFromInline=false
        controller.delegate=context.coordinator
        return controller
    }
    func updateUIViewController(_ controller:AVPlayerViewController,context:Context){
        if controller.player !== player{controller.player=player}
    }
    final class Coordinator:NSObject,AVPlayerViewControllerDelegate{
        var active:Binding<Bool>
        init(active:Binding<Bool>){self.active=active}
        func playerViewControllerWillStartPictureInPicture(_ playerViewController:AVPlayerViewController){active.wrappedValue=true}
        func playerViewControllerDidStopPictureInPicture(_ playerViewController:AVPlayerViewController){active.wrappedValue=false}
        func playerViewController(_ playerViewController:AVPlayerViewController,failedToStartPictureInPictureWithError error:Error){active.wrappedValue=false}
    }
}
