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
import LocalBookCore

@MainActor struct ChapterReaderView:View {
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let initialIndex:Int
    let source:SourceDocument?
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    let repository:SourceRepository
    var resume:Bool=false
    var initialPermission:SearchPermission?=nil
    var onSwitched:((LibraryRecord,[ChapterRecord],SourceDocument,SearchPermission)->Void)?=nil
    var onRechapter:((LibraryRecord,[ChapterRecord])->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @State private var rechapterSheet=false
    @State private var switchSheet=false
    @State private var switchSources:[SourceDocument]=[]
    @State private var editingContent=false
    @State private var originalAvailable=true
    @State private var inlineSelection=false
    @State private var selectionRange=NSRange(location:0,length:0)
    @State private var selectionPoint:CGPoint?
    @State private var selectionSpan:NSRange?
    @State private var selectionDrag:CGPoint?
    @State private var copiedSelection=false
    #if DEBUG && targetEnvironment(simulator)
    @State private var clipboardCheck=""
    #endif
    @State private var lookupWord=""
    @State private var lookupSheet=false
    @State private var selectedNote=""
    @State private var epubPreview=false
    @State private var noteSelection=false
    @State private var selectedExcerpt:NSRange?
    @State private var selectedCleanup=false
    @State private var selectionReplacement=""
    @AppStorage("reader.ccssne.replaceEnabled") private var replaceEnabled=true
    @AppStorage("reader.ccssne.removeDuplicateTitle") private var removeDuplicateTitle=false
    @AppStorage("reader.preferences.v1") private var preferenceData=Data()
    @State private var preferences=ReadingPreferences()
    @State private var settings=false
    @State private var readerMenuVisible=false
    @State private var interfaceSheet=false
    @State private var settingsRoute:ReaderLayoutRoute?
    @State private var layoutUpdate:Task<Void,Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var brightnessSheet=false
    @State private var sourceAdvancedSheet=false
    @State private var cacheSheet=false
    @State private var directoryTab=0
    @State private var directoryReverse=false
    @State private var directoryQuery=""
    @AppStorage("reader.brightness") private var readerBrightness:Double=1
    @State private var turningForward=true
    @State private var openAtLastPage=false
    @State private var contentRevision=UUID()
    @State private var bookAnimation:OriginalPageAnimation?
    @State private var autoPanel=false
    @State private var grantedNetwork=false
    @State private var grantedPOST=false
    @State private var readerLease:SourceAuthorizationLease?
    @State private var grantedScript=false
    @State private var directory=false
    @State private var bookmarkSheet=false
    @State private var textToolsSheet=false
    @State private var dictionarySelection:String?
    @State private var autoReading=false
    @State private var preloadTask:Task<Void,Never>?
    @State private var annotationSheet=false
    @State private var archiveSheet=false
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("reader.history.enabled") private var historyEnabled=true
    @State private var acceptTurnAfter:TimeInterval=0
    @State private var readingClockID:UUID?
    @State private var readingClock=ReaderActivityClock()
    @State private var historyWriteTask:Task<Void,Never>?
    private var shouldTrackHistory:Bool{
        guard historyEnabled,scenePhase == .active,content != nil,rendered != nil,
              pages.indices.contains(page),work==nil else{return false}
        guard !readerMenuVisible,!interfaceSheet,!directory,!settings,!cacheSheet,!textToolsSheet,!epubPreview,
              !speechSheet,!lookupSheet,!annotationSheet,!archiveSheet,!switchSheet,!editingContent,
              !brightnessSheet,!sourceAdvancedSheet,!bookmarkSheet,!cleanupSheet,!reviewSheet,
              !imageSheet,!autoPanel,!rechapterSheet,!inlineSelection,!noteSelection,!selectedCleanup,
              dictionarySelection==nil,!confirming else{return false}
        return true
    }
    @State private var bookmarkNote=""
    @State private var editingBookmark:UUID?
    @State private var editingNote=""
    @State private var noteEditor=false
    @State private var currentBook:LibraryRecord?
    @State private var saveTask:Task<LibraryRecord?,Never>?
    @State private var anchor=0
    @State private var scrollLineOffset:Int?
    @State private var scrollReturns=ScrollChapterHistory()
    @State private var expectedDigest:String?
    @State private var expectedParagraph:String?
    @State private var digest:String?
    @State private var saveError=""
    @State private var initialized=false
    @State private var position=0
    @State private var content:ChapterContent?
    @State private var originalContent:ChapterContent?
    @AppStorage("reader.cleanup.v1") private var cleanupData=Data()
    @State private var cleanup=CleanupPreferences()
    @State private var cleanupSheet=false
    @AppStorage("reader.comments.hidden") private var commentsHidden=false
    @State private var reviewSheet=false
    @State private var reviewParagraph:Int?
    @State private var reviewAvailability:ReviewAvailability?
    @State private var reviewMatches:[ReviewParagraphMatcher.Match]=[]
    @State private var imageSheet=false
    @State private var speechSheet=false
    @State private var work:Task<Void,Never>?
    @State private var confirming=false
    @State private var allowPOST=true
    @State private var allowLogin=false
    @State private var allowScriptNetwork=false
    @State private var persistVariables=false
    @State private var refresh=false
    @State private var message=""
    @State private var pages:[PageSpan]=[]
    @State private var page=0
    @State private var size=CGSize.zero
    @State private var rendered:NSAttributedString?
    @State private var scrollText:NSAttributedString?
    @Environment(\.colorScheme) private var scheme
    private var palette:(background:CGColor,foreground:CGColor){preferences.palette(dark:scheme == .dark)}
    private var layout:OriginalReaderLayout {
        var result = preferences.layout
        if let bookAnimation { result.animation = bookAnimation }
        return result
    }
    private var chapter:ChapterRecord?{chapters.indices.contains(position) ? chapters[position]:nil}
    var body:some View{
        let toolbarLayer = AnyView(readerToolbar(readerCanvas))
        let layer0 = AnyView(navigationSheets(toolbarLayer))
        let layer1 = AnyView(selectionSheets(layer0))
        let layer2 = AnyView(settingsSheets(layer1))
        let layer3 = AnyView(readerToolSheets(layer2))
        let layer4 = AnyView(automaticReading(layer3))
        let layer5 = AnyView(contentSheets(layer4))
        let layer6 = AnyView(directorySheet(layer5))
        let layer7 = AnyView(bookmarkAndAccess(layer6))
        let layer8 = AnyView(initializeReader(layer7))
        let layer9 = AnyView(layoutObservers(layer8))
        let layer10 = AnyView(cleanupObservers(layer9))
        return layer10
    }
    private var readerCanvas:some View{
        VStack(spacing:12){
            if content != nil,let rendered,pages.indices.contains(page){
                if layout.headerVisible{tipBar(header:true)}
                GeometryReader{geo in
                    readerPage(rendered:rendered,viewport:geo.size)
                        .overlay(alignment:.topLeading){if !commentsHidden,!readerMenuVisible,!interfaceSheet,!inlineSelection,layout.animation != .scroll,layout.animation != .simulation{reviewBadges(rendered:rendered,viewport:geo.size)}}
                        .clipped().onChange(of:geo.size,initial:true){_,value in updateSize(value)}

                }
                if layout.footerVisible{tipBar(header:false)}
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
            if content==nil{HStack{
                Button("上一章"){changeChapter(-1)}.disabled(position==0 || work != nil)
                Spacer()
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                else if !book.isLocalBook && source != nil{Button(content==nil ? "重试":"刷新正文"){refresh=content != nil;authorizeReading(allowScript:true,allowPOST:allowPOST)}}else{Text(book.isLocalBook ? "本地阅读":"离线阅读").font(.caption)}
                Spacer()
                Button("下一章"){changeChapter(1)}.disabled(position+1>=chapters.count || work != nil)
            }}
            if !saveError.isEmpty{Text(saveError).font(.caption).foregroundStyle(.red)}
        }.padding(EdgeInsets(top:CGFloat(layout.top),leading:CGFloat(layout.left),bottom:CGFloat(layout.bottom),trailing:CGFloat(layout.right))).foregroundStyle(Color(cgColor:palette.foreground)).background{GeometryReader{geo in ZStack{Color(cgColor:palette.background);if let asset=preferences.backgroundAsset{Image(asset).resizable().scaledToFill().frame(width:geo.size.width,height:geo.size.height).clipped().opacity(preferences.backgroundOpacity)}}}.ignoresSafeArea()}.navigationTitle(chapter?.title ?? "阅读")
        .toolbar(.hidden,for:.navigationBar)
        .toolbar(.hidden,for:.tabBar)
        .statusBarHidden(layout.hideStatusBar)
        .persistentSystemOverlays(layout.hideStatusBar ? .hidden:.automatic)
        .overlay{if readerBrightness<1{Color.black.opacity((1-readerBrightness)*0.7).ignoresSafeArea().allowsHitTesting(false)}}
        .overlay(alignment:.bottom){if inlineSelection{selectionMenu}else if readerMenuVisible && !interfaceSheet{originalReadMenu}}
        .overlay {
            if interfaceSheet { liveLayoutPanel.transition(.opacity) }
        }
        .animation(reduceMotion ? nil : Animation.smooth(duration:0.3),value:interfaceSheet)
        .animation(reduceMotion ? nil : Animation.smooth(duration:0.25),value:readerMenuVisible)
    }
    private var liveLayoutPanel:ReaderLiveLayoutPanel {
        ReaderLiveLayoutPanel(preferences:$preferences,conversion:$cleanup.conversion,
                              cleanup:$cleanup,replaceEnabled:$replaceEnabled,removeDuplicateTitle:$removeDuplicateTitle,
                              brightness:$readerBrightness,onClose:{ interfaceSheet=false },
                              canSetBookAnimation:currentBook != nil,bookAnimation:bookAnimation,
                              changeBookAnimation:{ value in setBookAnimation(value) },initialRoute:settingsRoute,
                              onImages:!(chapter?.localImageAssets.isEmpty ?? true) ? {interfaceSheet=false;imageSheet=true}:nil)
    }
    @ViewBuilder private func readerPage(rendered:NSAttributedString,viewport:CGSize)->some View{
        if layout.animation == .scroll{
            OriginalContinuousReader(text:scrollText ?? continuousText(rendered),anchor:anchor,lineOffset:scrollLineOffset,revision:contentRevision,onPosition:recordScrollPosition,onBoundary:{delta in changeChapter(delta,lastPage:delta<0,scrollBoundary:true)},onMenu:{readerMenuVisible.toggle();autoReading=false},onSelect:{beginSelection()},selection:$selectionRange,selecting:inlineSelection,allowsSelection:layout.selectText)
                .id(chapter?.url)
        }else if layout.animation == .simulation,inlineSelection{
            selectionLayer(rendered)
        }else if layout.animation == .simulation{
            OriginalCurlReader(text:rendered,spans:pages,page:page,revision:contentRevision,background:UIColor(cgColor:palette.background),asset:preferences.backgroundAsset,opacity:preferences.backgroundOpacity,onPage:recordCurlPage,onTap:{point in performTap(preferences.controls.action(x:Double(point.x),y:Double(point.y),width:Double(viewport.width),height:Double(viewport.height)))},onSelect:{beginSelection(at:$0)})
                .id(chapter?.url)
        }else{
            pagedSurface(rendered:rendered)
                .contentShape(Rectangle())
                .simultaneousGesture(SpatialTapGesture().onEnded{value in
                    guard !inlineSelection else{return}
                    performTap(preferences.controls.action(x:Double(value.location.x),y:Double(value.location.y),width:Double(viewport.width),height:Double(viewport.height)))
                })
                .gesture(DragGesture(minimumDistance:CGFloat(layout.touchSlop)).onEnded{value in
                    guard !inlineSelection,!readerMenuVisible,!interfaceSheet,preferences.controls.allowSwipe else{return}
                    let direction=preferences.controls.rightToLeft ? -1:1
                    if value.translation.width < -CGFloat(layout.touchSlop){turn(direction)}
                    else if value.translation.width > CGFloat(layout.touchSlop){turn(-direction)}
                })
                // Retain the original touch receiver while the finger is down.
                // Only its drawing is suppressed. Further touches go to TextKit.
                .overlay{if inlineSelection{selectionLayer(rendered)}}
        }
    }
    @ViewBuilder private func selectionLayer(_ rendered:NSAttributedString)->some View {
        if let span=selectionSpan,NSMaxRange(span)<=rendered.length {
            // Use UIKit attributes, never CTParagraphStyle, in UITextView.
            OriginalInlineSelection(text:selectionText(rendered,span:span),
                                    selection:$selectionRange,initialPoint:selectionPoint,dragPoint:selectionDrag)
        }
    }
    private func selectionText(_ rendered:NSAttributedString,span:NSRange)->NSAttributedString{
        let chapter=scrollText ?? continuousText(rendered)
        let fragment=chapter.attributedSubstring(from:span)
        // A page break within a paragraph is not a new first line. Keep the
        // same UTF-16 offsets and indentation as the Core Text page above it.
        guard span.location>0,span.length>0,
              (chapter.string as NSString).paragraphRange(for:NSRange(location:span.location,length:1)).location<span.location,
              let style=fragment.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle,
              let continued=style.mutableCopy() as? NSMutableParagraphStyle else{return fragment}
        continued.firstLineHeadIndent=continued.headIndent
        let result=NSMutableAttributedString(attributedString:fragment)
        let first=(result.string as NSString).paragraphRange(for:NSRange(location:0,length:1))
        result.addAttribute(.paragraphStyle,value:continued,range:first)
        return result
    }
    private func extendSelection(_ point:CGPoint){
        if inlineSelection { selectionDrag=point }
    }
    @ViewBuilder private func pagedSurface(rendered:NSAttributedString)->some View{
        if layout.animation.usesPageEffect{
            ReaderPageTurnSurface(text:rendered,span:pages[page],page:page,revision:contentRevision,
                                  effect:layout.animation,forward:turningForward,duration:preferences.controls.animationSeconds,
                                  reduceMotion:reduceMotion,background:UIColor(cgColor:palette.background),
                                  asset:preferences.backgroundAsset,backgroundOpacity:preferences.backgroundOpacity,
                                  onSelect:{beginSelection(at:$0)},onDrag:extendSelection,selecting:inlineSelection)
        }else{
            PageSurface(text:rendered,span:pages[page],onSelect:{beginSelection(at:$0)},onDrag:extendSelection,selecting:inlineSelection)
                .id(page).transition(pageTransition)
        }
    }
    private func loadReviewMatches()async{
        reviewMatches=[]
        reviewAvailability=nil
        guard !commentsHidden,!book.isLocalBook,let chapter,let source,let content,let digest,
              case .object(let rules)=source.fields["ruleReview"],
              let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{return}
        do{
            guard try await repository.load().contains(source), !Task.isCancelled else{return}
            let available = ReviewAvailability(source:source,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin))
            guard available.available else { return }
            reviewAvailability = available
            guard available.threads, let rule=rules["summaryParagraphTextRule"]?.string, !rule.isEmpty else { return }
            let lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail)
            let plan=try ChapterReviewSummaryPlan(source:source,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,authorization:lease))
            let values=try await plan.load(using:transport)
            try Task.checkCancellation()
            guard self.chapter?.url==chapter.url,self.digest==digest,!commentsHidden else{return}
            reviewMatches=ReviewParagraphMatcher.matches(values,in:content.text)
        }catch{}
    }
    private struct PositionedReview:Identifiable{
        let summary:ReviewParagraphSummary
        let point:CGPoint
        var id:Int{summary.index}
    }
    private func badgePositions(rendered:NSAttributedString,viewport:CGSize)->[PositionedReview]{
        guard !reviewMatches.isEmpty,pages.indices.contains(page),viewport.width>64,viewport.height>64 else{return []}
        let span=pages[page],setter=CTFramesetterCreateWithAttributedString(rendered)
        let frame=CTFramesetterCreateFrame(setter,CFRange(location:span.location,length:span.length),CGPath(rect:CGRect(origin:.zero,size:viewport),transform:nil),nil)
        let lines=CTFrameGetLines(frame) as! [CTLine]
        var origins=[CGPoint](repeating:.zero,count:lines.count)
        guard !lines.isEmpty else{return []}
        CTFrameGetLineOrigins(frame,CFRange(location:0,length:0),&origins)
        var result:[PositionedReview]=[]
        for match in reviewMatches{
            let end=NSMaxRange(match.range)
            guard end>span.location,end<=NSMaxRange(span.range),let i=lines.firstIndex(where:{let range=CTLineGetStringRange($0);return end>range.location && end<=range.location+range.length}) else{continue}
            let x=origins[i].x+CTLineGetOffsetForStringIndex(lines[i],end,nil)
            let y=viewport.height-origins[i].y-6
            // Do not cover text or change pagination to fit a badge.
            guard x>=0,x+50<=viewport.width,y>=13,y<=viewport.height-13 else{continue}
            result.append(PositionedReview(summary:match.summary,point:CGPoint(x:x+25,y:y)))
        }
        return result
    }
    private func reviewBadges(rendered:NSAttributedString,viewport:CGSize)->some View{
        ZStack(alignment:.topLeading){
            ForEach(badgePositions(rendered:rendered,viewport:viewport)){item in
                Button{reviewParagraph=item.summary.index;reviewSheet=true}label:{
                    ReaderCommentBadge(count:item.summary.count>99 ? "99+":String(item.summary.count)).scaleEffect(0.82)
                }.buttonStyle(.plain).position(item.point).accessibilityLabel("段落评论 \(item.summary.count) 条")
            }
        }
    }
    private func beginSelection(at point:CGPoint?=nil){
        guard layout.selectText,work==nil else{return}
        autoReading=false;readerMenuVisible=false;copiedSelection=false
        if !inlineSelection{
            guard let rendered,pages.indices.contains(page) else{return}
            selectionSpan = layout.animation == .scroll ? NSRange(location:0,length:rendered.length):pages[page].range
            selectionRange=NSRange(location:0,length:0);selectionPoint=point;selectionDrag=nil
        }
        inlineSelection=true
    }
    private func endSelection(){
        inlineSelection=false;selectionRange=NSRange(location:0,length:0);selectionPoint=nil;selectionDrag=nil;selectionSpan=nil;copiedSelection=false
    }
    private func openReaderSettings(_ route:ReaderLayoutRoute?=nil){
        autoReading=false;endSelection();readerMenuVisible=false;settingsRoute=route;interfaceSheet=true
    }
    private func recordCurlPage(_ next:Int){
        guard work==nil,!inlineSelection,pages.indices.contains(next),next != page else{return}
        turningForward=next>page;page=next;scrollLineOffset=nil;anchor=pages[next].location
        if let pos=currentPosition{enqueue(position:pos,bookmark:nil)}
    }
    private func recordScrollPosition(_ offset:Int,_ shift:Int?){
        guard work==nil,!inlineSelection,let content else{return}
        let ns=content.text as NSString;guard ns.length>0 else{return}
        let next=ns.rangeOfComposedCharacterSequence(at:min(max(0,offset),ns.length-1)).location
        guard anchor != next || scrollLineOffset != shift else{return}
        scrollLineOffset=shift
        anchor=next;page=Paginator.pageIndex(for:next,in:pages)
        if let pos=currentPosition{enqueue(position:pos,bookmark:nil)}
    }
    private func continuousText(_ rendered:NSAttributedString)->NSAttributedString{
        let prefs=preferences.validated
        let font=UIFont(name:prefs.resolvedFontName,size:CGFloat(prefs.fontSize)) ?? UIFont.systemFont(ofSize:CGFloat(prefs.fontSize))
        let style=NSMutableParagraphStyle();style.lineSpacing=CGFloat(prefs.lineSpacing);style.paragraphSpacing=CGFloat(prefs.paragraphSpacing);style.firstLineHeadIndent=CGFloat(layout.indent*prefs.fontSize);style.alignment=layout.justify ? .justified:.natural
        let value=NSMutableAttributedString(string:rendered.string,attributes:[.font:font,.foregroundColor:UIColor(cgColor:palette.foreground),.paragraphStyle:style,.kern:CGFloat(layout.letterSpacing)])
        let range=NSRange(location:0,length:rendered.length)
        if layout.underline{value.addAttribute(.underlineStyle,value:NSUnderlineStyle.single.rawValue,range:range)}
        rendered.enumerateAttribute(NSAttributedString.Key(kCTUnderlineColorAttributeName as String),in:range){color,part,_ in
            if color != nil{value.addAttribute(.underlineStyle,value:NSUnderlineStyle.single.rawValue,range:part);value.addAttribute(.underlineColor,value:UIColor.systemOrange,range:part)}
        }
        return value
    }
    private func readerToolbar<V:View>(_ view:V)->some View{
        view.overlay(alignment:.top){
            if (readerMenuVisible || content==nil) && !interfaceSheet{
                HStack(spacing:4){
                    Button{dismiss()}label:{readerHeaderAction("chevron.left")}
                        .accessibilityLabel("返回").accessibilityIdentifier("reader.close")
                    VStack(alignment:.leading,spacing:3){
                        Text(book.title).font(.headline).lineLimit(1)
                        if let source{
                            Button{prepareSwitch()}label:{Text(source.name).font(.caption).lineLimit(1)}
                                .accessibilityLabel("书源："+source.name).disabled(onSwitched==nil || work != nil)
                        }else{Text(chapter?.title ?? "本地阅读").font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    if source != nil{
                        Button{refresh=true;authorizeReading(allowScript:true,allowPOST:true)}label:{readerHeaderAction("arrow.clockwise")}
                            .accessibilityLabel("刷新正文").disabled(work != nil)
                        Button{cacheSheet=true}label:{readerHeaderAction("arrow.down.to.line")}
                            .accessibilityLabel("离线下载").disabled(work != nil || !book.isTextBook)
                    }
                    ReaderAnchoredMenu(title:"更多",symbol:"ellipsis",width:292){
                        ForEach(preferences.controls.menu.filter{[ReaderMenuAction.search,.autoPage,.bookmark,.cleanup,.reviews].contains($0)},id:\.self){item in
                            if item != .reviews || (!commentsHidden && reviewAvailability?.available == true){
                                ReaderMenuButton(title:item == .search ? "在书中搜索":item == .autoPage ? (autoReading ? "停止自动翻页":"开始自动翻页"):menuTitle(item),symbol:item == .autoPage ? (autoReading ? "pause.circle":"play.circle"):item.symbol){
                                    readerMenuVisible=false;performMenu(item)
                                }.disabled(!menuEnabled(item))
                            }
                        }
                        if book.isLocalEPUB{
                            ReaderMenuButton(title:"原版排版",symbol:"book.pages"){
                                autoReading=false;readerMenuVisible=false;epubPreview=true
                            }
                        }
                        ReaderMenuButton(title:"编辑正文",symbol:"square.and.pencil"){autoReading=false;editingContent=true}
                            .disabled(content==nil || currentBook==nil || work != nil)
                        if book.isLocalText{
                            ReaderMenuButton(title:"TXT 目录规则",symbol:"list.bullet.rectangle"){prepareRechapter()}
                                .disabled(onRechapter==nil || work != nil)
                        }
                        Divider()
                        ReaderMenuButton(title:"阅读设置",symbol:"gearshape"){openReaderSettings()}
                    }.accessibilityIdentifier("reader.more")
                }
                .buttonStyle(.plain).foregroundStyle(Color.primary)
                .padding(.horizontal,8).padding(.vertical,5).readerGlass(radius:28)
                .padding(.horizontal,12).padding(.top,4)
                .transition(.move(edge:.top).combined(with:.opacity))
            }
        }.animation(reduceMotion ? nil:.smooth(duration:0.25),value:readerMenuVisible)
    }
    private func readerHeaderAction(_ symbol:String)->some View{
        Image(systemName:symbol).font(.system(size:19,weight:.medium)).frame(width:40,height:44)
    }
    private func navigationSheets<V:View>(_ view:V)->some View{
        view
        .sheet(isPresented:Binding(get:{dictionarySelection != nil},set:{if !$0{dictionarySelection=nil}})){if let dictionarySelection{OriginalReaderSelectionView(text:dictionarySelection)}}
        .sheet(isPresented:$rechapterSheet){if let currentBook{OriginalTXTRechapterView(book:currentBook,repository:repository){new,items in rechapterSheet=false;onRechapter?(new,items)}}}
        .sheet(isPresented:$switchSheet){if let currentBook{NavigationStack{BookSearchView(records:switchSources,repository:repository,transport:transport,switchFrom:currentBook,onSwitched:{new,items,nextSource,permission in switchSheet=false;onSwitched?(new,items,nextSource,permission)})}}}
        .sheet(isPresented:$editingContent){if let content{OriginalChapterEditView(title:currentBook?.chapterEdits[chapter?.url ?? ""]?.title ?? originalContent?.title ?? content.title,text:currentBook?.chapterEdits[chapter?.url ?? ""]?.text ?? originalContent?.text ?? content.text,hasEdit:currentBook?.chapterEdits[chapter?.url ?? ""] != nil){edit in saveChapterEdit(edit)}}}

    }
    private func selectionSheets<V:View>(_ view:V)->some View{
        view
        .sheet(isPresented:$lookupSheet){OriginalDictionaryLookupView(word:lookupWord)}
        .alert("摘录笔记",isPresented:$noteSelection){TextField("笔记",text:$selectedNote);Button("保存"){saveInlineAnnotation()};Button("取消",role:.cancel){selectedExcerpt=nil}}
        .alert("添加替换规则",isPresented:$selectedCleanup){TextField("替换为（留空删除）",text:$selectionReplacement);Button("保存"){addSelectedCleanup()};Button("取消",role:.cancel){}}
        .sheet(isPresented:$settings){OriginalReaderBehaviorView(preferences:$preferences)}
        .sheet(isPresented:$epubPreview){EPUBOriginalPreviewView(bookID:book.id,repository:repository)}

    }
    private func settingsSheets<V:View>(_ view:V)->some View{
        view
        .sheet(isPresented:$brightnessSheet){
            NavigationStack{Form{ReaderNumberRow(title:"亮度",value:$readerBrightness,range:0.1...1,step:0.05,unit:"%");Button("恢复亮度"){readerBrightness=1}}.navigationTitle("亮度").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){brightnessSheet=false}}}}.presentationDetents([.medium])
        }
        .sheet(isPresented:$autoPanel){NavigationStack{Form{ReaderNumberRow(title:"翻页间隔",value:Binding(get:{preferences.controls.interval},set:{preferences.controls.interval=$0}),range:5...120,unit:" 秒");Toggle("跨章",isOn:Binding(get:{preferences.controls.crossChapter},set:{preferences.controls.crossChapter=$0}));Button(autoReading ? "停止":"开始"){autoReading.toggle();autoPanel=false}}.navigationTitle("自动翻页").readerThemedNavigation().toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){autoPanel=false}}}}}
        .sheet(isPresented:$cacheSheet){NavigationStack{OfflineDownloadView(book:currentBook ?? book,chapters:chapters,source:source,repository:repository,transport:transport,cache:cache)}}
        .sheet(isPresented:$archiveSheet){ReaderArchiveView(book:currentBook ?? book,currentText:content?.text,currentChapter:chapter,digest:digest,onRestore:{item in enqueue(position:nil,bookmark:.addAnnotation(item))},onBookmark:{item in enqueue(position:nil,bookmark:.add(item))})}

    }
    private func readerToolSheets<V:View>(_ view:V)->some View{
        view
        .sheet(isPresented:$textToolsSheet){ReaderTextToolsView(book:book,chapters:chapters,repository:repository,onlineSource:source,transport:transport,cache:cache){target in jump(to:target)}}
        .sheet(isPresented:$annotationSheet){
            if let content,let chapter,let digest{
                ReaderAnnotationView(text:content.text,chapter:chapter,digest:digest,initialOffset:anchor,items:currentBook?.readingAnnotations ?? []){change in
                    enqueue(position:nil,bookmark:change)
                }
            }
        }

    }
    private func automaticReading<V:View>(_ view:V)->some View{
        view
        .task(id:autoReading){
            guard autoReading else{return}
            while !Task.isCancelled{
                do{try await Task.sleep(nanoseconds:UInt64(preferences.controls.interval*1_000_000_000))}catch{return}
                guard autoReading,scenePhase == .active,!settings,!interfaceSheet,!brightnessSheet,!sourceAdvancedSheet,!cacheSheet,!directory,!bookmarkSheet,!cleanupSheet,!reviewSheet,!imageSheet,!speechSheet,!textToolsSheet,!annotationSheet,!archiveSheet,!autoPanel,!switchSheet,!rechapterSheet,!editingContent,!inlineSelection,!lookupSheet,!noteSelection,!selectedCleanup,dictionarySelection==nil,!confirming else{autoReading=false;return}
                if work != nil{continue}
                guard content != nil else{autoReading=false;return}
                if page+1<pages.count{turn(1)}
                else if preferences.controls.crossChapter,chapters.indices.contains(position+1){
                    let next=chapters[position+1]
                    do{
                        let saved:Bool
                        if next.isLocalVolumeHeading{saved=true}
                        else if book.isLocalBook{saved=try await repository.localChapterText(bookID:book.id,url:next.url) != nil}
                        else if grantedNetwork,source != nil,next.fields["isVip"] != .bool(true),next.fields["isPay"] != .bool(true),next.fields["isVolume"] != .bool(true){saved=true}
                        else{saved=try await repository.offlineChapter(bookID:book.id,url:next.url) != nil}
                        guard saved,autoReading,!Task.isCancelled,work==nil else{autoReading=false;return}
                        recordCompletedChapter()
                        jump(to:ReadingPosition(chapterURL:next.url,chapterIndex:next.index,chapterTitle:next.title,offset:0),keepAuto:true)
                    }catch{autoReading=false;return}
                }else{recordCompletedChapter();autoReading=false;return}
            }
        }

    }
    private func contentSheets<V:View>(_ view:V)->some View{
        view
        .sheet(isPresented:$cleanupSheet){CleanupSettingsView(preferences:$cleanup)}
        .sheet(isPresented:$speechSheet){if let content{
            SpeechReaderView(text:content.text,start:anchor,onPosition:{offset in
                scrollLineOffset=nil;anchor=offset;page=Paginator.pageIndex(for:offset,in:pages)
                if let pos=currentPosition{enqueue(position:pos,bookmark:nil)}
            },pageEnd:pages.indices.contains(page) ? NSMaxRange(pages[page].range):nil,onListeningSeconds:{seconds in
                if historyEnabled{enqueueReadingTime(seconds:seconds,listening:true)}
            })
        }}
        .sheet(isPresented:$imageSheet){if let chapter{LocalImagesView(bookID:book.id,assets:chapter.localImageAssets,repository:repository)}}
        .sheet(isPresented:$reviewSheet,onDismiss:{reviewParagraph=nil}){if let chapter,let source,let reviewAvailability{ChapterReviewView(source:source,chapter:chapter,transport:transport,availability:reviewAvailability,initialParagraph:reviewParagraph)}}
        .task(id:(chapter?.url ?? "")+"|"+(digest ?? "")+"|"+String(commentsHidden)){await loadReviewMatches()}

    }
    private var directoryBookmarks:[ReadingBookmark]{
        (currentBook?.readingBookmarks ?? []).filter{directoryQuery.isEmpty || $0.position.chapterTitle.localizedCaseInsensitiveContains(directoryQuery) || $0.note.localizedCaseInsensitiveContains(directoryQuery)}
    }
    private func directorySheet<V:View>(_ view:V)->some View{
        view.sheet(isPresented:$directory){NavigationStack{
            ScrollViewReader{proxy in
                VStack(spacing:0){
                    Picker("目录或书签",selection:$directoryTab){Text("目录").tag(0);Text("书签").tag(1)}
                        .pickerStyle(.segmented).padding(.horizontal,16).padding(.vertical,10)
                    List{
                        if directoryTab==1{
                            ForEach(directoryBookmarks){item in
                                Button{jump(to:item.position);directory=false}label:{
                                    VStack(alignment:.leading,spacing:4){
                                        Text(item.position.chapterTitle)
                                        if !item.note.isEmpty{Text(item.note).font(.caption).foregroundStyle(.secondary)}
                                    }
                                }.disabled(work != nil || !chapters.contains(where:{$0.url==item.position.chapterURL})).id(item.id)
                                    .listRowBackground(Color.clear)
                                    .swipeActions{
                                        Button("删除",role:.destructive){enqueue(position:nil,bookmark:.remove(item.id))}
                                        Button("编辑备注"){editingBookmark=item.id;editingNote=item.note;noteEditor=true}.tint(.blue)
                                    }
                            }
                        }else{
                            let completed=(currentBook ?? book).completedChapterURLs
                            ForEach(directoryChapters,id:\.url){item in
                                Button{jump(to:ReadingPosition(chapterURL:item.url,chapterIndex:item.index,chapterTitle:item.title,offset:0));directory=false}label:{
                                    OriginalTOCLabel(chapter:item,selected:item.url==chapter?.url,read:completed.contains(item.url))
                                }.disabled(work != nil).id(item.url).listRowBackground(Color.clear)
                            }
                        }
                    }.listStyle(.plain).scrollContentBackground(.hidden).tint(.primary)
                }.readerCanvas()
                .safeAreaInset(edge:.bottom){
                    HStack{
                        Button{scrollDirectory(proxy,top:true)}label:{Label("顶部",systemImage:"arrow.up.to.line")}
                            .accessibilityIdentifier("reader.directory.top")
                        Spacer()
                        Button{if let key=chapter?.url{withAnimation(reduceMotion ? nil:.smooth){proxy.scrollTo(key,anchor:.center)}}}label:{Label("当前章",systemImage:"location")}
                            .disabled(directoryTab != 0 || !directoryChapters.contains(where:{$0.url==chapter?.url}))
                        Spacer()
                        Button{scrollDirectory(proxy,top:false)}label:{Label("底部",systemImage:"arrow.down.to.line")}
                            .accessibilityIdentifier("reader.directory.bottom")
                    }.font(.subheadline).buttonStyle(.plain).padding(.horizontal,16).frame(height:48)
                        .readerGlass(radius:24).padding(.horizontal,12).padding(.bottom,4)
                        .disabled(directoryTab==0 ? directoryChapters.isEmpty:directoryBookmarks.isEmpty)
                }
                .onAppear{if let key=chapter?.url,directoryTab==0,directoryQuery.isEmpty{Task{@MainActor in await Task.yield();proxy.scrollTo(key,anchor:.center)}}}
                .searchable(text:$directoryQuery,prompt:directoryTab==1 ? "搜索书签":"搜索目录")
                .navigationTitle(directoryTab==1 ? "书签":"目录").readerThemedNavigation()
                .toolbar{
                    ToolbarItem(placement:.topBarTrailing){
                        ReaderAnchoredMenu(title:"排序",symbol:"arrow.up.arrow.down",width:220){
                            ReaderMenuButton(title:"正序",symbol:"arrow.down",selected:!directoryReverse){directoryReverse=false}
                            ReaderMenuButton(title:"逆序",symbol:"arrow.up",selected:directoryReverse){directoryReverse=true}
                        }.disabled(directoryTab==1)
                    }
                    ToolbarItem(placement:.confirmationAction){Button("完成"){directory=false}}
                }
                .alert("编辑书签备注",isPresented:$noteEditor){
                    TextField("备注",text:$editingNote)
                    Button("保存"){if let id=editingBookmark{enqueue(position:nil,bookmark:.editNote(id,String(editingNote.prefix(200))))};editingBookmark=nil}
                    Button("取消",role:.cancel){editingBookmark=nil}
                }
            }
        }}
    }
    private func scrollDirectory(_ proxy:ScrollViewProxy,top:Bool){
        withAnimation(reduceMotion ? nil:.smooth(duration:0.3)){
            if directoryTab==0,let item=top ? directoryChapters.first:directoryChapters.last{
                proxy.scrollTo(item.url,anchor:top ? .top:.bottom)
            }else if directoryTab==1,let item=top ? directoryBookmarks.first:directoryBookmarks.last{
                proxy.scrollTo(item.id,anchor:top ? .top:.bottom)
            }
        }
    }
    private func bookmarkAndAccess<V:View>(_ view:V)->some View{
        view
        .alert("添加书签",isPresented:$bookmarkSheet){TextField("备注（可选）",text:$bookmarkNote);Button("保存"){if let pos=currentPosition{enqueue(position:nil,bookmark:.add(ReadingBookmark(position:pos,note:String(bookmarkNote.prefix(200)))))}};Button("取消",role:.cancel){}}


    }
    private func initializeReader<V:View>(_ view:V)->some View{
        view
        .task{
            guard !initialized else{return};initialized=true
            preferences=ReadingPreferences.decode(preferenceData)
            cleanup=CleanupPreferences.decode(cleanupData)
            position=chapters.firstIndex(where:{$0.index==initialIndex}) ?? 0
            do{
                currentBook=try await repository.libraryBook(id:book.id)
                scrollReturns=currentBook?.scrollChapterHistory ?? ScrollChapterHistory()
                bookAnimation=currentBook?.readerPageAnimation.flatMap(OriginalPageAnimation.init(rawValue:))
                if resume,let saved=currentBook?.readingPosition{
                    if let index=chapters.firstIndex(where:{$0.url==saved.chapterURL}){
                        position=index;anchor=saved.offset;scrollLineOffset=saved.scrollLineOffset;expectedDigest=saved.contentDigest;expectedParagraph=saved.paragraphAnchor
                    }else{
                        anchor=0;scrollLineOffset=nil;expectedDigest=nil;saveError="原章节地址已经变化，请核对目录"
                    }
                }else if resume,let saved=currentBook,let index=chapters.firstIndex(where:{$0.index==saved.chapterIndex}){
                    position=index;anchor=0;scrollLineOffset=nil
                }
            }catch{saveError="读取进度失败"}
            if !book.isLocalBook,let source,source.enabled,let url=URL(string:source.url),let origin=HTTPSOrigin(url){
                do{
                    guard try await repository.load().contains(source) else{throw SearchFailure.permission}
                    if let permission=initialPermission{
                        guard permission.isReusable(for:source,issuer:transport.authorizationStore) else{throw SearchFailure.permission}
                        readerLease=permission.authorization
                        allowPOST=permission.allowPOST;allowLogin=permission.allowLogin
                        allowScriptNetwork=permission.allowScriptNetwork && MainSourceEngine.needsNetwork(source,contentOnly:true);persistVariables=permission.scriptStorage != nil
                        grantedScript=permission.allowScript
                    }else{
                        allowScriptNetwork=MainSourceEngine.needsNetwork(source,contentOnly:true)
                        readerLease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:allowPOST,allowScriptNetwork:allowScriptNetwork,purpose:.detail)
                        grantedScript=true
                    }
                    grantedNetwork=true;grantedPOST=allowPOST
                }catch{readerLease=nil;grantedNetwork=false}
            }
            readCache()
        }

    }
    private func layoutObservers<V:View>(_ view:V)->some View{
        view
        .onChange(of:selectionRange){_,_ in copiedSelection=false}
        .onChange(of:bookAnimation){_,_ in rebuild()}
        .onChange(of:preferences){_,_ in
            layoutUpdate?.cancel()
            layoutUpdate=Task{@MainActor in
                do{try await Task.sleep(for:.milliseconds(85));try Task.checkCancellation()}catch{return}
                if let data=try? JSONEncoder().encode(preferences.validated){preferenceData=data}
                rebuild()
            }
        }

    }
    private func cleanupObservers<V:View>(_ view:V)->some View{
        view
        .onChange(of:replaceEnabled){_,_ in applyCleanup()}
        .onChange(of:removeDuplicateTitle){_,_ in applyCleanup()}
        .onChange(of:cleanup){_,value in
            if let data=try? JSONEncoder().encode(value){cleanupData=data}
            applyCleanup()
        }
        .onChange(of:scheme){_,_ in rebuild()}
        .onChange(of:shouldTrackHistory){_,tracking in
            if !tracking{flushReadingTime(stopping:true)}
        }
        .task(id:shouldTrackHistory){
            guard shouldTrackHistory else{flushReadingTime(stopping:true);return}
            // The token prevents a cancelled old task from flushing a newly
            // started reading interval after a fast menu open/close.
            flushReadingTime(stopping:true)
            let token=UUID()
            readingClockID=token;readingClock.start(at:ProcessInfo.processInfo.systemUptime)
            enqueueReadingTime(seconds:0)
            defer{flushReadingTime(token,stopping:true)}
            do{
                while !Task.isCancelled{
                    try await Task.sleep(for:.seconds(5));try Task.checkCancellation()
                    guard shouldTrackHistory,readingClockID==token else{return}
                    flushReadingTime(token)
                }
            }catch is CancellationError{}catch{}
        }
        .onChange(of:scenePhase){_,phase in
            if phase != .active{acceptTurnAfter=0;flushReadingTime(stopping:true);autoReading=false;preloadTask?.cancel()}
        }
        .onDisappear{
            flushReadingTime(stopping:true)
            layoutUpdate?.cancel()
            if initialized,let data=try? JSONEncoder().encode(preferences.validated){preferenceData=data}
            autoReading=false;preloadTask?.cancel();work?.cancel();readerLease=nil;grantedNetwork=false;grantedPOST=false
        }
    }
    private func flushReadingTime(_ expected:UUID?=nil,stopping:Bool=false){
        if let expected,readingClockID != expected{return}
        let whole=readingClock.measure(at:ProcessInfo.processInfo.systemUptime,stopping:stopping)
        if stopping{readingClockID=nil}
        if whole>0{enqueueReadingTime(seconds:whole)}
    }
    private func enqueueReadingTime(seconds:Int,listening:Bool=false){
        let end=Date()
        let previous=historyWriteTask
        let repository=self.repository,id=book.id,title=chapter?.title ?? ""
        historyWriteTask=Task{@MainActor in
            if let previous{await previous.value}
            do{
                if seconds==0{
                    try await repository.recordReadingHistory(bookID:id,chapter:title,seconds:0,now:end)
                    return
                }
                for part in ReaderActivityCalendar.pulses(seconds:seconds,endingAt:end){
                    if listening{
                        try await repository.recordListeningHistory(bookID:id,chapter:title,seconds:part.seconds,now:part.end)
                    }else{
                        try await repository.recordReadingHistory(bookID:id,chapter:title,seconds:part.seconds,now:part.end)
                    }
                }
            }catch{message="阅读统计保存失败，请检查可用空间。"}
        }
    }
    private var directoryChapters:[ChapterRecord]{
        let filtered=chapters.filter{directoryQuery.isEmpty || $0.title.localizedCaseInsensitiveContains(directoryQuery)}
        return directoryReverse ? Array(filtered.reversed()):filtered
    }
    private var pageTransition:AnyTransition{
        switch layout.animation{
        case .none,.simulation,.circularRipple,.linearRipple,.shatter,.fade:return .identity
        case .cover:return .asymmetric(insertion:.move(edge:turningForward ? .trailing:.leading),removal:.opacity)
        case .slide:return .asymmetric(insertion:.move(edge:turningForward ? .trailing:.leading),removal:.move(edge:turningForward ? .leading:.trailing))
        case .scroll:return .asymmetric(insertion:.move(edge:turningForward ? .bottom:.top),removal:.move(edge:turningForward ? .top:.bottom))
        }
    }
    private func tipBar(header:Bool)->some View{
        ReaderTipBar(header:header,layout:layout,ink:palette.foreground,bookTitle:book.title,
                     chapterTitle:content?.title ?? chapter?.title ?? "",page:page,pageCount:pages.count,
                     position:position,chapterCount:chapters.count)
    }
    private var originalReadMenu:some View{
        VStack(spacing:5){
            VStack(spacing:0){
                Text(layout.pageSlider ? "第 \(page+1) / \(pages.count) 页":"第 \(position+1) / \(chapters.count) 章")
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                HStack(spacing:10){
                    adjacentChapterControl(-1)
                    ReaderCompactSlider(index:layout.pageSlider ? page:position,count:layout.pageSlider ? pages.count:chapters.count,
                                        label:layout.pageSlider ? "本章页码":"全书章节",onCommit:commitSlider)
                        .id(layout.pageSlider ? contentRevision:nil)
                        .frame(height:44).disabled(work != nil || (layout.pageSlider ? pages.count:chapters.count)<2)
                    adjacentChapterControl(1)
                }
            }.padding(.horizontal,8).padding(.top,5).readerGlass(radius:25)
            HStack(spacing:0){
                menuControl("目录","list.bullet"){readerMenuVisible=false;directory=true}
                menuControl("朗读","headphones"){readerMenuVisible=false;speechSheet=true}.disabled(content==nil)
                menuControl("界面","textformat.size"){openReaderSettings()}
                menuControl("设置","gearshape"){openReaderSettings(.other)}
            }.padding(.vertical,6).readerGlass(radius:26)
        }.buttonStyle(.plain).foregroundStyle(Color.primary).padding(.horizontal,12).padding(.bottom,4)
            .transition(.move(edge:.bottom).combined(with:.opacity))
    }
    private func adjacentChapterControl(_ direction:Int)->some View{
        let title=direction<0 ? "上一章":"下一章"
        return Button{
            guard work==nil,chapters.indices.contains(position+direction) else{return}
            changeChapter(direction)
            readerMenuVisible=false
        }label:{
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                .frame(minWidth:54,maxWidth:84,minHeight:44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(direction<0 ? "reader.previousChapter":"reader.nextChapter")
        .accessibilityLabel(Text(title))
        .disabled(!chapters.indices.contains(position+direction) || work != nil)
    }
    private func commitSlider(_ index:Int){
        guard scenePhase == .active,readerMenuVisible,work==nil else{return}
        endSelection()
        if layout.pageSlider,pages.indices.contains(index){
            turningForward=index>page;page=index;scrollLineOffset=nil;anchor=pages[page].location
            if let pos=currentPosition{enqueue(position:pos,bookmark:nil)}
        }else if !layout.pageSlider,chapters.indices.contains(index),index != position,work==nil{
            let target=chapters[index]
            jump(to:ReadingPosition(chapterURL:target.url,chapterIndex:target.index,chapterTitle:target.title,offset:0))
        }
    }
    private func menuControl(_ title:String,_ symbol:String,action:@escaping ()->Void)->some View{
        Button(action:action){VStack(spacing:4){Image(systemName:symbol).font(.system(size:21));Text(title).font(.caption)}.frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())}.buttonStyle(.plain)
    }
    private func authorizeReading(allowScript:Bool,allowPOST:Bool=false){
        if chapter?.isLocalVolumeHeading==true{if work==nil{readCache()};return}
        guard work==nil,let source,let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{return}
        preloadTask?.cancel()
        do{
            readerLease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:allowPOST,allowScriptNetwork:allowScript && allowScriptNetwork,allowLogin:allowLogin,purpose:.detail)
            grantedNetwork=true;grantedPOST=allowPOST;grantedScript=allowScript;loadNetwork(allowScript:allowScript)
        }catch{readerLease=nil;grantedNetwork=false;grantedPOST=false;message="书源授权失败"}
    }
    private func plan(allowScript:Bool=false,allowLogin:Bool=false,online:Bool=false)throws->ChapterContentPlan{
        guard let chapter,let source,let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw SearchFailure.invalidResponse}
        let network=allowScript && allowScriptNetwork
        let lease=online ? readerLease:nil
        if online{
            guard let lease,lease.sourceKey==source.id,lease.allows(SourceRequest(url:url),capability:allowLogin ? .login:.page),
                  !network || lease.isActive(capability:.script) else{throw SearchFailure.permission}
        }
        return try ChapterContentPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,allowPOST:online ? grantedPOST:true,allowScript:allowScript,allowLogin:allowLogin,allowScriptNetwork:network,scriptStorage:allowScript && persistVariables ? repository.scriptStorage:nil,authorization:lease),knownChapters:chapters)
    }
    private func readCache(){
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let cached:ChapterContent?
                if let chapter,let text=chapter.volumeHeadingText{
                    cached=ChapterContent(title:chapter.title,text:text)
                }else if book.isLocalBook {
                    guard let chapter,let text=try await repository.localChapterText(bookID:book.id,url:chapter.url) else{throw SearchFailure.invalidResponse}
                    cached=ChapterContent(title:chapter.title,text:text)
                }else if let chapter,let saved=try await repository.offlineChapter(bookID:book.id,url:chapter.url){
                    cached=ChapterContent(title:saved.title,text:saved.text)
                }else if source != nil{
                    // A cache miss or unsupported cached-plan construction must not
                    // prevent the independently authorized online read.
                    if !allowLogin,!allowScriptNetwork,!persistVariables,let cachedPlan=try? plan(allowScript:true){
                        cached=try await ChapterLoader(transport:transport,cache:cache).cached(cachedPlan)
                    }else{cached=nil}
                }else{cached=nil}
                try Task.checkCancellation()
                originalAvailable=cached != nil
                originalContent=cached ?? currentBook?.chapterEdits[chapter?.url ?? ""].map{ChapterContent(title:$0.title,text:$0.text)}
                if cached==nil,currentBook?.chapterEdits[chapter?.url ?? ""]==nil,grantedNetwork,source != nil,!book.isLocalBook{
                    guard readerLease?.isActive(capability:allowLogin ? .login:.page)==true else{
                        grantedNetwork=false;grantedPOST=false;readerLease=nil;message="书源访问已失效，点击重试";applyCleanup();return
                    }
                    let loaded=try await ChapterLoader(transport:transport,cache:cache).load(plan(allowScript:grantedScript,allowLogin:allowLogin,online:true))
                    try Task.checkCancellation();originalAvailable=true;originalContent=loaded;message="";applyCleanup();preloadNext();return
                }
                message=cached==nil ? (source==nil && !book.isLocalBook ? "该章节未下载，且书源不可用":"正文尚未加载，可重试或换源"):(book.isLocalBook ? "":"已读取本地缓存")
                applyCleanup()
                if cached != nil{preloadNext()}
            }catch is CancellationError{message="已取消，可重试"}
            catch{message=book.isLocalBook ? "本地章节读取失败":"正文加载失败："+SearchDiagnostic.message(error)+"。可重试或换源。"}
        }
    }
    private func loadNetwork(allowScript:Bool=false){
        if chapter?.isLocalVolumeHeading==true{readCache();return}
        let force=refresh
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let loaded=try await ChapterLoader(transport:transport,cache:cache).load(plan(allowScript:allowScript,allowLogin:allowLogin,online:true),refresh:force)
                try Task.checkCancellation()
                originalAvailable=true;originalContent=loaded
                message="";applyCleanup()
                preloadNext()
            }catch is CancellationError{message="已取消"}catch{message="正文加载失败："+SearchDiagnostic.message(error)+"。可重试或换源。"}
        }
    }
    private func preloadNext(){
        preloadTask?.cancel()
        guard preferences.controls.shouldPreload,grantedNetwork,!allowLogin,!allowScriptNetwork,!persistVariables,let source,let lease=readerLease,lease.sourceKey==source.id,lease.isActive(capability:.page),chapters.indices.contains(position+1),
              let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{return}
        let next=chapters[position+1]
        guard next.fields["isVolume"] != .bool(true),next.fields["isVip"] != .bool(true),next.fields["isPay"] != .bool(true) else{return}
        preloadTask=Task{
            do{
                guard try await repository.load().contains(source),try await repository.offlineChapter(bookID:book.id,url:next.url)==nil else{return}
                let plan=try ChapterContentPlan(source:source,book:book,chapter:next,permission:SearchPermission(sourceID:source.id,origin:origin,authorization:lease),knownChapters:chapters)
                _=try await ChapterLoader(transport:transport,cache:cache).load(plan)
            }catch{}
        }
    }
    private func changeChapter(_ delta:Int,lastPage:Bool=false,scrollBoundary:Bool=false){
        guard work==nil else{return}
        // The last paginated page is not reliable evidence of a scroll
        // reaching the end. Only a real bottom pull completes a scroll chapter.
        if delta>0,layout.animation != .scroll || scrollBoundary {
            recordCompletedChapter(scrollBoundary:scrollBoundary)
        }
        guard chapters.indices.contains(position+delta) else{return}
        let target=chapters[position+delta]
        if layout.animation == .scroll,!scrollBoundary,!lastPage,let saved=scrollReturns.position(for:target) {
            jump(to:saved)
            return
        }
        jump(to:ReadingPosition(chapterURL:target.url,chapterIndex:target.index,chapterTitle:target.title,offset:0),lastPage:lastPage)
    }
    private func updateSize(_ value:CGSize){
        guard value != size else{return}
        acceptTurnAfter=0;size=value;rebuild()
    }
    private func rebuild(){
        guard let content,size.width>=64,size.height>=64 else{return}
        let prefs=preferences.validated
        let text=ReaderTypography.attributed(content.text,preferences:prefs,color:palette.foreground)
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
            scrollText = continuousText(marked)
            contentRevision=UUID()
            page=Paginator.pageIndex(for:anchor,in:pages)
        }catch{pages=[];rendered=nil;message="当前窗口无法完成分页"}
    }
    private func turn(_ delta:Int){
        guard work==nil,!inlineSelection,delta != 0,scenePhase == .active else{return}
        if layout.animation.usesPageEffect,!reduceMotion{
            let now=ProcessInfo.processInfo.systemUptime
            guard now>=acceptTurnAfter else{return}
            acceptTurnAfter=now+preferences.controls.animationSeconds
        }
        guard pages.indices.contains(page+delta) else{changeChapter(delta,lastPage:delta<0);return}
        turningForward=delta>0
        withAnimation(layout.animation == .none || layout.animation.usesPageEffect || reduceMotion ? nil:.easeInOut(duration:preferences.controls.animationSeconds)){page+=delta}
        scrollLineOffset=nil;anchor=pages[page].location
        if let pos=currentPosition{enqueue(position:pos,bookmark:nil)}
    }
    private var currentPosition:ReadingPosition?{
        guard let chapter,let digest,let content else{return nil}
        return ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:anchor,contentDigest:digest,paragraphAnchor:ParagraphAnchor.capture(content.text,offset:anchor),scrollLineOffset:layout.animation == .scroll ? scrollLineOffset:nil)
    }
    private func applyCleanup(){
        guard let originalContent else{return}
        if let content, expectedDigest == nil {
            expectedParagraph = ParagraphAnchor.capture(content.text,offset:anchor)
        }
        let edit=currentBook?.chapterEdits[chapter?.url ?? ""]
        var raw=edit.map{ChapterContent(title:$0.title,text:$0.text)} ?? originalContent
        if removeDuplicateTitle,raw.text.hasPrefix(raw.title+"\n"){let body=String(raw.text.dropFirst(raw.title.count+1));if !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{raw=ChapterContent(title:raw.title,text:body)}}
        var active=cleanup;if !replaceEnabled{active.rules=[]}
        do{content=try TextCleanup.apply(raw,preferences:active,bookTitle:book.title,sourceName:source?.name ?? (book.isLocalEPUB ? "本地 EPUB":"本地 TXT"),sourceURL:book.origin ?? "")}
        catch{content=raw;message="净化失败，已显示原文"}
        acceptContent()
    }
    private func acceptContent(){
        guard let content else{return}
        let next=SHA256.hash(data:Data(content.text.utf8)).map{String(format:"%02x",$0)}.joined()
        if inlineSelection,digest != next{endSelection()}
        if let old=expectedDigest ?? digest,old != next {
            if let restored = ParagraphAnchor.restore(expectedParagraph,in:content.text) {
                anchor = restored
                scrollLineOffset=nil
                message = "正文已更新，已定位到原段落"
            } else {
                anchor = 0;scrollLineOffset=nil
                message = "正文已变化，从章节开头恢复"
            }
        }
        digest=next;expectedDigest=nil;expectedParagraph=nil
        let ns=content.text as NSString
        if openAtLastPage{scrollLineOffset=nil;anchor=max(0,ns.length-1);openAtLastPage=false}
        anchor=min(max(0,anchor),max(0,ns.length-1))
        if ns.length>0{anchor=ns.rangeOfComposedCharacterSequence(at:anchor).location}
        rebuild()
        if let pos=currentPosition{enqueue(position:pos,bookmark:nil)}
    }
    private var inlineRange:NSRange?{
        guard inlineSelection,let rendered,let span=selectionSpan else{return nil}
        return ReaderTextSelection.chapterRange(selectionRange,page:span,text:rendered.string as NSString)
    }
    private var selectedText:String{guard let inlineRange,let rendered else{return ""};return (rendered.string as NSString).substring(with:inlineRange)}
    private func copySelection(){
        let text=selectedText
        guard !text.isEmpty else{return}
        UIPasteboard.general.string=text
        copiedSelection=true
        #if DEBUG && targetEnvironment(simulator)
        // Only read back this app's own write in the generated selection fixture.
        // Never put the book or clipboard text in the accessibility hierarchy.
        let env=ProcessInfo.processInfo.environment
        if env["READER_UI_TEST_SELECTION"]=="1",UUID(uuidString:env["READER_UI_TEST_LIBRARY"] ?? "") != nil,
           let copied=UIPasteboard.general.string,let span=selectionSpan {
            let checksum=SHA256.hash(data:Data(copied.utf8)).map{String(format:"%02x",$0)}.joined()
            clipboardCheck="\(span.location).\(selectionRange.location).\(selectionRange.length).\(checksum)"
        }
        #endif
    }
    private var selectionMenu:some View{
        HStack(spacing:20){
            Button{copySelection()}label:{Label(copiedSelection ? "已复制":"复制",systemImage:copiedSelection ? "checkmark":"doc.on.doc")}
                .disabled(selectedText.isEmpty).accessibilityIdentifier("reader.selection.copy")
                #if DEBUG && targetEnvironment(simulator)
                .accessibilityValue(copiedSelection ? clipboardCheck:"")
                #endif
            Button{selectionReplacement="";selectedCleanup=true}label:{Label("净化",systemImage:"text.badge.checkmark")}
                .disabled(selectedText.isEmpty || selectedText.utf8.count>1024)
            Button{endSelection()}label:{Label("完成",systemImage:"xmark")}.accessibilityIdentifier("reader.selection.done")
        }.font(.subheadline).buttonStyle(.plain).padding(.horizontal,16).frame(minHeight:48)
            .readerGlass(radius:24).padding(.horizontal,12).padding(.bottom,6)
    }
    private func saveInlineAnnotation(){
        guard let selectedExcerpt,let rendered,let chapter,let digest,selectedExcerpt.location>=0,selectedExcerpt.location<=rendered.length,selectedExcerpt.length<=rendered.length-selectedExcerpt.location else{return}
        let quote=(rendered.string as NSString).substring(with:selectedExcerpt)
        let pos=ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:selectedExcerpt.location,contentDigest:digest)
        let item=ReadingAnnotation(position:pos,length:selectedExcerpt.length,quote:quote,note:selectedNote)
        if item.valid{enqueue(position:nil,bookmark:.addAnnotation(item))}
        self.selectedExcerpt=nil;inlineSelection=false
    }
    private func addSelectedCleanup(){
        let text=selectedText
        guard !text.isEmpty,cleanup.rules.count<64 else{return}
        var rule=LiteralReplacement(name:String(text.prefix(30)),pattern:text,replacement:selectionReplacement)
        rule.scope=book.title
        if rule.valid{cleanup.rules.append(rule);replaceEnabled=true}
        inlineSelection=false
    }
    private func prepareRechapter(){
        guard work==nil,onRechapter != nil else{return}
        autoReading=false;inlineSelection=false
        Task{@MainActor in
            if let saveTask{_ = await saveTask.value}
            do{currentBook=try await repository.libraryBook(id:book.id);rechapterSheet=currentBook != nil}catch{message=error.localizedDescription}
        }
    }
    private func prepareSwitch(){
        guard work==nil,onSwitched != nil else{return}
        autoReading=false;inlineSelection=false;preloadTask?.cancel()
        Task{@MainActor in
            if let saveTask{_ = await saveTask.value}
            do{currentBook=try await repository.libraryBook(id:book.id);switchSources=try await repository.load();switchSheet=currentBook != nil}
            catch{message=error.localizedDescription}
        }
    }
    private func saveChapterEdit(_ edit:OriginalChapterEdit?){
        guard let chapter,work==nil else{return}
        autoReading=false
        work=Task{@MainActor in
            defer{work=nil}
            if let saveTask{_ = await saveTask.value}
            do{
                guard let expected=currentBook else{throw ReadingStateError.conflict}
                currentBook=try await repository.editChapter(expected:expected,url:chapter.url,edit:edit)
                saveTask=nil;editingContent=false;inlineSelection=false
                if edit==nil && !originalAvailable{originalContent=nil;content=nil;rendered=nil;pages=[];message="原文未缓存，请重新加载"}else{applyCleanup()}
            }catch{message=error.localizedDescription;editingContent=false}
        }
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
        case .reviews:return !commentsHidden && chapter != nil && reviewAvailability?.available == true && !book.isLocalBook
        case .images:return !(chapter?.localImageAssets.isEmpty ?? true)
        case .bookmark:return currentPosition != nil && currentBook != nil
        case .search:return book.isTextBook
        case .annotation,.archives:return false
        }
    }
    private func performMenu(_ item:ReaderMenuAction){
        guard menuEnabled(item) else{return}
        if item != .autoPage{autoReading=false}
        switch item{
        case .speech:speechSheet=true
        case .cleanup:openReaderSettings(.cleanup)
        case .reviews:reviewParagraph=nil;reviewSheet=true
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
        if inlineSelection{return}
        if interfaceSheet{return}
        if readerMenuVisible{readerMenuVisible=false;return}
        if !preferences.controls.allowTap,action != .settings{return}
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
    private func jump(to target:ReadingPosition,keepAuto:Bool=false,lastPage:Bool=false){
        guard work==nil,let index=chapters.firstIndex(where:{$0.url==target.chapterURL}) else{return}
        preloadTask?.cancel()
        if !keepAuto{autoReading=false}
        // The serialized database save can still be in flight during a fast
        // next/previous pair. Capture the outgoing viewport synchronously too.
        if index != position,let outgoing=currentPosition { scrollReturns.remember(outgoing) }
        flushReadingTime()
        openAtLastPage=lastPage
        endSelection();position=index;content=nil;originalContent=nil;pages=[];rendered=nil;scrollText=nil;page=0;anchor=target.offset;scrollLineOffset=target.scrollLineOffset;expectedDigest=target.contentDigest;expectedParagraph=target.paragraphAnchor;digest=nil;message="";readCache()
    }
    private func setBookAnimation(_ value:OriginalPageAnimation?){
        guard let baseline=currentBook,work==nil else{return}
        let previous=saveTask
        saveTask=Task{@MainActor in
            let expected:LibraryRecord
            if let previous{guard let updated=await previous.value else{return nil};expected=updated}else{expected=baseline}
            do{
                let updated=try await repository.setReaderPageAnimation(expected:expected,value:value?.rawValue)
                currentBook=updated;bookAnimation=value;saveError="";return updated
            }catch{saveError="本书翻页动画保存失败";return nil}
        }
    }
    private func recordCompletedChapter(scrollBoundary:Bool=false){
        // The top visible glyph at the bottom of a scroll can still be on
        // the penultimate paginated page. Trust an actual bottom overscroll.
        guard !pages.isEmpty,scrollBoundary || page==pages.count-1,chapter?.fields["isVolume"] != .bool(true),let pos=currentPosition,!(currentBook ?? book).completedChapterURLs.contains(pos.chapterURL) else{return}
        enqueue(position:nil,bookmark:nil,completedChapter:pos)
    }
    private func enqueue(position:ReadingPosition?,bookmark:BookmarkChange?,completedChapter:ReadingPosition?=nil){
        guard let baseline=currentBook else{return}
        let previous=saveTask
        saveTask=Task{@MainActor in
            let expected:LibraryRecord
            if let previous{guard let value=await previous.value else{return nil};expected=value}else{expected=baseline}
            do{
                let updated=try await repository.updateReading(expected:expected,position:position,bookmark:bookmark,completedChapter:completedChapter)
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
struct PageSurface:UIViewRepresentable{
    let text:NSAttributedString
    let span:PageSpan
    var onSelect:((CGPoint)->Void)?=nil
    var onDrag:((CGPoint)->Void)?=nil
    var selecting=false
    func makeUIView(context:Context)->CoreTextPageView{CoreTextPageView()}
    func updateUIView(_ view:CoreTextPageView,context:Context){
        view.text=text;view.span=span;view.onSelect=onSelect;view.onDrag=onDrag
        view.isAccessibilityElement = !selecting;view.selecting=selecting;view.setNeedsDisplay()
    }
}
final class CoreTextPageView:UIView{
    var text:NSAttributedString?
    var span:PageSpan?
    var onSelect:((CGPoint)->Void)?{didSet{selectionGesture?.isEnabled=onSelect != nil}}
    var selecting=false
    var onDrag:((CGPoint)->Void)?
    private var selectionGesture:UILongPressGestureRecognizer?
    override init(frame:CGRect){
        super.init(frame:frame)
        backgroundColor = .clear;isOpaque=false;contentMode = .redraw
        isAccessibilityElement=true
        accessibilityIdentifier = "reader.page"
        let press=UILongPressGestureRecognizer(target:self,action:#selector(selectText(_:)))
        press.minimumPressDuration=0.45
        press.isEnabled=false;selectionGesture=press
        addGestureRecognizer(press)
    }
    required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
    @objc private func selectText(_ recognizer:UILongPressGestureRecognizer){
        if recognizer.state == .began{onSelect?(recognizer.location(in:self))}
        if recognizer.state == .changed || recognizer.state == .ended {onDrag?(recognizer.location(in:self))}
    }
    override var accessibilityLabel:String? {
        get{guard let text,let span else{return nil};return (text.string as NSString).substring(with:span.range)}
        set{}
    }
    override func draw(_ rect:CGRect){
        guard !selecting,let context=UIGraphicsGetCurrentContext(),let text,let span else{return}
        context.saveGState();defer{context.restoreGState()}
        context.textMatrix = .identity
        context.translateBy(x:0,y:bounds.height);context.scaleBy(x:1,y:-1)
        Paginator.draw(text,span:span,in:context,size:bounds.size)
    }
}
