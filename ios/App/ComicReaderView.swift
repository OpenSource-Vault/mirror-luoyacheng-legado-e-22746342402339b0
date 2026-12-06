// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore
import ComicCore
import StorageCore

@MainActor struct ComicReaderView:View{
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let initialIndex:Int
    let source:SourceDocument
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    var resume=false
    @State private var position=0
    @State private var images:[Data]=[]
    @State private var total=0
    @State private var page=0
    @State private var visiblePage:Int?
    @State private var initialized=false
    @State private var current:LibraryRecord?
    @State private var restored:ReadingPosition?
    @State private var digest:String?
    @State private var saves:Task<LibraryRecord?,Never>?
    @State private var lastSaved:Int?
    @State private var vertical=true
    @State private var zoom=1.0
    @State private var work:Task<Void,Never>?
    @State private var confirm=false
    @State private var cdnAddress=""
    @State private var cdnSheet=false
    @State private var clearConfirm=false
    @State private var status=""
    @State private var cache=ComicCache.shared
    private var chapter:ChapterRecord?{chapters.indices.contains(position) ? chapters[position]:nil}
    var body:some View{
        VStack(spacing:8){
            Picker("阅读方式",selection:$vertical){Text("纵向滚动").tag(true);Text("横向翻页").tag(false)}.pickerStyle(.segmented).padding(.horizontal)
            HStack{Image(systemName:"magnifyingglass");Slider(value:$zoom,in:1...3,step:0.25);Text("\(zoom.formatted())×").font(.caption);Button("重置"){zoom=1}}.padding(.horizontal)
            Button(cdnAddress.isEmpty ? "设置可选图片 CDN":"图片 CDN 已设置"){cdnSheet=true}.font(.caption).disabled(work != nil)
            if total>0{ProgressView(value:Double(images.count),total:Double(total)).padding(.horizontal)}
            reader
            Text(status).font(.caption).foregroundStyle(.secondary)
            HStack{
                Button("上一章"){change(-1)}.disabled(position==0 || work != nil)
                Spacer()
                if work != nil{Button("暂停",role:.cancel){work?.cancel()}}
                else{Button(images.isEmpty ? "加载漫画":"重新加载"){confirm=true}}
                Spacer()
                Button("下一章"){change(1)}.disabled(position+1>=chapters.count || work != nil)
            }.padding()
        }.navigationTitle(chapter?.title ?? "漫画").navigationBarTitleDisplayMode(.inline)
        .toolbar{ToolbarItem(placement:.topBarTrailing){Button("清除漫画缓存"){clearConfirm=true}.disabled(work != nil)}}
        .confirmationDialog("访问可信漫画书源？",isPresented:$confirm,titleVisibility:.visible){Button("加载"){load()};Button("允许 POST 并加载"){load(allowPOST:true)}}message:{Text("读取同源 HTTPS 图片及手动指定的匿名 CDN，单章最多40页，每张响应512 KiB。不执行脚本或访问标记付费章节。")}
        .sheet(isPresented:$cdnSheet){NavigationStack{Form{TextField("https://cdn.example.com",text:$cdnAddress).textInputAutocapitalization(.never).autocorrectionDisabled();Text("仅允许明确指定的 HTTPS 图片主机，不转发书源 Cookie、授权头或其他凭据；留空关闭。").font(.caption);Button("完成"){cdnSheet=false}}.navigationTitle("图片 CDN")}}
        .confirmationDialog("清除漫画临时缓存？",isPresented:$clearConfirm,titleVisibility:.visible){Button("清除",role:.destructive){Task{do{try await cache.clear();status="漫画缓存已清除"}catch{status="清除失败"}}}}
        .task{
            guard !initialized else{return};initialized=true
            position=chapters.firstIndex(where:{$0.index==initialIndex}) ?? 0
            current=try? await repository.libraryBook(id:book.id)
            if resume,let saved=current?.readingPosition,let index=chapters.firstIndex(where:{$0.url==saved.chapterURL && $0.fields["isVolume"] != .bool(true)}){
                position=index;restored=saved
            }
        }
        .onChange(of:page){_,value in if !vertical{save(value)}}
        .onChange(of:visiblePage){_,value in if vertical,let value{page=value;save(value)}}
        .onChange(of:vertical){_,value in if value{visiblePage=page}else if let visiblePage{page=visiblePage}}
        .onDisappear{work?.cancel();save(page)}
    }
    @ViewBuilder private var reader:some View{
        if images.isEmpty{
            ContentUnavailableView("尚未加载图片",systemImage:"photo.on.rectangle",description:Text("确认书源后加载本章"))
        }else if vertical{
            ScrollView{
                LazyVStack(spacing:4){ForEach(images.indices,id:\.self){index in imageView(images[index]).id(index)}}.scrollTargetLayout()
            }.scrollPosition(id:$visiblePage,anchor:.top)
        }else{
            TabView(selection:$page){ForEach(images.indices,id:\.self){index in imageView(images[index]).tag(index)}}.tabViewStyle(.page(indexDisplayMode:.automatic))
            Text("\(page+1) / \(images.count)").font(.caption)
        }
    }
    @ViewBuilder private func imageView(_ data:Data)->some View{
        if let image=UIImage(data:data){
            if zoom>1{
                ScrollView(.horizontal){Image(uiImage:image).resizable().scaledToFit().containerRelativeFrame(.horizontal){length,_ in length*zoom}}
            }else{Image(uiImage:image).resizable().scaledToFit().frame(maxWidth:.infinity)}
        }
        else{Text("图片无法显示")}
    }
    private func change(_ delta:Int){
        guard work==nil else{return}
        var target=position+delta
        while chapters.indices.contains(target),chapters[target].fields["isVolume"] == .bool(true){target+=delta}
        guard chapters.indices.contains(target) else{return}
        save(page);digest=nil;lastSaved=nil;restored=nil
        position=target;images=[];page=0;visiblePage=nil;total=0;zoom=1;status=""
    }
    private func save(_ value:Int){
        guard let baseline=current,let chapter,let digest,images.indices.contains(value),lastSaved != value else{return}
        lastSaved=value
        let reading=ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:value,contentDigest:digest)
        let previous=saves
        saves=Task{@MainActor in
            let expected:LibraryRecord
            if let previous{guard let updated=await previous.value else{return nil};expected=updated}else{expected=baseline}
            do{let updated=try await repository.updateReading(expected:expected,position:reading,bookmark:nil);current=updated;return updated}
            catch{status="阅读进度保存冲突，请重新进入";return nil}
        }
    }
    private func load(allowPOST:Bool=false){
        guard work==nil,let chapter else{return}
        let prior=restored ?? digest.map{ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:page,contentDigest:$0)}
        digest=nil;lastSaved=nil;images=[];page=0;visiblePage=nil;total=0;status="读取图片列表"
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let raw=cdnAddress.trimmingCharacters(in:.whitespacesAndNewlines)
                let cdn:URL?
                if raw.isEmpty{cdn=nil}else{guard let url=URL(string:raw),HTTPSOrigin(url) != nil else{throw SearchFailure.permission};cdn=url}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:allowPOST,purpose:.detail,approvedImageCDN:cdn.flatMap{HTTPSOrigin($0)})
                let plan=try ComicPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,allowPOST:allowPOST,authorization:lease),approvedCDN:cdn)
                let loader=ComicLoader(transport:transport,cache:cache)
                let urls=try await loader.manifest(plan);total=urls.count
                var bytes=0
                for url in urls{
                    try Task.checkCancellation()
                    let data=try await loader.page(url,plan:plan)
                    try Task.checkCancellation()
                    guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                    bytes+=data.count
                    guard bytes<=16*1024*1024 else{throw SearchFailure.limit}
                    images.append(data);status="已加载 \(images.count)/\(total)"
                }
                let hash=try plan.manifestDigest(urls)
                let target=ComicPlan.restoredPage(prior,chapter:chapter,digest:hash,count:urls.count)
                page=target;visiblePage=target;restored=nil;digest=hash;save(target)
                status="加载完成 · 第 \(target+1) 页"
            }catch is CancellationError{status="已暂停，保留已加载图片"}
            catch{status="加载中止：图片或书源规则不支持，或超过限制"}
        }
    }
}
