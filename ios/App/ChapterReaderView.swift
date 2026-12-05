// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore
import WebLoginCore
import ContentCore
import TypographyCore
import StorageCore
import CryptoKit
import CoreText

@MainActor struct ChapterReaderView:View {
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let initialIndex:Int
    let source:SourceDocument?
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    let repository:SourceRepository
    var resume:Bool=false
    @AppStorage("reader.preferences.v1") private var preferenceData=Data()
    @State private var preferences=ReadingPreferences()
    @State private var settings=false
    @State private var readerMenuVisible=false
    @State private var directory=false
    @State private var bookmarkSheet=false
    @State private var textToolsSheet=false
    @State private var dictionarySelection:String?
    @State private var autoReading=false
    @State private var preloadTask:Task<Void,Never>?
    @State private var annotationSheet=false
    @State private var archiveSheet=false
    @Environment(\.scenePhase) private var scenePhase
    @State private var bookmarkNote=""
    @State private var editingBookmark:UUID?
    @State private var editingNote=""
    @State private var noteEditor=false
    @State private var currentBook:LibraryRecord?
    @State private var saveTask:Task<LibraryRecord?,Never>?
    @State private var anchor=0
    @State private var expectedDigest:String?
    @State private var digest:String?
    @State private var saveError=""
    @State private var initialized=false
    @State private var position=0
    @State private var content:ChapterContent?
    @State private var originalContent:ChapterContent?
    @AppStorage("reader.cleanup.v1") private var cleanupData=Data()
    @State private var cleanup=CleanupPreferences()
    @State private var cleanupSheet=false
    @State private var reviewSheet=false
    @State private var imageSheet=false
    @State private var speechSheet=false
    @State private var work:Task<Void,Never>?
    @State private var confirming=false
    @State private var allowLogin=false
    @State private var allowScriptNetwork=false
    @State private var persistVariables=false
    @State private var refresh=false
    @State private var message=""
    @State private var pages:[PageSpan]=[]
    @State private var page=0
    @State private var size=CGSize.zero
    @State private var rendered:NSAttributedString?
    @Environment(\.colorScheme) private var scheme
    private var palette:(background:CGColor,foreground:CGColor){preferences.palette(dark:scheme == .dark)}
    private var chapter:ChapterRecord?{chapters.indices.contains(position) ? chapters[position]:nil}
    var body:some View{
        VStack(spacing:12){
            if let content,let rendered,pages.indices.contains(page){
                Text(content.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                GeometryReader{geo in
                    PageSurface(text:rendered,span:pages[page])
                        .onChange(of:geo.size,initial:true){_,value in updateSize(value)}
                        .contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration:0.45){
                            autoReading=false
                            dictionarySelection=(rendered.string as NSString).substring(with:pages[page].range)
                        }
                        .simultaneousGesture(SpatialTapGesture().onEnded{value in
                            performTap(preferences.controls.action(x:Double(value.location.x),y:Double(value.location.y),width:Double(geo.size.width),height:Double(geo.size.height)))
                        })
                        .gesture(DragGesture(minimumDistance:35).onEnded{value in
                            if value.translation.width < -35{turn(1)}
                            else if value.translation.width > 35{turn(-1)}
                        })
                }
                HStack{Spacer();Text("\(page+1) / \(pages.count)").font(.caption2).foregroundStyle(.secondary)}
            }else if content != nil {
                GeometryReader{geo in
                    Text(message.isEmpty ? "正在排版":message).frame(maxWidth:.infinity,maxHeight:.infinity)
                        .onChange(of:geo.size,initial:true){_,value in updateSize(value)}
                }
            }else{
                Spacer()
                Text(message.isEmpty ? "尚未加载正文":message).multilineTextAlignment(.center)
                Spacer()
            }
            if readerMenuVisible || content==nil{HStack{
                Button("上一章"){changeChapter(-1)}.disabled(position==0 || work != nil)
                Spacer()
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                else if !book.isLocalBook && source != nil{Button(content==nil ? "加载正文":"刷新正文"){refresh=content != nil;confirming=true}}else{Text(book.isLocalBook ? "本地阅读":"离线阅读").font(.caption)}
                Spacer()
                Button("下一章"){changeChapter(1)}.disabled(position+1>=chapters.count || work != nil)
            }}
            if readerMenuVisible && !message.isEmpty,content != nil{Text(message).font(.caption).foregroundStyle(Color(cgColor:palette.foreground))}
            if !saveError.isEmpty{Text(saveError).font(.caption).foregroundStyle(.red)}
        }.padding(CGFloat(preferences.validated.margin)).foregroundStyle(Color(cgColor:palette.foreground)).background(Color(cgColor:palette.background).ignoresSafeArea()).navigationTitle(chapter?.title ?? "阅读").navigationBarTitleDisplayMode(.inline)
        .toolbar(readerMenuVisible || content==nil ? .visible:.hidden,for:.navigationBar)
        .toolbar(.hidden,for:.tabBar)
        .safeAreaInset(edge:.bottom){if readerMenuVisible{HStack{
            Button("目录",systemImage:"list.bullet"){directory=true}
            Spacer();Button("听书",systemImage:"speaker.wave.2"){speechSheet=true}.disabled(content==nil)
            Spacer();Button("设置",systemImage:"gearshape"){settings=true}
            Spacer();Button("关闭",systemImage:"xmark"){readerMenuVisible=false}
        }.font(.caption).padding(12).background(.regularMaterial)}}
        .toolbar{ToolbarItem(placement:.topBarTrailing){Menu{
            Button("阅读设置",systemImage:"textformat.size"){settings=true}
            if source != nil{Toggle("允许 JS 规则访问同源网络",isOn:$allowScriptNetwork).disabled(work != nil)}
                Toggle("保存书源脚本变量",isOn:$persistVariables).disabled(work != nil)
            if let source,(try? LoginPolicy.session(for:source)) != nil{Toggle("使用此来源的登录会话",isOn:$allowLogin).disabled(work != nil)}
            ForEach(preferences.controls.menu,id:\.self){item in
                Button(menuTitle(item),systemImage:item.symbol){performMenu(item)}.disabled(!menuEnabled(item))
            }
        }label:{Image(systemName:"ellipsis.circle")}}}
        .sheet(isPresented:Binding(get:{dictionarySelection != nil},set:{if !$0{dictionarySelection=nil}})){if let dictionarySelection{OriginalReaderSelectionView(text:dictionarySelection)}}
        .sheet(isPresented:$settings){ReadingSettingsView(preferences:$preferences)}
        .sheet(isPresented:$archiveSheet){ReaderArchiveView(book:currentBook ?? book,currentText:content?.text,currentChapter:chapter,digest:digest,onRestore:{item in enqueue(position:nil,bookmark:.addAnnotation(item))},onBookmark:{item in enqueue(position:nil,bookmark:.add(item))})}
        .sheet(isPresented:$textToolsSheet){ReaderTextToolsView(book:book,chapters:chapters,repository:repository,onlineSource:source,transport:transport,cache:cache){target in jump(to:target)}}
        .sheet(isPresented:$annotationSheet){
            if let content,let chapter,let digest{
                ReaderAnnotationView(text:content.text,chapter:chapter,digest:digest,initialOffset:anchor,items:currentBook?.readingAnnotations ?? []){change in
                    enqueue(position:nil,bookmark:change)
                }
            }
        }
        .task(id:autoReading){
            guard autoReading else{return}
            while !Task.isCancelled{
                do{try await Task.sleep(nanoseconds:UInt64(preferences.controls.interval*1_000_000_000))}catch{return}
                guard autoReading,scenePhase == .active,!settings,!directory,!bookmarkSheet,!cleanupSheet,!reviewSheet,!imageSheet,!speechSheet,!textToolsSheet,!annotationSheet,!archiveSheet,dictionarySelection==nil,!confirming,work==nil,content != nil else{autoReading=false;return}
                if page+1<pages.count{turn(1)}
                else if preferences.controls.crossChapter,chapters.indices.contains(position+1){
                    let next=chapters[position+1]
                    do{
                        let saved:Bool
                        if book.isLocalBook{saved=try await repository.localChapterText(bookID:book.id,url:next.url) != nil}
                        else{saved=try await repository.offlineChapter(bookID:book.id,url:next.url) != nil}
                        guard saved,autoReading,!Task.isCancelled,work==nil else{autoReading=false;return}
                        jump(to:ReadingPosition(chapterURL:next.url,chapterIndex:next.index,chapterTitle:next.title,offset:0),keepAuto:true)
                    }catch{autoReading=false;return}
                }else{autoReading=false;return}
            }
        }
        .sheet(isPresented:$cleanupSheet){CleanupSettingsView(preferences:$cleanup)}
        .sheet(isPresented:$speechSheet){if let content{SpeechReaderView(text:content.text,start:anchor){offset in
            anchor=offset;page=Paginator.pageIndex(for:offset,in:pages)
            if let pos=currentPosition{enqueue(position:pos,bookmark:nil)}
        }}}
        .sheet(isPresented:$imageSheet){if let chapter{LocalImagesView(bookID:book.id,assets:chapter.localImageAssets,repository:repository)}}
        .sheet(isPresented:$reviewSheet){if let chapter,let source{ChapterReviewView(source:source,chapter:chapter,transport:transport)}}
        .sheet(isPresented:$directory){NavigationStack{List{
            Section("书签"){ForEach(currentBook?.readingBookmarks ?? []){item in
                Button{jump(to:item.position);directory=false}label:{VStack(alignment:.leading){Text(item.position.chapterTitle);Text(item.note.isEmpty ? "位置 \(item.position.offset)":item.note).font(.caption)}} .disabled(work != nil || !chapters.contains(where:{$0.url==item.position.chapterURL}))
                    .swipeActions{
                        Button("删除",role:.destructive){enqueue(position:nil,bookmark:.remove(item.id))}
                        Button("编辑备注"){editingBookmark=item.id;editingNote=item.note;noteEditor=true}.tint(.blue)
                    }
            }}
            Section("章节目录"){ForEach(chapters,id:\.url){item in Button(item.title){jump(to:ReadingPosition(chapterURL:item.url,chapterIndex:item.index,chapterTitle:item.title,offset:0));directory=false}.disabled(work != nil)}}
        }.navigationTitle("目录与书签").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){directory=false}}}
            .alert("编辑书签备注",isPresented:$noteEditor){
                TextField("备注",text:$editingNote)
                Button("保存"){if let id=editingBookmark{enqueue(position:nil,bookmark:.editNote(id,String(editingNote.prefix(200))))};editingBookmark=nil}
                Button("取消",role:.cancel){editingBookmark=nil}
            }
        }}
        .alert("添加书签",isPresented:$bookmarkSheet){TextField("备注（可选）",text:$bookmarkNote);Button("保存"){if let pos=currentPosition{enqueue(position:nil,bookmark:.add(ReadingBookmark(position:pos,note:String(bookmarkNote.prefix(200)))))}};Button("取消",role:.cancel){}}
        .confirmationDialog("访问该可信书源的正文？",isPresented:$confirming,titleVisibility:.visible){
            Button("加载静态规则"){loadNetwork()}
            Button("允许 JS 并加载"){loadNetwork(allowScript:true)}
        }message:{Text("仅访问已授权同源且拒绝明确标记的受限章节。独立 JS 源网络须另行开启，只使用匿名请求；不开放文件或 Cookie。")}
        .task{
            guard !initialized else{return};initialized=true
            preferences=ReadingPreferences.decode(preferenceData)
            cleanup=CleanupPreferences.decode(cleanupData)
            position=chapters.firstIndex(where:{$0.index==initialIndex}) ?? 0
            do{
                currentBook=try await repository.libraryBook(id:book.id)
                if resume,let saved=currentBook?.readingPosition{
                    if let index=chapters.firstIndex(where:{$0.url==saved.chapterURL}){
                        position=index;anchor=saved.offset;expectedDigest=saved.contentDigest
                    }else{
                        anchor=0;expectedDigest=nil;saveError="原章节地址已经变化，请核对目录"
                    }
                }else if resume,let saved=currentBook,let index=chapters.firstIndex(where:{$0.index==saved.chapterIndex}){
                    position=index;anchor=0
                }
            }catch{saveError="读取进度失败"}
            readCache()
        }
        .onChange(of:preferences){_,value in
            if let data=try? JSONEncoder().encode(value.validated){preferenceData=data}
            rebuild()
        }
        .onChange(of:cleanup){_,value in
            if let data=try? JSONEncoder().encode(value){cleanupData=data}
            applyCleanup()
        }
        .onChange(of:scheme){_,_ in rebuild()}
        .onChange(of:scenePhase){_,phase in if phase != .active{autoReading=false;preloadTask?.cancel()}}
        .onDisappear{autoReading=false;preloadTask?.cancel();work?.cancel()}
    }
    private func plan(allowScript:Bool=false,allowLogin:Bool=false)throws->ChapterContentPlan{
        guard let chapter,let source,let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw SearchFailure.invalidResponse}
        return try ChapterContentPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,allowScript:allowScript,allowLogin:allowLogin,allowScriptNetwork:allowScript && allowScriptNetwork,scriptStorage:allowScript && persistVariables ? repository.scriptStorage:nil),knownChapters:chapters)
    }
    private func readCache(){
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let cached:ChapterContent?
                if book.isLocalBook {
                    guard let chapter,let text=try await repository.localChapterText(bookID:book.id,url:chapter.url) else{throw SearchFailure.invalidResponse}
                    cached=ChapterContent(title:chapter.title,text:text)
                }else if let chapter,let saved=try await repository.offlineChapter(bookID:book.id,url:chapter.url){
                    cached=ChapterContent(title:saved.title,text:saved.text)
                }else if source != nil{
                    let plan=try plan(allowScript:true)
                    cached=try await ChapterLoader(transport:transport,cache:cache).cached(plan)
                }else{cached=nil}
                try Task.checkCancellation()
                originalContent=cached
                message=cached==nil ? (source==nil && !book.isLocalBook ? "该章节未下载，且书源不可用":"请确认后加载正文"):(book.isLocalBook ? "":"已读取本地缓存")
                applyCleanup()
            }catch{message=book.isLocalBook ? "本地章节读取失败":"当前章节规则暂不支持"}
        }
    }
    private func loadNetwork(allowScript:Bool=false){
        let force=refresh
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let loaded=try await ChapterLoader(transport:transport,cache:cache).load(plan(allowScript:allowScript,allowLogin:allowLogin),refresh:force)
                try Task.checkCancellation()
                originalContent=loaded
                message="";applyCleanup()
                if !allowScript && !allowLogin && !allowScriptNetwork && !persistVariables{preloadNext()}
            }catch is CancellationError{message="已取消"}catch{message="正文加载失败或规则暂不支持"}
        }
    }
    private func preloadNext(){
        preloadTask?.cancel()
        guard preferences.controls.shouldPreload,let source,chapters.indices.contains(position+1),
              let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{return}
        let next=chapters[position+1]
        guard next.fields["isVolume"] != .bool(true),next.fields["isVip"] != .bool(true),next.fields["isPay"] != .bool(true) else{return}
        preloadTask=Task{
            do{
                guard try await repository.offlineChapter(bookID:book.id,url:next.url)==nil else{return}
                let plan=try ChapterContentPlan(source:source,book:book,chapter:next,permission:SearchPermission(sourceID:source.id,origin:origin),knownChapters:chapters)
                _=try await ChapterLoader(transport:transport,cache:cache).load(plan)
            }catch{}
        }
    }
    private func changeChapter(_ delta:Int){
        guard chapters.indices.contains(position+delta),work==nil else{return}
        let target=chapters[position+delta]
        jump(to:ReadingPosition(chapterURL:target.url,chapterIndex:target.index,chapterTitle:target.title,offset:0))
    }
    private func updateSize(_ value:CGSize){
        guard value != size else{return}
        size=value;rebuild()
    }
    private func rebuild(){
        guard let content,size.width>=64,size.height>=64 else{return}
        let prefs=preferences.validated
        let text=Paginator.attributed(content.text,fontName:UIFont(name:prefs.resolvedFontName,size:CGFloat(prefs.fontSize)) == nil ? prefs.font.postScriptName:prefs.resolvedFontName,fontSize:CGFloat(prefs.fontSize),lineSpacing:CGFloat(prefs.lineSpacing),paragraphSpacing:CGFloat(prefs.paragraphSpacing),color:palette.foreground)
        do{
            let marked=NSMutableAttributedString(attributedString:text)
            if let chapter,let digest{
                let ns=content.text as NSString
                for item in currentBook?.readingAnnotations ?? [] where item.valid && item.position.chapterURL==chapter.url && item.position.contentDigest==digest{
                    let offset=item.position.offset
                    guard offset<=ns.length,item.length<=ns.length-offset else{continue}
                    let range=NSRange(location:offset,length:item.length)
                    guard ns.rangeOfComposedCharacterSequences(for:range)==range,ns.substring(with:range)==item.quote else{continue}
                    marked.addAttribute(NSAttributedString.Key(kCTUnderlineStyleAttributeName as String),value:CTUnderlineStyle.single.rawValue,range:range)
                    marked.addAttribute(NSAttributedString.Key(kCTUnderlineColorAttributeName as String),value:UIColor.systemOrange.cgColor,range:range)
                }
            }
            pages=try Paginator.pages(marked,size:size);rendered=marked
            page=Paginator.pageIndex(for:anchor,in:pages)
        }catch{pages=[];rendered=nil;message="当前窗口无法完成分页"}
    }
    private func turn(_ delta:Int){
        guard pages.indices.contains(page+delta) else{if delta != 0{changeChapter(delta)};return}
        page+=delta;anchor=pages[page].location
        if let pos=currentPosition{enqueue(position:pos,bookmark:nil)}
    }
    private var currentPosition:ReadingPosition?{
        guard let chapter,let digest,content != nil else{return nil}
        return ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:anchor,contentDigest:digest)
    }
    private func applyCleanup(){
        guard let originalContent else{return}
        do{content=try TextCleanup.apply(originalContent,preferences:cleanup,bookTitle:book.title,sourceName:source?.name ?? (book.isLocalEPUB ? "本地 EPUB":"本地 TXT"),sourceURL:book.origin ?? "")}
        catch{content=originalContent;message="净化失败，已显示原文"}
        acceptContent()
    }
    private func acceptContent(){
        guard let content else{return}
        let next=SHA256.hash(data:Data(content.text.utf8)).map{String(format:"%02x",$0)}.joined()
        if let old=expectedDigest ?? digest,old != next{anchor=0;message="正文已变化，从章节开头恢复"}
        digest=next;expectedDigest=nil
        let ns=content.text as NSString
        anchor=min(max(0,anchor),max(0,ns.length-1))
        if ns.length>0{anchor=ns.rangeOfComposedCharacterSequence(at:anchor).location}
        rebuild()
        if let pos=currentPosition{enqueue(position:pos,bookmark:nil)}
    }
    private func menuTitle(_ item:ReaderMenuAction)->String{
        if item == .autoPage{return autoReading ? "停止自动翻页":"自动翻页（\(Int(preferences.controls.interval)) 秒）"}
        return item.title
    }
    private func menuEnabled(_ item:ReaderMenuAction)->Bool{
        guard work==nil else{return false}
        switch item{
        case .speech,.autoPage:return content != nil
        case .cleanup,.directory:return true
        case .reviews:return chapter != nil && source != nil && !book.isLocalBook
        case .images:return !(chapter?.localImageAssets.isEmpty ?? true)
        case .bookmark:return currentPosition != nil && currentBook != nil
        case .search:return book.isTextBook
        case .annotation:return content != nil && currentBook != nil
        case .archives:return (currentBook ?? book).fields["readerArchivedBookmarks"] != nil || (currentBook ?? book).fields["readerArchivedAnnotations"] != nil
        }
    }
    private func performMenu(_ item:ReaderMenuAction){
        guard menuEnabled(item) else{return}
        if item != .autoPage{autoReading=false}
        switch item{
        case .speech:speechSheet=true
        case .cleanup:cleanupSheet=true
        case .reviews:reviewSheet=true
        case .images:imageSheet=true
        case .directory:directory=true
        case .bookmark:bookmarkNote="";bookmarkSheet=true
        case .search:textToolsSheet=true
        case .annotation:annotationSheet=true
        case .autoPage:autoReading.toggle()
        case .archives:archiveSheet=true
        }
    }
    private func performTap(_ action:ReaderTapAction){
        guard work==nil else{return}
        switch action{
        case .none:break
        case .previousPage:turn(-1)
        case .nextPage:turn(1)
        case .previousChapter:changeChapter(-1)
        case .nextChapter:changeChapter(1)
        case .settings:autoReading=false;readerMenuVisible.toggle()
        case .directory:autoReading=false;directory=true
        }
    }
    private func jump(to target:ReadingPosition,keepAuto:Bool=false){
        guard work==nil,let index=chapters.firstIndex(where:{$0.url==target.chapterURL}) else{return}
        preloadTask?.cancel()
        if !keepAuto{autoReading=false}
        position=index;content=nil;originalContent=nil;pages=[];rendered=nil;page=0;anchor=target.offset;expectedDigest=target.contentDigest;digest=nil;message="";readCache()
    }
    private func enqueue(position:ReadingPosition?,bookmark:BookmarkChange?){
        guard let baseline=currentBook else{return}
        let previous=saveTask
        saveTask=Task{@MainActor in
            let expected:LibraryRecord
            if let previous{guard let value=await previous.value else{return nil};expected=value}else{expected=baseline}
            do{
                let updated=try await repository.updateReading(expected:expected,position:position,bookmark:bookmark)
                currentBook=updated;saveError=""
                if let bookmark{
                    switch bookmark{
                    case .addAnnotation,.removeAnnotation,.editAnnotation:rebuild()
                    default:break
                    }
                }
                return updated
            }catch{saveError="进度或书签保存冲突，请重新打开阅读器";return nil}
        }
    }
}
private struct PageSurface:UIViewRepresentable{
    let text:NSAttributedString
    let span:PageSpan
    func makeUIView(context:Context)->CoreTextPageView{CoreTextPageView()}
    func updateUIView(_ view:CoreTextPageView,context:Context){
        view.text=text;view.span=span;view.setNeedsDisplay()
    }
}
private final class CoreTextPageView:UIView{
    var text:NSAttributedString?
    var span:PageSpan?
    override init(frame:CGRect){
        super.init(frame:frame)
        backgroundColor = .clear;isOpaque=false;contentMode = .redraw
        isAccessibilityElement=true
    }
    required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
    override var accessibilityLabel:String? {
        get{guard let text,let span else{return nil};return (text.string as NSString).substring(with:span.range)}
        set{}
    }
    override func draw(_ rect:CGRect){
        guard let context=UIGraphicsGetCurrentContext(),let text,let span else{return}
        context.saveGState();defer{context.restoreGState()}
        context.textMatrix = .identity
        context.translateBy(x:0,y:bounds.height);context.scaleBy(x:1,y:-1)
        Paginator.draw(text,span:span,in:context,size:bounds.size)
    }
}
