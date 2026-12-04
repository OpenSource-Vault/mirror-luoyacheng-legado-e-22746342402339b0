// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore
import ContentCore
import TypographyCore

@MainActor struct ChapterReaderView:View {
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let initialIndex:Int
    let source:SourceDocument
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    @State private var position=0
    @State private var content:ChapterContent?
    @State private var work:Task<Void,Never>?
    @State private var confirming=false
    @State private var refresh=false
    @State private var message=""
    @State private var pages:[PageSpan]=[]
    @State private var page=0
    @State private var size=CGSize.zero
    @State private var rendered:NSAttributedString?
    @Environment(\.colorScheme) private var scheme
    private var chapter:ChapterRecord?{chapters.indices.contains(position) ? chapters[position]:nil}
    var body:some View{
        VStack(spacing:12){
            if let content,let rendered,pages.indices.contains(page){
                Text(content.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                GeometryReader{geo in
                    PageSurface(text:rendered,span:pages[page])
                        .onChange(of:geo.size,initial:true){_,value in updateSize(value)}
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:35).onEnded{value in
                            if value.translation.width < -35{turn(1)}
                            else if value.translation.width > 35{turn(-1)}
                        })
                }
                HStack{
                    Button("上一页"){turn(-1)}.disabled(page==0)
                    Spacer()
                    Text("\(page+1) / \(pages.count)").font(.caption)
                    Spacer()
                    Button("下一页"){turn(1)}.disabled(page+1>=pages.count)
                }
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
            HStack{
                Button("上一章"){changeChapter(-1)}.disabled(position==0 || work != nil)
                Spacer()
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                else{Button(content==nil ? "加载正文":"刷新正文"){refresh=content != nil;confirming=true}}
                Spacer()
                Button("下一章"){changeChapter(1)}.disabled(position+1>=chapters.count || work != nil)
            }
            if !message.isEmpty,content != nil{Text(message).font(.caption).foregroundStyle(.secondary)}
        }.padding().navigationTitle(chapter?.title ?? "阅读").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("访问该可信书源的正文？",isPresented:$confirming,titleVisibility:.visible){
            Button("加载"){loadNetwork()}
        }message:{Text("仅使用已支持的同源静态规则，不访问付费章节，不执行脚本。")}
        .task{
            position=chapters.firstIndex(where:{$0.index==initialIndex}) ?? 0
            readCache()
        }
        .onChange(of:scheme){_,_ in rebuild()}
        .onDisappear{work?.cancel()}
    }
    private func plan()throws->ChapterContentPlan{
        guard let chapter,let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw SearchFailure.invalidResponse}
        return try ChapterContentPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin))
    }
    private func readCache(){
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let plan=try plan()
                content=try await ChapterLoader(transport:transport,cache:cache).cached(plan)
                message=content==nil ? "请确认后加载正文":"已读取本地缓存"
                rebuild()
            }catch{message="当前章节规则暂不支持"}
        }
    }
    private func loadNetwork(){
        let force=refresh
        work=Task{@MainActor in
            defer{work=nil}
            do{
                content=try await ChapterLoader(transport:transport,cache:cache).load(plan(),refresh:force)
                page=0;message="";rebuild()
            }catch is CancellationError{message="已取消"}catch{message="正文加载失败或规则暂不支持"}
        }
    }
    private func changeChapter(_ delta:Int){
        guard chapters.indices.contains(position+delta),work==nil else{return}
        position+=delta;content=nil;pages=[];rendered=nil;page=0;message="";readCache()
    }
    private func updateSize(_ value:CGSize){
        guard value != size else{return}
        size=value;rebuild()
    }
    private func rebuild(){
        guard let content,size.width>=64,size.height>=64 else{return}
        let offset=pages.indices.contains(page) ? pages[page].location:0
        let color=CGColor(gray:scheme == .dark ? 0.92:0.12,alpha:1)
        let text=Paginator.attributed(content.text,color:color)
        do{
            pages=try Paginator.pages(text,size:size);rendered=text
            page=Paginator.pageIndex(for:offset,in:pages)
        }catch{pages=[];rendered=nil;message="当前窗口无法完成分页"}
    }
    private func turn(_ delta:Int){
        guard pages.indices.contains(page+delta) else{return}
        page+=delta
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
