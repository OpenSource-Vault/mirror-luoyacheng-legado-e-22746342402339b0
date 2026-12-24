import SwiftUI
import ContentCore
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore
import TypographyCore

@MainActor struct ChapterReviewView:View {
    let source:SourceDocument
    let chapter:ChapterRecord
    let transport:AnonymousSearchTransport
    let availability:ReviewAvailability
    var initialParagraph:Int?=nil
    @Environment(\.dismiss) private var dismiss
    @State private var comments:[String]=[]
    @State private var summaries:[ReviewParagraphSummary]=[]
    @State private var summaryMode=false
    @State private var detailMode=false
    @State private var details:[ReviewDetail]=[]
    @State private var work:Task<Void,Never>?
    @State private var message=""
    @AppStorage("reader.comments.themeBackground") private var themeBackground=false
    @AppStorage("reader.preferences.v1") private var preferenceData=Data()
    @Environment(\.colorScheme) private var scheme
    @State private var generation=UUID()
    @State private var tab=0
    @State private var paragraph=false
    @State private var index=0
    var body:some View{
        NavigationStack{
            List{
                Section{
                    if availability.chapterComments && availability.summaries {
                        Picker("评论",selection:$tab){Text("章评").tag(0);Text("段评").tag(1)}.pickerStyle(.segmented)
                    }
                    if paragraph {
                        Button("返回段落列表"){work?.cancel();work=nil;loadTab()}
                    }
                    if work != nil{HStack{ProgressView();Text("正在加载评论");Spacer();Button("取消"){work?.cancel()}}}
                    else if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary);Button("刷新"){load()}}
                }
                if !summaries.isEmpty, !paragraph {
                    Section("来源提供的段评统计"){
                        Text(availability.threads ? "编号来自书源。只有能与正文唯一匹配的段落才显示气泡。" : "该书源仅提供段评数量，无法查看评论内容。")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(summaries,id:\.index){item in
                            if availability.threads, item.count > 0 {
                                Button{paragraph=true;index=item.index;detailMode=true;summaryMode=false;load()}label:{summaryRow(item)}.disabled(work != nil)
                            } else { summaryRow(item) }
                        }
                    }
                }
                if !details.isEmpty{Section("评论详情与回复"){ForEach(details){item in DisclosureGroup(item.name.isEmpty ? item.content:item.name){Text(item.content);if !item.badge.isEmpty{Text(item.badge).font(.caption)};ForEach(item.replies){reply in VStack(alignment:.leading){Text(reply.name).font(.caption);Text(reply.content);if !reply.badge.isEmpty{Text(reply.badge).font(.caption2)}}}}}}}
                if !comments.isEmpty {
                    Section("来源返回的评论（\(comments.count)）"){
                        ForEach(Array(comments.enumerated()),id:\.offset){_,text in ReaderCommentCard(text:text)}
                    }
                }
            }.scrollContentBackground(themeBackground ? .hidden:.automatic)
            .background(themeBackground ? Color(cgColor:ReadingPreferences.decode(preferenceData).palette(dark:scheme == .dark).background):Color.clear)
            .navigationTitle(paragraph ? "段评 · 编号 \(index)" : "评论").readerThemedNavigation()
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("关闭"){dismiss()}}}
            .task{
                if let initialParagraph, availability.threads {
                    paragraph=true;index=initialParagraph;detailMode=true;summaryMode=false
                    if availability.chapterComments { tab=1 } else { load() }
                } else { loadTab() }
            }
            .onChange(of:tab){_,value in
                work?.cancel();work=nil
                if value==1,paragraph,initialParagraph==index { load() } else { loadTab() }
            }
        }.onDisappear{work?.cancel()}
    }
    private func summaryRow(_ item:ReviewParagraphSummary) -> some View {
        HStack{Text("来源编号 \(item.index)");Spacer();ReaderCommentBadge(count:"\(item.count)")}
    }
    private func loadTab(){paragraph=false;detailMode=false;summaryMode=tab==1 || !availability.chapterComments;comments=[];details=[];summaries=[];load()}
    private func load(){
        let paragraphIndex=paragraph ? index:nil
        let requestedDetail=detailMode,requestedSummary=summaryMode,request=UUID();generation=request
        comments=[];details=[];message="读取中"
        work=Task{@MainActor in
            defer{if generation==request{work=nil}}
            do{
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail)
                let permission=SearchPermission(sourceID:source.id,origin:origin,authorization:lease)
                if requestedDetail,let paragraphIndex{
                    if let plan=try? ReviewDetailPlan(source:source,chapter:chapter,permission:permission,paragraphIndex:paragraphIndex){
                        let values=try await plan.load(using:transport)
                        try Task.checkCancellation();guard generation==request else{return};details=values;message=values.isEmpty ? "暂无评论":"";return
                    }
                    let values=try await ChapterReviewPlan(source:source,chapter:chapter,permission:permission,paragraphIndex:paragraphIndex).load(using:transport)
                    try Task.checkCancellation();guard generation==request else{return};comments=values;message=values.isEmpty ? "暂无评论":"";return
                }
                if requestedSummary{
                    let values=try await ChapterReviewSummaryPlan(source:source,chapter:chapter,permission:permission).load(using:transport)
                    try Task.checkCancellation();guard generation==request else{return};summaries=values;message="已读取 \(values.count) 个段落统计";return
                }
                let plan=try ChapterReviewPlan(source:source,chapter:chapter,permission:permission,paragraphIndex:paragraphIndex)
                let values=try await plan.load(using:transport)
                try Task.checkCancellation();guard generation==request else{return}
                comments=values;message=values.isEmpty ? "未返回评论":"已读取"
            }catch is CancellationError{if generation==request{message="已取消"}}catch{if generation==request{message="评论加载失败，" + SearchDiagnostic.message(error)}}
        }
    }
}

 
// Preview and actual review rows share these persisted appearance choices.
struct ReaderCommentBadge:View{
    let count:String
    var previewStyle:String?=nil
    @AppStorage("reader.comments.dayStyle") private var dayStyle="清简"
    @AppStorage("reader.comments.nightStyle") private var nightStyle="清简"
    @Environment(\.colorScheme) private var scheme
    private var style:String{previewStyle ?? (scheme == .dark ? nightStyle:dayStyle)}
    private var ink:Color{switch style{case "朱印":return .red;case "靛蓝":return .blue;case "书卷":return .brown;case "花窗":return .teal;case "月白":return .indigo;default:return .secondary}}
    var body:some View{
        Text(count).font(.caption.weight(.medium)).foregroundStyle(ink).padding(.horizontal,12).padding(.vertical,5)
            .background(ink.opacity(0.10),in:RoundedRectangle(cornerRadius:style=="书卷" || style=="朱印" ? 4:14))
            .overlay{RoundedRectangle(cornerRadius:style=="书卷" || style=="朱印" ? 4:14).strokeBorder(ink.opacity(0.45),lineWidth:1)}
    }
}
struct ReaderCommentCard:View{
    let text:String
    @AppStorage("reader.comments.cardStyle") private var style="细线边框"
    var body:some View{
        Text(text).frame(maxWidth:.infinity,alignment:.leading).padding(12)
            .background(Color.secondary.opacity(style=="页边批注" ? 0.12:0.035),in:RoundedRectangle(cornerRadius:style=="玻璃描边" ? 4:12))
            .overlay{RoundedRectangle(cornerRadius:style=="玻璃描边" ? 4:12).strokeBorder(Color.secondary.opacity(style=="页边批注" ? 0:0.25),lineWidth:1)}
    }
}
struct ReaderCommentStyleControls:View{
    @AppStorage("reader.comments.hidden") private var hidden=false
    @AppStorage("reader.comments.dayStyle") private var dayStyle="清简"
    @AppStorage("reader.comments.nightStyle") private var nightStyle="清简"
    @AppStorage("reader.comments.cardStyle") private var cardStyle="细线边框"
    @AppStorage("reader.comments.themeBackground") private var themeBackground=false
    @State private var section=0
    @State private var night=false
    private let styles=["清简","书卷","朱印","花窗","靛蓝","月白"]
    private var selection:Binding<String>{night ? $nightStyle:$dayStyle}
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            VStack(alignment:.leading,spacing:10){
                Text("样式预览").font(.caption).foregroundStyle(.secondary)
                if section==0{
                    HStack{Text("晚风。");Spacer();ReaderCommentBadge(count:"12",previewStyle:selection.wrappedValue)}
                    HStack{Text("故事仍在继续。");Spacer();ReaderCommentBadge(count:"99+",previewStyle:selection.wrappedValue)}
                }else if section==1{ReaderCommentCard(text:"评论文字预览")}
                else{Text(themeBackground ? "阅读主题背景":"系统默认背景").frame(maxWidth:.infinity,minHeight:66)}
            }.padding(12).background(Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:16))
            Picker("评论样式",selection:$section){Text("气泡").tag(0);Text("章评与段评").tag(1);Text("窗口背景").tag(2)}.pickerStyle(.segmented)
            Toggle("关闭评论",isOn:$hidden)
            if section==0{
                Picker("日夜样式",selection:$night){Text("日间").tag(false);Text("夜间").tag(true)}.pickerStyle(.segmented)
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){
                    ForEach(styles,id:\.self){style in
                        Button{selection.wrappedValue=style}label:{
                            HStack{ReaderCommentBadge(count:"12",previewStyle:style);Text(style);Spacer(minLength:0);if selection.wrappedValue==style{Image(systemName:"checkmark.circle.fill")}}
                                .padding(8).frame(minHeight:44).background(Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
                        }.buttonStyle(.plain)
                    }
                }
            }else if section==1{
                Picker("评论卡片",selection:$cardStyle){ForEach(["玻璃描边","细线边框","页边批注"],id:\.self){Text($0).tag($0)}}.pickerStyle(.inline)
            }else{Toggle("使用阅读主题背景",isOn:$themeBackground)}
        }
    }
}
